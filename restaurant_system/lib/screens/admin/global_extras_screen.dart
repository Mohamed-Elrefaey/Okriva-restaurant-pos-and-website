import 'dart:convert';
import 'dart:io' show File, Directory, Platform;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/global_extras_provider.dart';
import 'package:quickserve_shared/models/global_extra_model.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import '../../services/restaurant_api_service.dart';

class GlobalExtrasScreen extends StatefulWidget {
  const GlobalExtrasScreen({super.key});
  @override
  State<GlobalExtrasScreen> createState() => _GlobalExtrasScreenState();
}

class _GlobalExtrasScreenState extends State<GlobalExtrasScreen> {
  final _searchController = TextEditingController();
  String _searchFilter = '';
  BranchProvider? _branchProvider;
  String? _lastBranchId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final branchId = context.read<BranchProvider>().currentBranchId;
      if (mounted && branchId != null) {
        context.read<GlobalExtrasProvider>().loadExtras(branchId);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bp = Provider.of<BranchProvider>(context, listen: false);
    if (_branchProvider != bp) {
      _branchProvider?.removeListener(_onBranchChanged);
      _branchProvider = bp;
      _branchProvider!.addListener(_onBranchChanged);
      _lastBranchId = bp.currentBranchId;
    }
  }

  void _onBranchChanged() {
    final id = _branchProvider?.currentBranchId;
    if (id == null || id == _lastBranchId) return;
    _lastBranchId = id;
    if (mounted) context.read<GlobalExtrasProvider>().loadExtras(id);
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
    _searchController.dispose();
    super.dispose();
  }

  List<GlobalExtra> _filtered(List<GlobalExtra> extras) {
    if (_searchFilter.isEmpty) return extras;
    final q = _searchFilter.toLowerCase();
    return extras
        .where(
          (e) =>
              e.nameAr.toLowerCase().contains(q) ||
              e.name.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(bodyBuilder: (branchId) => _buildContent(branchId));
  }

  Widget _buildContent(String branchId) {
    return Consumer<GlobalExtrasProvider>(
      builder: (context, provider, _) {
        final extras = _filtered(provider.extras);

        return Column(
          children: [
            _buildToolbar(
              context,
              provider.extras.length,
              extras.length,
              provider,
              branchId,
            ),
            const Divider(height: 1),
            if (provider.isLoading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (extras.isEmpty)
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.add_circle_outline,
                        size: 64,
                        color: Colors.grey[300],
                      ),
                      const SizedBox(height: 16),
                      const Text('لا توجد إضافات'),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('إضافة جديدة'),
                        onPressed: () => _showAddExtraDialog(branchId),
                      ),
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _buildTable(extras, branchId),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildToolbar(
    BuildContext context,
    int total,
    int filtered,
    GlobalExtrasProvider provider,
    String branchId,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.black12)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 600) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'الإضافات ($filtered)',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (filtered != total)
                      Text(
                        ' من $total',
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    IconButton(
                      icon: const Icon(Icons.download, size: 20),
                      onPressed: _downloadExtrasTemplate,
                      tooltip: 'تحميل قالب Excel',
                    ),
                    IconButton(
                      icon: const Icon(Icons.upload_file, size: 20),
                      onPressed: () => _uploadExtrasExcel(branchId),
                      tooltip: 'رفع ملف Excel',
                    ),
                    const Spacer(),
                    FloatingActionButton.small(
                      heroTag: 'add_extra',
                      onPressed: () => _showAddExtraDialog(branchId),
                      child: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _buildSearchField(),
              ],
            );
          }
          return Row(
            children: [
              Text(
                'الإضافات ($filtered)',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              if (filtered != total)
                Text(
                  ' من $total',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                ),
              const SizedBox(width: 12),
              SizedBox(width: 260, child: _buildSearchField()),
              IconButton(
                icon: const Icon(Icons.download),
                onPressed: _downloadExtrasTemplate,
                tooltip: 'تحميل قالب Excel',
              ),
              IconButton(
                icon: const Icon(Icons.upload_file),
                onPressed: () => _uploadExtrasExcel(branchId),
                tooltip: 'رفع ملف Excel',
              ),
              const Spacer(),
              FloatingActionButton.small(
                heroTag: 'add_extra',
                onPressed: () => _showAddExtraDialog(branchId),
                child: const Icon(Icons.add),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      decoration: InputDecoration(
        hintText: 'بحث...',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: _searchFilter.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchFilter = '');
                },
              )
            : null,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        isDense: true,
      ),
      onChanged: (v) => setState(() => _searchFilter = v),
    );
  }

  Widget _buildTable(List<GlobalExtra> extras, String branchId) {
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildTableHeader(),
          ...extras.asMap().entries.map(
            (entry) => _buildRow(entry.key, entry.value, branchId),
          ),
        ],
      ),
    );
  }

  Widget _buildTableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: AppTheme.primaryColor.withAlpha(20)),
      child: Row(
        children: [
          const SizedBox(
            width: 40,
            child: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const Expanded(
            flex: 3,
            child: Text(
              'الاسم (عربي)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const Expanded(
            flex: 2,
            child: Text(
              'الاسم (إنجليزي)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const Expanded(
            flex: 1,
            child: Text(
              'السعر',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 100,
            child: Text(
              'الحالة',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 100,
            child: Text(
              'الإجراءات',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(int index, GlobalExtra extra, String branchId) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: index.isEven ? Colors.grey.withAlpha(8) : null,
        border: Border(bottom: BorderSide(color: Colors.grey.withAlpha(25))),
      ),
      child: Row(
        children: [
          SizedBox(width: 40, child: Text('${index + 1}')),
          Expanded(
            flex: 3,
            child: Text(
              extra.nameAr,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          Expanded(flex: 2, child: Text(extra.name)),
          Expanded(
            flex: 1,
            child: Text(
              '${extra.price.toStringAsFixed(0)} ج.م',
              textAlign: TextAlign.center,
            ),
          ),
          SizedBox(
            width: 100,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: extra.isActive
                      ? Colors.green.withAlpha(20)
                      : Colors.red.withAlpha(20),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  extra.isActive ? 'نشط' : 'غير نشط',
                  style: TextStyle(
                    color: extra.isActive ? Colors.green : Colors.red,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 100,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!extra.isActive)
                    IconButton(
                      icon: const Icon(Icons.restore, size: 18, color: AppTheme.successColor),
                      onPressed: () => _reactivateExtra(extra.id, branchId),
                      tooltip: 'إعادة تفعيل',
                    ),
                  IconButton(
                    icon: const Icon(Icons.edit, size: 18, color: AppTheme.accentColor),
                    onPressed: () => _showEditExtraDialog(extra, branchId),
                    tooltip: 'تعديل',
                  ),
                  if (extra.isActive)
                    IconButton(
                      icon: const Icon(Icons.delete, size: 18, color: AppTheme.errorColor),
                      onPressed: () => _deleteExtra(extra.id, branchId),
                      tooltip: 'حذف',
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showAddExtraDialog(String branchId) {
    final nameArCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إضافة جديدة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameArCtrl,
              decoration: const InputDecoration(
                labelText: 'الاسم (عربي) *',
                hintText: 'مثال: جبنة إضافية',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'الاسم (إنجليزي)',
                hintText: 'مثال: Extra Cheese',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: priceCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'السعر *',
                prefixText: 'ج.م ',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (nameArCtrl.text.isEmpty || priceCtrl.text.isEmpty) return;
              final price = double.tryParse(priceCtrl.text) ?? 0;
              final api = context.read<RestaurantApiService>();
              await api.createBranchExtra(branchId, {
                'nameAr': nameArCtrl.text,
                'name': nameCtrl.text.isNotEmpty ? nameCtrl.text : nameArCtrl.text,
                'price': price,
              });
              if (ctx.mounted) {
                context.read<GlobalExtrasProvider>().loadExtras(branchId);
              }
              Navigator.pop(ctx);
            },
            child: const Text('إضافة'),
          ),
        ],
      ),
    );
  }

  void _showEditExtraDialog(GlobalExtra extra, String branchId) {
    final nameArCtrl = TextEditingController(text: extra.nameAr);
    final nameCtrl = TextEditingController(text: extra.name);
    final priceCtrl = TextEditingController(text: extra.price.toString());
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديل الإضافة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameArCtrl,
              decoration: const InputDecoration(labelText: 'الاسم (عربي)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'الاسم (إنجليزي)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: priceCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'السعر'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () async {
              final price = double.tryParse(priceCtrl.text) ?? extra.price;
              final api = context.read<RestaurantApiService>();
              await api.updateBranchExtra(branchId, extra.id, {
                'nameAr': nameArCtrl.text,
                'name': nameCtrl.text,
                'price': price,
              });
              if (ctx.mounted) {
                context.read<GlobalExtrasProvider>().loadExtras(branchId);
              }
              Navigator.pop(ctx);
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  void _deleteExtra(String id, String branchId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف إضافة'),
        content: const Text('هل أنت متأكد من حذف هذه الإضافة؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final api = context.read<RestaurantApiService>();
      Map<String, dynamic>? result;
      try {
        result = await api.deleteBranchExtra(branchId, id);
      } catch (_) {}
      if (mounted) {
        context.read<GlobalExtrasProvider>().loadExtras(branchId);
        if (result != null) {
          final isSoft = result['softDelete'] == true;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(isSoft ? 'تم تعطيل الإضافة (لها طلبات مرتبطة)' : 'تم حذف الإضافة'),
              backgroundColor: isSoft ? Colors.orange : AppTheme.successColor,
              action: isSoft
                  ? SnackBarAction(
                      label: 'تراجع',
                      textColor: Colors.white,
                      onPressed: () => _reactivateExtra(id, branchId),
                    )
                  : null,
            ),
          );
        }
      }
    }
  }

  Future<void> _reactivateExtra(String id, String branchId) async {
    try {
      final api = context.read<RestaurantApiService>();
      await api.reactivateBranchExtra(branchId, id);
      if (mounted) {
        context.read<GlobalExtrasProvider>().loadExtras(branchId);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إعادة تفعيل الإضافة'), backgroundColor: AppTheme.successColor),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل الإعادة: $e'), backgroundColor: AppTheme.errorColor),
        );
      }
    }
  }

  Future<void> _uploadExtrasExcel(String branchId) async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls'],
        withData: true,
      );

      if (result == null) return;

      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل قراءة الملف'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
        return;
      }

      if (!context.mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('جاري الرفع...'),
          content: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Text('يتم رفع الملف وإضافة الإضافات'),
            ],
          ),
        ),
      );

      final token = context.read<RestaurantApiService>().token;
      if (token == null) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('⚠️ Token not available'), backgroundColor: Colors.red));
        return;
      }
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('${UrlHelper.getApiUrl()}/branches/$branchId/extras/upload'),
      );
      request.headers['Authorization'] = 'Bearer $token';
      request.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: file.name),
      );

      final streamed = await request.send();
      final responseBody = await streamed.stream.bytesToString();
      final data = jsonDecode(responseBody);

      if (context.mounted) {
        Navigator.pop(context);
      }

      if (streamed.statusCode == 200 && data['success'] == true) {
        final provider = context.read<GlobalExtrasProvider>();
        final bid = context.read<BranchProvider>().currentBranchId;
        if (bid != null) await provider.loadExtras(bid);

        if (context.mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('تم إضافة ${data['count']} إضافة'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(data['message'] ?? ''),
                  if (data['errors'] != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      'الأخطاء:',
                      style: TextStyle(color: AppTheme.errorColor),
                    ),
                    ...((data['errors'] as List).map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• سطر ${e['row']}: ${e['message']}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    )),
                  ],
                ],
              ),
              actions: [
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('حسناً'),
                ),
              ],
            ),
          );
        }
      } else {
        final errors = data['errors'] as List?;
        if (context.mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('خطأ في الرفع'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(data['message'] ?? data['error'] ?? 'فشل رفع الملف'),
                  if (errors != null && errors.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ...errors.map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• سطر ${e['row']}: ${e['message']}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إغلاق'),
                ),
              ],
            ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('خطأ في رفع الملف: $e'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  Future<void> _downloadExtrasTemplate() async {
    try {
      final token = context.read<RestaurantApiService>().token;
      if (token == null) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('⚠️ Token not available'), backgroundColor: Colors.red));
        return;
      }
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/global-extras/download-template'),
        headers: {'Authorization': 'Bearer $token'},
      );

      if (response.statusCode == 200) {
        final dir = _getDownloadsDir();
        final file = File('${dir.path}/extras_template.xlsx');
        await file.writeAsBytes(response.bodyBytes);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('تم حفظ القالب في مجلد التحميلات'),
              backgroundColor: AppTheme.successColor,
            ),
          );
        }
      } else {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('فشل تحميل القالب'),
              backgroundColor: AppTheme.errorColor,
            ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('خطأ: $e'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  Directory _getDownloadsDir() {
    if (Platform.isWindows) {
      final home = Platform.environment['USERPROFILE'] ?? '';
      return Directory('$home\\Downloads');
    }
    final home = Platform.environment['HOME'] ?? '';
    return Directory('$home/Downloads');
  }
}
