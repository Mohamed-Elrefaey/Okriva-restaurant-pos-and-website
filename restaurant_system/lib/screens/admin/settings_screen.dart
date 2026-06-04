import 'dart:convert';
import 'package:bcrypt/bcrypt.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:uuid/uuid.dart';
import '../../services/local_database.dart';
import '../../services/restaurant_api_service.dart';
import '../../services/catalog/catalog_server_sync.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isLoadingSettings = true;
  bool _isSaving = false;

  // ── Restaurant profile ────────────────────────────────────────────────────
  String? _currentLogoBase64;
  bool _isUploadingLogo = false;
  final _nameArCtrl = TextEditingController();
  final _nameEnCtrl = TextEditingController();
  final List<TextEditingController> _phoneCtrlList = [];
  static const int _maxPhones = 10;

  // ── Time Settings ─────────────────────────────────────────────────────────
  bool _isLoadingTime = true;
  bool _isSavingTime = false;
  String _timeMode = 'auto';
  int _timeOffsetMinutes = 0;
  DateTime _manualDateTime = DateTime.now();
  String _timezone = 'Africa/Cairo';
  String _timeFormat = '24h';
  String _dateFormat = 'dd/MM/yyyy';

  // ── Branches ──────────────────────────────────────────────────────────────
  bool _isLoadingBranches = true;
  List<Map<String, dynamic>> _branches = [];
  bool _webOrdersEnabled = true;
  bool _isTogglingWebOrders = false;

  // ── Users ─────────────────────────────────────────────────────────────────
  bool _isLoadingUsers = true;
  List<Map<String, dynamic>> _users = [];

  static const _kTimezones = [
    'Africa/Cairo',
    'Asia/Riyadh',
    'Asia/Dubai',
    'Asia/Kuwait',
    'Asia/Bahrain',
    'Asia/Muscat',
    'Asia/Baghdad',
    'Asia/Aden',
    'Africa/Tripoli',
    'Africa/Tunis',
    'Africa/Algiers',
    'Africa/Casablanca',
    'Asia/Amman',
    'Asia/Beirut',
    'Asia/Damascus',
    'Asia/Jerusalem',
    'Europe/Istanbul',
  ];

  static const _kTimezoneLabels = {
    'Africa/Cairo': 'مصر (القاهرة)',
    'Asia/Riyadh': 'السعودية (الرياض)',
    'Asia/Dubai': 'الإمارات (دبي)',
    'Asia/Kuwait': 'الكويت',
    'Asia/Bahrain': 'البحرين',
    'Asia/Muscat': 'عُمان (مسقط)',
    'Asia/Baghdad': 'العراق (بغداد)',
    'Asia/Aden': 'اليمن (عدن)',
    'Africa/Tripoli': 'ليبيا (طرابلس)',
    'Africa/Tunis': 'تونس',
    'Africa/Algiers': 'الجزائر',
    'Africa/Casablanca': 'المغرب (الدار البيضاء)',
    'Asia/Amman': 'الأردن (عمّان)',
    'Asia/Beirut': 'لبنان (بيروت)',
    'Asia/Damascus': 'سوريا (دمشق)',
    'Asia/Jerusalem': 'فلسطين (القدس)',
    'Europe/Istanbul': 'تركيا (إسطنبول)',
  };

  static const _kDateFormats = [
    'dd/MM/yyyy',
    'MM/dd/yyyy',
    'yyyy-MM-dd',
    'dd-MM-yyyy',
    'dd MMM yyyy',
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _nameArCtrl.dispose();
    _nameEnCtrl.dispose();
    for (final c in _phoneCtrlList) c.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadSettings(),
      _loadTimeSettings(),
      _loadBranches(),
      _loadUsers(),
      _loadWebOrdersStatus(),
    ]);
  }

  Future<void> _loadWebOrdersStatus() async {
    try {
      final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
      if (slug != null) {
        final row = await OfflineDatabaseService.getRestaurant(slug);
        if (row != null) {
          _webOrdersEnabled = row['accepting_web_orders'] == 1;
        }
      }
      final api = context.read<RestaurantApiService>();
      if (api.token != null) {
        final status = await api.getWebOrdersStatus();
        _webOrdersEnabled = status.acceptingWebOrders;
        final lastSlug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
        if (lastSlug != null) {
          await OfflineDatabaseService.updateWebOrdersStatus(lastSlug, _webOrdersEnabled);
        }
      }
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _loadUsers() async {
    setState(() => _isLoadingUsers = true);
    try {
      final rows = await LocalDatabase.getActiveUsers();
      if (mounted)
        setState(() {
          _users = rows;
          _isLoadingUsers = false;
        });
    } catch (_) {
      if (mounted) setState(() => _isLoadingUsers = false);
    }
  }

  // ── Restaurant profile ────────────────────────────────────────────────────

  Future<void> _loadSettings() async {
    setState(() => _isLoadingSettings = true);
    try {
      final profile = await LocalDatabase.getRestaurantProfile();
      if (!mounted) return;

      final phones = _decodePhonesJson(profile?['phone_numbers'] as String?);
      final controllers = phones
          .map((p) => TextEditingController(text: p))
          .toList();

      setState(() {
        _currentLogoBase64 = profile?['logo_base64'] as String?;
        _nameArCtrl.text = profile?['name_ar'] as String? ?? '';
        _nameEnCtrl.text = profile?['name_en'] as String? ?? '';
        for (final c in _phoneCtrlList) c.dispose();
        _phoneCtrlList
          ..clear()
          ..addAll(controllers);
        _isLoadingSettings = false;
      });

      // Seed SettingsProvider
      context.read<SettingsProvider>().updateSettings(
        logoUrl: _currentLogoBase64,
        nameAr: _nameArCtrl.text.isNotEmpty ? _nameArCtrl.text : null,
        nameEn: _nameEnCtrl.text.isNotEmpty ? _nameEnCtrl.text : null,
        phoneNumbers: profile?['phone_numbers'] as String?,
      );
    } catch (e) {
      if (mounted) setState(() => _isLoadingSettings = false);
    }
  }

  Future<void> _saveSettings() async {
    final nameAr = _nameArCtrl.text.trim();
    if (nameAr.isEmpty) {
      _snack('الاسم بالعربية مطلوب', error: true);
      return;
    }
    final nameEn = _nameEnCtrl.text.trim();
    final phones = _phoneCtrlList
        .map((c) => c.text.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    final phonesJson = jsonEncode(phones);

    setState(() => _isSaving = true);
    try {
      await LocalDatabase.updateRestaurantProfile(
        nameAr: nameAr,
        nameEn: nameEn.isNotEmpty ? nameEn : null,
        phoneNumbers: phonesJson,
      );
      if (mounted) {
        context.read<SettingsProvider>().updateSettings(
          nameAr: nameAr,
          nameEn: nameEn.isNotEmpty ? nameEn : null,
          phoneNumbers: phonesJson,
        );
        _snack('تم حفظ الإعدادات');
      }
      CatalogServerSync.pushCatalogToServer().catchError((_) {});
    } catch (e) {
      if (mounted) _snack('خطأ: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // ── Logo ──────────────────────────────────────────────────────────────────

  Future<void> _pickLogo() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final bytes = result.files.first.bytes;
    if (bytes == null) return;
    if (bytes.lengthInBytes > 2 * 1024 * 1024) {
      _snack('حجم الصورة يتجاوز 2 ميغابايت', error: true);
      return;
    }
    final ext = (result.files.first.extension ?? 'png').toLowerCase();
    final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
    final dataUri = 'data:$mime;base64,${base64Encode(bytes)}';

    setState(() => _isUploadingLogo = true);
    try {
      await LocalDatabase.updateRestaurantProfile(logoBase64: dataUri);
      if (mounted) {
        context.read<SettingsProvider>().updateSettings(logoUrl: dataUri);
        setState(() => _currentLogoBase64 = dataUri);
      }
    } catch (e) {
      if (mounted) _snack('خطأ: $e', error: true);
    } finally {
      if (mounted) setState(() => _isUploadingLogo = false);
    }
  }

  Future<void> _deleteLogo() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الشعار'),
        content: const Text('هل تريد حذف شعار المطعم؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _isUploadingLogo = true);
    try {
      await LocalDatabase.updateRestaurantProfile(clearLogo: true);
      if (mounted) {
        context.read<SettingsProvider>().clearLogo();
        setState(() => _currentLogoBase64 = null);
      }
    } catch (e) {
      if (mounted) _snack('خطأ: $e', error: true);
    } finally {
      if (mounted) setState(() => _isUploadingLogo = false);
    }
  }

  // ── Time Settings ─────────────────────────────────────────────────────────

  Future<void> _loadTimeSettings() async {
    setState(() => _isLoadingTime = true);
    try {
      final mode = await OfflineDatabaseService.getPreference('time_mode');
      final offset = await OfflineDatabaseService.getPreference(
        'time_offset_minutes',
      );
      final tz = await OfflineDatabaseService.getPreference('timezone');
      final fmt = await OfflineDatabaseService.getPreference('time_format');
      final dateFmt = await OfflineDatabaseService.getPreference('date_format');
      final baseStr = await OfflineDatabaseService.getPreference(
        'manual_base_time',
      );
      if (!mounted) return;
      setState(() {
        _timeMode = mode ?? 'auto';
        _timeOffsetMinutes = int.tryParse(offset ?? '0') ?? 0;
        _timezone = tz ?? 'Africa/Cairo';
        _timeFormat = fmt ?? '24h';
        _dateFormat = dateFmt ?? 'dd/MM/yyyy';
        if (baseStr != null)
          _manualDateTime = DateTime.tryParse(baseStr) ?? DateTime.now();
        _isLoadingTime = false;
      });
      // Apply to provider
      await context.read<TimeSettingsProvider>().applyFromJson({
        'timeMode': _timeMode,
        'timeOffsetMinutes': _timeOffsetMinutes,
        'timezone': _timezone,
        'timeFormat': _timeFormat,
        'dateFormat': _dateFormat,
        if (baseStr != null) 'manualBaseTime': baseStr,
      });
      await TimeHelper.reload();
    } catch (e) {
      if (mounted) setState(() => _isLoadingTime = false);
    }
  }

  Future<void> _saveTimeSettings() async {
    setState(() => _isSavingTime = true);
    try {
      final now = DateTime.now().toIso8601String();
      await OfflineDatabaseService.savePreference('time_mode', _timeMode);
      await OfflineDatabaseService.savePreference(
        'time_offset_minutes',
        '$_timeOffsetMinutes',
      );
      await OfflineDatabaseService.savePreference('timezone', _timezone);
      await OfflineDatabaseService.savePreference('time_format', _timeFormat);
      await OfflineDatabaseService.savePreference('date_format', _dateFormat);
      if (_timeMode == 'manual') {
        await OfflineDatabaseService.savePreference(
          'manual_base_time',
          _manualDateTime.toIso8601String(),
        );
        await OfflineDatabaseService.savePreference('manual_base_set_at', now);
      } else {
        await OfflineDatabaseService.savePreference('manual_base_time', '');
        await OfflineDatabaseService.savePreference('manual_base_set_at', '');
      }
      if (!mounted) return;
      final tsp = context.read<TimeSettingsProvider>();
      await tsp.applyFromJson({
        'timeMode': _timeMode,
        'timeOffsetMinutes': _timeOffsetMinutes,
        'timezone': _timezone,
        'timeFormat': _timeFormat,
        'dateFormat': _dateFormat,
        if (_timeMode == 'manual') ...{
          'manualBaseTime': _manualDateTime.toIso8601String(),
          'manualBaseSetAt': now,
        },
      });
      await TimeHelper.reload();
      _snack('تم حفظ إعدادات الوقت');
    } catch (e) {
      if (mounted) _snack('خطأ: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSavingTime = false);
    }
  }

  Future<void> _pickManualDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _manualDateTime,
      firstDate: DateTime(2020),
      lastDate: DateTime(2099),
    );
    if (picked != null && mounted) {
      setState(() {
        _manualDateTime = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _manualDateTime.hour,
          _manualDateTime.minute,
        );
      });
    }
  }

  Future<void> _pickManualTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_manualDateTime),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(
          ctx,
        ).copyWith(alwaysUse24HourFormat: _timeFormat == '24h'),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _manualDateTime = DateTime(
          _manualDateTime.year,
          _manualDateTime.month,
          _manualDateTime.day,
          picked.hour,
          picked.minute,
        );
      });
    }
  }

  // ── Branches ──────────────────────────────────────────────────────────────

  Future<void> _loadBranches() async {
    setState(() => _isLoadingBranches = true);
    try {
      final list = await LocalDatabase.getLocalBranches();
      if (mounted)
        setState(() {
          _branches = list;
          _isLoadingBranches = false;
        });
    } catch (_) {
      if (mounted) setState(() => _isLoadingBranches = false);
    }
  }

  Future<void> _showBranchDialog({Map<String, dynamic>? branch}) async {
    final isEdit = branch != null;
    final nameCtrl = TextEditingController(
      text: isEdit ? branch!['name_ar'] as String? ?? '' : '',
    );
    final addressCtrl = TextEditingController(
      text: isEdit ? branch!['address'] as String? ?? '' : '',
    );
    final phoneCtrl = TextEditingController(
      text: isEdit ? branch!['phone'] as String? ?? '' : '',
    );
    final ipCtrl = TextEditingController(
      text: isEdit ? branch!['ip_address'] as String? ?? '' : '',
    );
    bool isMain = isEdit ? (branch!['is_main'] as int? ?? 0) == 1 : false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(isEdit ? 'تعديل فرع' : 'إضافة فرع جديد'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  textDirection: TextDirection.rtl,
                  decoration: const InputDecoration(
                    labelText: 'اسم الفرع *',
                    border: OutlineInputBorder(),
                  ),
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: addressCtrl,
                  textDirection: TextDirection.rtl,
                  decoration: const InputDecoration(
                    labelText: 'العنوان',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'رقم الهاتف',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ipCtrl,
                  decoration: const InputDecoration(
                    labelText: 'عنوان IP (للمزامنة المحلية)',
                    hintText: '192.168.1.x',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('فرع رئيسي'),
                  value: isMain,
                  onChanged: (v) => setDlg(() => isMain = v ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                Navigator.pop(ctx);

                final data = <String, dynamic>{
                  'id': isEdit ? branch!['id'] : const Uuid().v4(),
                  'restaurant_id': isEdit
                      ? branch!['restaurant_id']
                      : await LocalDatabase.resolveRestaurantId() ?? '',
                  'name': name,
                  'name_ar': name,
                  'slug': name.toLowerCase().replaceAll(' ', '-'),
                  'address': addressCtrl.text.trim(),
                  'phone': phoneCtrl.text.trim(),
                  'ip_address': ipCtrl.text.trim(),
                  'is_main': isMain ? 1 : 0,
                  'is_active': 1,
                  'web_orders_enabled': isEdit
                      ? (branch!['web_orders_enabled'] ?? 1)
                      : 1,
                };
                await LocalDatabase.saveBranchLocal(data);
                if (isMain) {
                  // Clear main flag on all other branches
                  final db = await LocalDatabase.database;
                  await db.rawUpdate(
                    'UPDATE branch SET is_main = 0 WHERE id != ?',
                    [data['id']],
                  );
                }
                await _loadBranches();
              },
              child: Text(isEdit ? 'حفظ' : 'إضافة'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteBranch(Map<String, dynamic> branch) async {
    final isMain = (branch['is_main'] as int? ?? 0) == 1;
    if (isMain) {
      _snack('لا يمكن حذف الفرع الرئيسي', error: true);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف فرع'),
        content: Text('هل تريد حذف الفرع "${branch['name_ar']}"؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await LocalDatabase.deleteBranchLocal(branch['id'] as String);
      await _loadBranches();
    }
  }

  Future<void> _toggleWebOrders(bool enabled) async {
    setState(() => _isTogglingWebOrders = true);
    try {
      final api = context.read<RestaurantApiService>();
      if (api.token != null) {
        final result = await api.updateWebOrdersStatus(enabled);
        if (result.success) {
          _webOrdersEnabled = result.acceptingWebOrders;
          final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
          if (slug != null) {
            await OfflineDatabaseService.updateWebOrdersStatus(slug, _webOrdersEnabled);
          }
        }
      } else {
        _webOrdersEnabled = enabled;
        final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
        if (slug != null) {
          await OfflineDatabaseService.updateWebOrdersStatus(slug, enabled);
        }
      }
    } catch (e) {
      _snack('خطأ في تحديث حالة طلبات الموقع: $e', error: true);
    }
    if (mounted) setState(() => _isTogglingWebOrders = false);
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  List<String> _decodePhonesJson(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) return decoded.cast<String>();
    } catch (_) {}
    return [];
  }

  void _addPhone() {
    if (_phoneCtrlList.length >= _maxPhones) return;
    setState(() => _phoneCtrlList.add(TextEditingController()));
  }

  void _removePhone(int i) {
    setState(() {
      _phoneCtrlList[i].dispose();
      _phoneCtrlList.removeAt(i);
    });
  }

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? Colors.red : null),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          'الإعدادات',
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 24),

        // ── Restaurant settings card ──────────────────────────────────────
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: _isLoadingSettings
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: CircularProgressIndicator(),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'إعدادات المطعم',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 24),
                      _buildLogoSection(),
                      const Divider(height: 40),
                      _buildNameSection(),
                      const Divider(height: 40),
                      _buildPhonesSection(),
                      const SizedBox(height: 32),
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: ElevatedButton.icon(
                          icon: _isSaving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.save),
                          label: const Text(
                            'حفظ الإعدادات',
                            style: TextStyle(fontSize: 16),
                          ),
                          onPressed: _isSaving ? null : _saveSettings,
                        ),
                      ),
                    ],
                  ),
          ),
        ),

        const SizedBox(height: 24),

        // ── Time/Date settings ────────────────────────────────────────────
        _buildTimeSettingsCard(),

        const SizedBox(height: 24),

        // ── Branch management ─────────────────────────────────────────────
        _buildBranchCard(),

        const SizedBox(height: 24),

        // ── User management ───────────────────────────────────────────────
        _buildUsersCard(),

        const SizedBox(height: 24),

        // ── System info ───────────────────────────────────────────────────
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'معلومات النظام',
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                _infoTile('الإصدار', '2.0.0'),
                const Divider(),
                _infoTile('وضع التشغيل', 'مستقل (لا يحتاج سيرفر)'),
                const Divider(),
                _infoTile('قاعدة البيانات', 'محلية (SQLite)'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ── Logo section ──────────────────────────────────────────────────────────

  Widget _buildLogoSection() {
    final hasLogo =
        _currentLogoBase64 != null && _currentLogoBase64!.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(Icons.image_outlined, 'شعار المطعم'),
        const SizedBox(height: 12),
        Container(
          width: 150,
          height: 150,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: hasLogo
                ? _buildLogoImage(_currentLogoBase64!)
                : Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 60,
                    color: Colors.grey.shade400,
                  ),
          ),
        ),
        const SizedBox(height: 12),
        if (!hasLogo) ...[
          const Text(
            'PNG أو JPG — الحجم الأقصى 2 ميغابايت',
            style: TextStyle(color: Colors.grey, fontSize: 12),
          ),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            icon: _isUploadingLogo
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.upload_file, size: 18),
            label: const Text('اختر صورة'),
            onPressed: _isUploadingLogo ? null : _pickLogo,
          ),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          icon: _isUploadingLogo
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_outline, size: 18, color: Colors.red),
          label: const Text('حذف اللوجو', style: TextStyle(color: Colors.red)),
          onPressed: _isUploadingLogo ? null : _deleteLogo,
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: Colors.red),
          ),
        ),
      ],
    );
  }

  Widget _buildLogoImage(String logo) {
    if (logo.startsWith('http')) {
      return Image.network(
        logo,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const Icon(
          Icons.broken_image_outlined,
          size: 40,
          color: Colors.grey,
        ),
      );
    }
    try {
      final bytes = base64Decode(logo.split(',').last);
      return Image.memory(bytes, fit: BoxFit.contain);
    } catch (_) {
      return const Icon(
        Icons.broken_image_outlined,
        size: 40,
        color: Colors.grey,
      );
    }
  }

  // ── Name section ──────────────────────────────────────────────────────────

  Widget _buildNameSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(Icons.restaurant_outlined, 'اسم المطعم'),
        const SizedBox(height: 14),
        TextField(
          controller: _nameArCtrl,
          textDirection: TextDirection.rtl,
          decoration: const InputDecoration(
            labelText: 'الاسم بالعربية *',
            hintText: 'مطعم قصر الشام',
            prefixIcon: Icon(Icons.translate),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _nameEnCtrl,
          decoration: const InputDecoration(
            labelText: 'الاسم بالإنجليزية (اختياري)',
            hintText: 'Al Sham Restaurant',
            prefixIcon: Icon(Icons.translate),
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  // ── Phones section ────────────────────────────────────────────────────────

  Widget _buildPhonesSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(Icons.phone_outlined, 'أرقام الهاتف'),
        const SizedBox(height: 4),
        const Text(
          'الحد الأقصى 10 أرقام',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 14),
        if (_phoneCtrlList.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'لا توجد أرقام — اضغط "إضافة رقم"',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          ),
        ...List.generate(
          _phoneCtrlList.length,
          (i) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _phoneCtrlList[i],
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: 'رقم ${i + 1}',
                      prefixIcon: const Icon(Icons.phone),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(
                    Icons.remove_circle_outline,
                    color: Colors.red,
                  ),
                  onPressed: () => _removePhone(i),
                ),
              ],
            ),
          ),
        ),
        if (_phoneCtrlList.length < _maxPhones)
          TextButton.icon(
            icon: const Icon(Icons.add, size: 18),
            label: Text(
              '+ إضافة رقم جديد',
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
            onPressed: _addPhone,
          ),
      ],
    );
  }

  // ── Time Settings Card ────────────────────────────────────────────────────

  Widget _buildTimeSettingsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: _isLoadingTime
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: CircularProgressIndicator(),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.access_time,
                        color: Theme.of(context).colorScheme.primary,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'إعدادات الوقت والتاريخ',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'تحكم في كيفية عرض الوقت والتاريخ على الفواتير',
                    style: TextStyle(color: Colors.grey, fontSize: 13),
                  ),
                  const Divider(height: 32),

                  _sectionLabel(Icons.radio_button_checked, 'وضع الوقت'),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'auto',
                        label: Text('تلقائي'),
                        icon: Icon(Icons.auto_mode),
                      ),
                      ButtonSegment(
                        value: 'manual',
                        label: Text('يدوي'),
                        icon: Icon(Icons.edit_calendar),
                      ),
                    ],
                    selected: {_timeMode},
                    onSelectionChanged: (s) =>
                        setState(() => _timeMode = s.first),
                  ),
                  const Divider(height: 32),

                  if (_timeMode == 'auto') ...[
                    _sectionLabel(Icons.tune, 'فرق التوقيت (دقائق)'),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        IconButton(
                          onPressed: () =>
                              setState(() => _timeOffsetMinutes -= 15),
                          icon: const Icon(Icons.remove_circle_outline),
                          tooltip: '−15 دقيقة',
                        ),
                        IconButton(
                          onPressed: () =>
                              setState(() => _timeOffsetMinutes -= 1),
                          icon: const Icon(Icons.remove),
                          tooltip: '−1 دقيقة',
                        ),
                        SizedBox(
                          width: 80,
                          child: TextFormField(
                            key: ValueKey(_timeOffsetMinutes),
                            initialValue: _timeOffsetMinutes.toString(),
                            textAlign: TextAlign.center,
                            keyboardType: const TextInputType.numberWithOptions(
                              signed: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^-?\d*'),
                              ),
                            ],
                            decoration: const InputDecoration(
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                              isDense: true,
                            ),
                            onChanged: (v) {
                              final n = int.tryParse(v);
                              if (n != null)
                                setState(() => _timeOffsetMinutes = n);
                            },
                          ),
                        ),
                        IconButton(
                          onPressed: () =>
                              setState(() => _timeOffsetMinutes += 1),
                          icon: const Icon(Icons.add),
                          tooltip: '+1 دقيقة',
                        ),
                        IconButton(
                          onPressed: () =>
                              setState(() => _timeOffsetMinutes += 15),
                          icon: const Icon(Icons.add_circle_outline),
                          tooltip: '+15 دقيقة',
                        ),
                        if (_timeOffsetMinutes != 0)
                          TextButton(
                            onPressed: () =>
                                setState(() => _timeOffsetMinutes = 0),
                            child: const Text('صفر'),
                          ),
                      ],
                    ),
                  ] else ...[
                    _sectionLabel(Icons.calendar_today, 'تاريخ ووقت يدوي'),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.calendar_today, size: 18),
                          label: Text(
                            '${_manualDateTime.day.toString().padLeft(2, '0')}/'
                            '${_manualDateTime.month.toString().padLeft(2, '0')}/'
                            '${_manualDateTime.year}',
                          ),
                          onPressed: _pickManualDate,
                        ),
                        const SizedBox(width: 12),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.access_time, size: 18),
                          label: Text(
                            '${_manualDateTime.hour.toString().padLeft(2, '0')}:'
                            '${_manualDateTime.minute.toString().padLeft(2, '0')}',
                          ),
                          onPressed: _pickManualTime,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'عند الحفظ يبدأ العد من هذه اللحظة تراكمياً',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],

                  const Divider(height: 32),
                  _sectionLabel(Icons.public, 'المنطقة الزمنية'),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _kTimezones.contains(_timezone)
                        ? _timezone
                        : _kTimezones.first,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      prefixIcon: Icon(Icons.public),
                    ),
                    items: _kTimezones
                        .map(
                          (tz) => DropdownMenuItem(
                            value: tz,
                            child: Text(_kTimezoneLabels[tz] ?? tz),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _timezone = v);
                    },
                  ),

                  const Divider(height: 32),
                  _sectionLabel(Icons.schedule, 'تنسيق الوقت'),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: '24h',
                        label: Text('24 ساعة'),
                        icon: Icon(Icons.schedule),
                      ),
                      ButtonSegment(
                        value: '12h',
                        label: Text('12 ساعة (AM/PM)'),
                        icon: Icon(Icons.access_time),
                      ),
                    ],
                    selected: {_timeFormat},
                    onSelectionChanged: (s) =>
                        setState(() => _timeFormat = s.first),
                  ),

                  const Divider(height: 32),
                  _sectionLabel(Icons.date_range, 'تنسيق التاريخ'),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _kDateFormats.contains(_dateFormat)
                        ? _dateFormat
                        : _kDateFormats.first,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      prefixIcon: Icon(Icons.calendar_month),
                    ),
                    items: _kDateFormats.map((fmt) {
                      final now = DateTime.now();
                      final d = now.day.toString().padLeft(2, '0');
                      final mo = now.month.toString().padLeft(2, '0');
                      final y = now.year.toString();
                      final preview = fmt
                          .replaceAll('dd', d)
                          .replaceAll('MM', mo)
                          .replaceAll('yyyy', y);
                      return DropdownMenuItem(value: fmt, child: Text(preview));
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _dateFormat = v);
                    },
                  ),

                  const SizedBox(height: 32),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton.icon(
                      icon: _isSavingTime
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.save),
                      label: const Text(
                        'حفظ إعدادات الوقت',
                        style: TextStyle(fontSize: 16),
                      ),
                      onPressed: _isSavingTime ? null : _saveTimeSettings,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // ── Branch management card ────────────────────────────────────────────────

  Widget _buildBranchCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.store_outlined,
                  color: Theme.of(context).colorScheme.primary,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'إدارة الفروع',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('إضافة فرع'),
                  onPressed: () => _showBranchDialog(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'أضف فروع المطعم وأدِر بياناتها محلياً',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
            const Divider(height: 24),

            // ── Web Orders Toggle ────────────────────────────────────────────
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _webOrdersEnabled ? Colors.green.shade200 : Colors.orange.shade200,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _webOrdersEnabled
                        ? Icons.language_rounded
                        : Icons.language_rounded,
                    color: _webOrdersEnabled ? Colors.green : Colors.orange,
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'طلبات الموقع الإلكتروني',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          _webOrdersEnabled
                              ? 'الموقع يستقبل طلبات حالياً'
                              : 'الموقع لا يستقبل طلبات',
                          style: TextStyle(
                            color: _webOrdersEnabled ? Colors.green : Colors.orange,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_isTogglingWebOrders)
                    const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Switch(
                      value: _webOrdersEnabled,
                      onChanged: _isTogglingWebOrders ? null : _toggleWebOrders,
                      activeColor: Colors.green,
                    ),
                ],
              ),
            ),

            if (_isLoadingBranches)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_branches.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text('لا توجد فروع — أضف فرعاً أولاً')),
              )
            else
              Column(children: _branches.map(_buildBranchTile).toList()),
          ],
        ),
      ),
    );
  }

  Widget _buildBranchTile(Map<String, dynamic> branch) {
    final nameAr =
        branch['name_ar'] as String? ?? branch['name'] as String? ?? '';
    final address = branch['address'] as String?;
    final phone = branch['phone'] as String?;
    final isMain = (branch['is_main'] as int? ?? 0) == 1;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isMain ? Colors.blue.shade200 : Colors.grey.shade200,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      nameAr,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    if (isMain) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.blue,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Text(
                          'رئيسي',
                          style: TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ),
                    ],
                  ],
                ),
                if (address != null && address.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      address,
                      style: const TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ),
                if (phone != null && phone.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      phone,
                      style: const TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: Colors.blue),
            onPressed: () => _showBranchDialog(branch: branch),
            tooltip: 'تعديل',
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            onPressed: isMain ? null : () => _deleteBranch(branch),
            tooltip: isMain ? 'لا يمكن حذف الفرع الرئيسي' : 'حذف',
          ),
        ],
      ),
    );
  }

  // ── User management ───────────────────────────────────────────────────────

  Widget _buildUsersCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.people_outline,
                  color: Theme.of(context).colorScheme.primary,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'إدارة المستخدمين',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.person_add_outlined, size: 18),
                  label: const Text('إضافة مستخدم'),
                  onPressed: () => _showUserDialog(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'المستخدمون المحليون — لا يحتاجون اتصال بالإنترنت',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
            const Divider(height: 24),
            if (_isLoadingUsers)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_users.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text('لا يوجد مستخدمون')),
              )
            else
              Column(children: _users.map(_buildUserTile).toList()),
          ],
        ),
      ),
    );
  }

  Widget _buildUserTile(Map<String, dynamic> user) {
    final name = user['name'] as String? ?? '';
    final role = user['role'] as String? ?? '';
    final isAdmin =
        role.toUpperCase() == 'ADMIN' || role.toUpperCase() == 'MANAGER';

    // Check if this is the currently logged-in user
    final currentUserId = context.read<AuthProvider>().currentUser?.id ?? '';
    final isSelf = user['id'] == currentUserId;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isAdmin ? Colors.indigo.shade200 : Colors.green.shade200,
        ),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: isAdmin
                ? Colors.indigo.shade100
                : Colors.green.shade100,
            child: Text(
              name.isNotEmpty ? name[0] : '?',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: isAdmin ? Colors.indigo : Colors.green.shade700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    if (isSelf) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.blue,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'أنت',
                          style: TextStyle(color: Colors.white, fontSize: 10),
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  isAdmin ? 'مدير / أدمن' : 'كاشير',
                  style: TextStyle(
                    fontSize: 12,
                    color: isAdmin
                        ? Colors.indigo.shade700
                        : Colors.green.shade700,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 20),
            onPressed: () => _showUserDialog(user: user, isSelf: isSelf),
            tooltip: 'تعديل',
          ),
          if (!isSelf)
            IconButton(
              icon: const Icon(
                Icons.person_off_outlined,
                size: 20,
                color: Colors.red,
              ),
              onPressed: () => _deactivateUser(user),
              tooltip: 'تعطيل',
            ),
        ],
      ),
    );
  }

  Future<void> _showUserDialog({
    Map<String, dynamic>? user,
    bool isSelf = false,
  }) async {
    final isEdit = user != null;
    final nameCtrl = TextEditingController(
      text: isEdit ? user!['name'] as String? ?? '' : '',
    );
    final pinCtrl = TextEditingController();
    final pin2Ctrl = TextEditingController();
    String selectedRole = isEdit
        ? (user!['role'] as String? ?? 'CASHIER')
        : 'CASHIER';
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(isEdit ? 'تعديل مستخدم' : 'إضافة مستخدم جديد'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      error!,
                      style: const TextStyle(color: Colors.red, fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: nameCtrl,
                  textDirection: TextDirection.rtl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'الاسم *',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 12),

                // Role selector (admin cannot change own role)
                if (!isSelf)
                  DropdownButtonFormField<String>(
                    value: selectedRole,
                    decoration: const InputDecoration(
                      labelText: 'الدور',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'ADMIN',
                        child: Text('مدير / أدمن'),
                      ),
                      DropdownMenuItem(value: 'CASHIER', child: Text('كاشير')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlg(() => selectedRole = v);
                    },
                  ),
                const SizedBox(height: 12),

                TextField(
                  controller: pinCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: isEdit
                        ? 'PIN جديد (اتركه فارغاً لعدم التغيير)'
                        : 'PIN *',
                    hintText: '4-6 أرقام',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.lock_outline),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pin2Ctrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: isEdit ? 'تأكيد PIN الجديد' : 'تأكيد PIN *',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.lock_outline),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final pin = pinCtrl.text.trim();
                final pin2 = pin2Ctrl.text.trim();

                // Validate
                if (name.length < 2) {
                  setDlg(() => error = 'الاسم يجب أن يكون حرفين على الأقل');
                  return;
                }
                if (!isEdit && pin.isEmpty) {
                  setDlg(() => error = 'PIN مطلوب');
                  return;
                }
                if (pin.isNotEmpty) {
                  if (pin.length < 4 || pin.length > 6) {
                    setDlg(() => error = 'PIN يجب أن يكون 4-6 أرقام');
                    return;
                  }
                  if (pin != pin2) {
                    setDlg(() => error = 'الـ PIN وتأكيده غير متطابقين');
                    return;
                  }
                }

                Navigator.pop(ctx);

                if (isEdit) {
                  // ── Update locally ─────────────────────────────────────
                  final userId = user!['id'] as String;
                  final fields = <String, dynamic>{'name': name};
                  if (!isSelf) fields['role'] = selectedRole;
                  await LocalDatabase.updateLocalUserData(userId, fields);
                  if (pin.isNotEmpty) {
                    await LocalDatabase.updateLocalUserPin(userId, pin);
                  }
                } else {
                  // ── Create locally ─────────────────────────────────────
                  final restaurantId =
                      await LocalDatabase.resolveRestaurantId() ?? '';
                  final branches = await LocalDatabase.getLocalBranches();
                  final branchId = branches.isNotEmpty
                      ? branches.first['id'] as String?
                      : null;
                  await LocalDatabase.createLocalUser(
                    id: const Uuid().v4(),
                    name: name,
                    role: selectedRole,
                    pin: pin,
                    branchId: branchId,
                    restaurantId: restaurantId,
                  );
                }
                await _loadUsers();
              },
              child: Text(isEdit ? 'حفظ' : 'إضافة'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deactivateUser(Map<String, dynamic> user) async {
    // Ensure at least one admin remains
    final role = user['role'] as String? ?? '';
    final isAdmin =
        role.toUpperCase() == 'ADMIN' || role.toUpperCase() == 'MANAGER';

    if (isAdmin) {
      final adminCount = await LocalDatabase.countActiveAdmins();
      if (adminCount <= 1) {
        _snack('يجب أن يبقى مدير واحد على الأقل', error: true);
        return;
      }
    }

    final name = user['name'] as String? ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعطيل مستخدم'),
        content: Text('هل تريد تعطيل "$name"؟ سيتم منعه من تسجيل الدخول.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تعطيل', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true) {
      final userId = user['id'] as String;
      await LocalDatabase.deactivateLocalUser(userId);
      await LocalDatabase.deactivateCachedUser(userId);
      await _loadUsers();
    }
  }

  // ── Widget helpers ────────────────────────────────────────────────────────

  Widget _sectionLabel(IconData icon, String label) {
    return Row(
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary, size: 18),
        const SizedBox(width: 8),
        Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  Widget _infoTile(String label, String value) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: const TextStyle(color: AppTheme.textSecondary)),
      trailing: Text(
        value,
        style: const TextStyle(fontWeight: FontWeight.w500),
      ),
    );
  }
}
