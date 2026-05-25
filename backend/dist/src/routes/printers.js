"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const router = (0, express_1.Router)();
const VALID_TYPES = ['KITCHEN', 'INVOICE', 'BOTH'];
// PDF = testing-mode: send PDF to any installed Windows printer (inkjet/laser).
// USB / TCP = production thermal ESC/POS via unified_esc_pos_printer.
const VALID_CONNECTIONS = ['USB', 'TCP', 'PDF'];
/**
 * Validate a printer payload. Returns an Arabic error string on the first
 * failure, or null when the payload is acceptable. The frontend reads
 * `response['error']` verbatim — keep messages user-facing.
 *
 * `isUpdate` allows partial payloads (only validate fields that are present).
 */
function validatePrinter(body, isUpdate = false) {
    const name = typeof body.name === 'string' ? body.name.trim() : '';
    const type = typeof body.type === 'string' ? body.type : '';
    const connection = typeof body.connection === 'string' ? body.connection : '';
    const address = typeof body.address === 'string' ? body.address.trim() : '';
    // usbVid is no longer required for validation — name/address are sufficient.
    if (!isUpdate || body.name !== undefined) {
        if (!name)
            return 'اسم الطابعة مطلوب';
    }
    if (!isUpdate || body.type !== undefined) {
        if (!type)
            return 'نوع الإيصالات مطلوب';
        if (!VALID_TYPES.includes(type))
            return 'نوع الإيصالات غير صحيح';
    }
    if (!isUpdate || body.connection !== undefined) {
        if (!connection)
            return 'نوع الاتصال مطلوب';
        if (!VALID_CONNECTIONS.includes(connection))
            return 'نوع الاتصال غير صحيح';
    }
    // Per-connection field requirements (only enforced when connection is supplied
    // in the payload — partial updates that don't change connection are allowed).
    //
    // Note: USB does NOT require usbVid. The spooler name (delivered as `address`
    // by the client, or carried by `name`) is sufficient for connection — VID/PID
    // are only used by UsbMonitorService for live SetupAPI presence detection, and
    // the live-status code already handles the empty-VID case by falling back to
    // spooler manager state. Many printers in the merged scan don't get a VID
    // (spooler name doesn't fuzzy-match the SetupAPI device name); rejecting them
    // would block valid configurations.
    if (!isUpdate || body.connection !== undefined) {
        if (connection === 'TCP' && !address) {
            return 'عنوان IP مطلوب لطابعة الشبكة';
        }
        // USB just needs name (already validated above) — address is the printer
        // name supplied by the client, which is what unified_esc_pos_printer uses.
    }
    return null;
}
/** Map a Prisma error to an Arabic message. Falls back to the supplied default. */
function arabicForPrismaError(err, fallback) {
    // P2002 = unique constraint violation, P2003 = FK violation, P2025 = record not found
    const code = err?.code;
    if (code === 'P2002')
        return { status: 409, error: 'يوجد بالفعل طابعة بنفس الاسم' };
    if (code === 'P2025')
        return { status: 404, error: 'الطابعة غير موجودة' };
    if (code === 'P2003')
        return { status: 400, error: 'بيانات الطابعة مرتبطة بسجل غير موجود' };
    return { status: 500, error: fallback };
}
router.get('/', async (_req, res) => {
    try {
        const printers = await index_1.prisma.printer.findMany({
            where: { isActive: true },
            orderBy: [{ type: 'asc' }, { name: 'asc' }],
        });
        res.json(printers);
    }
    catch (error) {
        console.error('Error listing printers:', error);
        res.status(500).json({ error: 'خطأ في جلب الطابعات' });
    }
});
router.post('/', async (req, res) => {
    const validationError = validatePrinter(req.body);
    if (validationError) {
        return res.status(400).json({ error: validationError });
    }
    try {
        const { name, type, connection, address, usbVid, usbPid, isDefault } = req.body;
        if (isDefault) {
            await index_1.prisma.printer.updateMany({
                where: { type },
                data: { isDefault: false },
            });
        }
        const data = {
            name: String(name).trim(),
            type,
            connection,
            address: typeof address === 'string' ? address.trim() : null,
            isDefault: isDefault === true,
        };
        if (usbVid != null && usbVid !== '')
            data.usbVid = String(usbVid).trim();
        if (usbPid != null && usbPid !== '')
            data.usbPid = String(usbPid).trim();
        const printer = await index_1.prisma.printer.create({ data });
        res.json(printer);
    }
    catch (error) {
        console.error('Error adding printer:', error);
        const mapped = arabicForPrismaError(error, 'خطأ في إضافة الطابعة');
        res.status(mapped.status).json({ error: mapped.error });
    }
});
router.put('/:id', async (req, res) => {
    const validationError = validatePrinter(req.body, true);
    if (validationError) {
        return res.status(400).json({ error: validationError });
    }
    try {
        const { name, type, connection, address, usbVid, usbPid, isActive, isDefault } = req.body;
        if (isDefault) {
            await index_1.prisma.printer.updateMany({
                where: { type },
                data: { isDefault: false },
            });
        }
        const data = {};
        if (name !== undefined)
            data.name = String(name).trim();
        if (type !== undefined)
            data.type = type;
        if (connection !== undefined)
            data.connection = connection;
        if (address !== undefined)
            data.address = typeof address === 'string' ? address.trim() : null;
        if (isActive !== undefined)
            data.isActive = isActive === true;
        if (isDefault !== undefined)
            data.isDefault = isDefault === true;
        if (usbVid != null && usbVid !== '')
            data.usbVid = String(usbVid).trim();
        if (usbPid != null && usbPid !== '')
            data.usbPid = String(usbPid).trim();
        const printer = await index_1.prisma.printer.update({
            where: { id: req.params.id },
            data,
        });
        res.json(printer);
    }
    catch (error) {
        console.error('Error updating printer:', error);
        const mapped = arabicForPrismaError(error, 'خطأ في تحديث الطابعة');
        res.status(mapped.status).json({ error: mapped.error });
    }
});
router.post('/:id/test', async (req, res) => {
    try {
        const printer = await index_1.prisma.printer.findUnique({
            where: { id: req.params.id },
        });
        if (!printer) {
            return res.status(404).json({ error: 'الطابعة غير موجودة' });
        }
        // Test print is initiated by the Flutter client directly (raw ESC/POS bytes).
        // This endpoint exists for logging/audit purposes only.
        console.log(`🖨️ Test print logged for ${printer.name} (${printer.connection})`);
        res.json({ success: true, message: `تم تسجيل اختبار الطباعة لـ ${printer.name}` });
    }
    catch (error) {
        console.error('Error logging printer test:', error);
        res.status(500).json({ error: 'خطأ في اختبار الطابعة' });
    }
});
router.delete('/:id', async (req, res) => {
    try {
        await index_1.prisma.printer.delete({
            where: { id: req.params.id },
        });
        res.json({ success: true });
    }
    catch (error) {
        console.error('Error deleting printer:', error);
        const mapped = arabicForPrismaError(error, 'خطأ في حذف الطابعة');
        res.status(mapped.status).json({ error: mapped.error });
    }
});
exports.default = router;
//# sourceMappingURL=printers.js.map