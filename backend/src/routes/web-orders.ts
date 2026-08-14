import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { emitWebOrder, getPosStatusFromCache } from '../socket';
import { resolveBranchId } from './_helpers';
import crypto from 'crypto';

const prisma = new PrismaClient();
const router = Router();

// ── In-memory store for web orders ───────────────────────────────────────
// Orders are ephemeral — survive only until the POS accepts/rejects them.
// The POS saves accepted orders to its own local DB.
const orders = new Map<string, any>();

/** Exported for POS routes to read/update orders in the same store. */
export { orders };

/**
 * POST /api/web-orders — public order from the customer web app.
 *
 * The order is relayed to the POS via Socket.io and NOT persisted.  The POS
 * owns order storage; this endpoint is a transport.
 *
 * Returns 503 with a specific code when a precondition fails so the customer
 * web can show a meaningful message instead of a generic error.
 *
 * Body: { branchId?, items, customer:{name,phone,address?,areaId?}, notes?, total? }
 */
router.post('/', async (req, res) => {
  try {
    const body = (req.body ?? {}) as Record<string, unknown>;
    const branchId = await resolveBranchId(body.branchId as string | undefined);

    if (!branchId) {
      return res.status(400).json({ error: 'No branch resolved' });
    }

    // ── Check 1: Branch exists, is active & accepting web orders ──────
    const branch = await prisma.branch.findUnique({
      where: { id: branchId },
      select: { id: true, name: true, acceptingWebOrders: true, isActive: true },
    });
    console.log(`Web order check: branchId=${branchId}, acceptingWebOrders=${branch?.acceptingWebOrders}, branchExists=${!!branch}, isActive=${branch?.isActive}`);
    if (!branch || !branch.isActive) {
      return res.status(404).json({ error: 'Branch not found' });
    }
    if (!branch.acceptingWebOrders) {
      return res.status(503).json({
        error: 'الفرع لا يقبل طلبات الويب حالياً',
        code:  'NOT_ACCEPTING',
      });
    }

    // ── Check 2–4: POS status from in-memory cache (instant, no DB race) ──
    const posStatus = getPosStatusFromCache(branchId);
    console.log(`Web order check: posConnected=${!!posStatus?.isPosConnected}, hasActiveCashier=${!!posStatus?.hasActiveCashier}, hasActiveShift=${!!posStatus?.hasActiveShift}`);

    if (!posStatus || !posStatus.isPosConnected) {
      return res.status(503).json({
        error: 'نظام الكاشير غير متصل - الرجاء المحاولة لاحقاً',
        code:  'POS_OFFLINE',
      });
    }

    if (!posStatus.hasActiveCashier) {
      return res.status(503).json({
        error: 'لا يوجد كاشير متصل - الرجاء المحاولة لاحقاً',
        code:  'NO_ACTIVE_CASHIER',
      });
    }

    if (!posStatus.hasActiveShift) {
      return res.status(503).json({
        error: 'لا يوجد شيفت نشط - الرجاء المحاولة لاحقاً',
        code:  'NO_ACTIVE_SHIFT',
      });
    }

    // ── All checks passed — create order ──────────────────────────────
    const orderId = `web_${crypto.randomUUID()}`;
    // Build order from body FIRST, then override critical fields so the
    // client‑supplied branchId never pollutes the resolved value.
    const order: Record<string, any> = {
      id:        orderId,
      ...body,
      branchId:  branch.id,
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString(),
      source:    'web',
      status:    'PENDING',
    };

    // Normalise each item so extras is always a list — clients sometimes send
    // null, empty string, or omit the field entirely, and the Flutter parser
    // uses `is List` which silently yields [] for non-list values.
    if (Array.isArray(order.items)) {
      const hiddenSizeNames = new Set([
        'standard',
        'default',
        'single',
        'ستاندر',
        'قياسي',
      ]);
      order.items = (order.items as any[]).map((item: any) => {
        const sizeName =
          typeof item.sizeName === 'string' ? item.sizeName.trim() : null;
        return {
          ...item,
          sizeName:
            sizeName && !hiddenSizeNames.has(sizeName.toLocaleLowerCase('ar'))
              ? sizeName
              : null,
          extras: Array.isArray(item.extras) ? item.extras : [],
        };
      });
    }

    // Persist in-memory for status polling & POS endpoints
    orders.set(orderId, order);

    // ── Persist the customer so they appear in the admin "Customers" screen.
    //    Orders stay relay-only; this is best-effort and must never block the
    //    order from reaching the POS.
    try {
      const phone =
        typeof body.customerPhone === 'string' ? body.customerPhone.trim() : '';
      if (phone) {
        const name =
          typeof body.customerName === 'string' && body.customerName.trim()
            ? body.customerName.trim()
            : phone;
        const customer = await prisma.customer.upsert({
          where: { phone },
          create: { name, phone, branchId: branch.id },
          update: { name },
        });
        const addrText =
          typeof body.deliveryAddress === 'string'
            ? body.deliveryAddress.trim()
            : '';
        if (addrText) {
          const exists = await prisma.customerAddress.findFirst({
            where: { customerId: customer.id, address: addrText },
          });
          if (!exists) {
            await prisma.customerAddress.create({
              data: {
                customerId: customer.id,
                address: addrText,
                areaId: (body.areaId as string) || null,
              },
            });
          }
        }
      }
    } catch (e) {
      console.error('web-order customer persist failed (non-fatal):', e);
    }

    emitWebOrder(branch.id, order);
    console.log(`📨 web_order:new → branch:${branch.id} (orderId=${orderId})`);

    return res.status(201).json(order);
  } catch (err: any) {
    console.error('POST /web-orders:', err);
    return res.status(500).json({ error: err.message });
  }
});

/**
 * GET /api/web-orders/:orderId — customer web polls for order status.
 * Returns 404 for expired / never-seen orders.
 */
router.get('/:orderId', (req, res) => {
  const order = orders.get(req.params.orderId);
  if (!order) {
    return res.status(404).json({ error: 'Order not found' });
  }
  res.json(order);
});

export default router;
