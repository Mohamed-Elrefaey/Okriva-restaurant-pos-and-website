import { Router } from 'express';
import { prisma } from '../index';

const router = Router();

router.get('/', async (req, res) => {
  try {
    const printers = await prisma.printer.findMany({
      where: { isActive: true },
      orderBy: [{ type: 'asc' }, { name: 'asc' }],
    });
    res.json(printers);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب الطابعات' });
  }
});

router.post('/', async (req, res) => {
  try {
    const { name, type, connection, address, isDefault } = req.body;

    if (isDefault) {
      await prisma.printer.updateMany({
        where: { type },
        data: { isDefault: false },
      });
    }

    const printer = await prisma.printer.create({
      data: { name, type, connection, address, isDefault: isDefault || false },
    });
    res.json(printer);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في إضافة الطابعة' });
  }
});

router.put('/:id', async (req, res) => {
  try {
    const { name, type, connection, address, isActive, isDefault } = req.body;

    if (isDefault) {
      await prisma.printer.updateMany({
        where: { type },
        data: { isDefault: false },
      });
    }

    const printer = await prisma.printer.update({
      where: { id: req.params.id },
      data: { name, type, connection, address, isActive, isDefault },
    });
    res.json(printer);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في تحديث الطابعة' });
  }
});

router.post('/:id/test', async (req, res) => {
  try {
    const printer = await prisma.printer.findUnique({
      where: { id: req.params.id },
    });

    if (!printer) {
      return res.status(404).json({ error: 'الطابعة غير موجودة' });
    }

    // Simulate print test - in production, would send to actual printer
    console.log(`🖨️ Test print to ${printer.name} (${printer.connection})`);
    
    res.json({ success: true, message: `تم إرسال اختبار الطباعة إلى ${printer.name}` });
  } catch (error) {
    res.status(500).json({ error: 'خطأ في اختبار الطابعة' });
  }
});

router.delete('/:id', async (req, res) => {
  try {
    await prisma.printer.delete({
      where: { id: req.params.id },
    });
    res.json({ success: true });
  } catch (error) {
    res.status(500).json({ error: 'خطأ في حذف الطابعة' });
  }
});

export default router;
