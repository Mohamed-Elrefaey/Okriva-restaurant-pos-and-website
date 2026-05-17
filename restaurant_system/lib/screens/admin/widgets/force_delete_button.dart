import 'package:flutter/material.dart';
import 'package:quickserve_shared/utils/app_theme.dart';

class ForceDeleteButton extends StatelessWidget {
  final String entityName;
  final String entityType;
  final Future<void> Function() onConfirmed;

  const ForceDeleteButton({
    super.key,
    required this.entityName,
    required this.entityType,
    required this.onConfirmed,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.delete_forever, size: 18, color: AppTheme.errorColor),
      tooltip: 'حذف نهائي',
      onPressed: () => _showDialog(context),
    );
  }

  Future<void> _showDialog(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.red),
              SizedBox(width: 8),
              Text('حذف نهائي'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('هل أنت متأكد من الحذف النهائي لـ "$entityName"؟'),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'تحذير: هذا الإجراء لا يمكن التراجع عنه!',
                      style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    Text('• سيتم حذف $entityType من هذا الفرع نهائياً', style: const TextStyle(fontSize: 12)),
                    const Text('• الطلبات السابقة ستحتفظ ببياناتها كاملة', style: TextStyle(fontSize: 12)),
                    const Text('• الفروع الأخرى غير متأثرة', style: TextStyle(fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('تأكيد الحذف النهائي'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true && context.mounted) {
      await onConfirmed();
    }
  }
}
