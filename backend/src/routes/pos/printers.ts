import { Router, Request } from 'express';
import { prisma } from '../../db';
import { fail } from '../../http-errors';

const router = Router();

// GET /api/pos/printers — list all printers
router.get('/', async (_req: Request, res) => {
  try {
    const printers = await prisma.printer.findMany({
      orderBy: { name: 'asc' },
    });
    return res.json(printers);
  } catch (err: any) {
    console.error('GET /printers error:', err);
    return fail(res, err, 'routes/pos/printers GET /');
  }
});

// POST /api/pos/printers — create a printer
router.post('/', async (req: Request, res) => {
  try {
    const { name, type, connection, address, isDefault, isActive } =
      req.body ?? {};
    if (!name || !type || !connection) {
      return res.status(400).json({ error: 'name, type, and connection are required' });
    }
    const printer = await prisma.printer.create({
      data: {
        name,
        type,
        connection,
        address: address ?? null,
        isDefault: isDefault === true,
        isActive: isActive !== false,
      },
    });
    return res.status(201).json(printer);
  } catch (err: any) {
    console.error('POST /printers error:', err);
    return fail(res, err, 'routes/pos/printers POST /');
  }
});

// PUT /api/pos/printers/:id — update a printer
router.put('/:id', async (req: Request, res) => {
  try {
    const { id } = req.params;
    const { name, type, connection, address, isDefault, isActive } =
      req.body ?? {};
    const data: Record<string, any> = {};
    if (name !== undefined) data.name = name;
    if (type !== undefined) data.type = type;
    if (connection !== undefined) data.connection = connection;
    if (address !== undefined) data.address = address;
    if (isDefault !== undefined) data.isDefault = isDefault === true;
    if (isActive !== undefined) data.isActive = isActive !== false;

    const printer = await prisma.printer.update({
      where: { id },
      data,
    });
    return res.json(printer);
  } catch (err: any) {
    console.error(`PUT /printers/${req.params.id} error:`, err);
    return fail(res, err, 'routes/pos/printers PUT /:id');
  }
});

// DELETE /api/pos/printers/:id — delete a printer
router.delete('/:id', async (req: Request, res) => {
  try {
    const { id } = req.params;
    await prisma.printer.delete({ where: { id } });
    return res.json({ success: true });
  } catch (err: any) {
    console.error(`DELETE /printers/${req.params.id} error:`, err);
    return fail(res, err, 'routes/pos/printers DELETE /:id');
  }
});

export default router;
