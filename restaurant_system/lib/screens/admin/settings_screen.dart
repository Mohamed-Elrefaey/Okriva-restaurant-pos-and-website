import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import '../../services/restaurant_api_service.dart';
import '../../services/socket_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isLoadingSettings = true;
  bool _isLoadingBranches = true;
  bool _isSaving = false;
  List<Map<String, dynamic>> _branches = [];
  final Map<String, bool> _togglingStatus = {};

  // ── Logo ─────────────────────────────────────────────────────────────────────
  String? _currentLogoUrl;
  bool _isUploadingLogo = false;

  // ── Name ─────────────────────────────────────────────────────────────────────
  final _nameArController = TextEditingController();
  final _nameEnController = TextEditingController();

  // ── Phone Numbers ─────────────────────────────────────────────────────────────
  final List<TextEditingController> _phoneControllers = [];
  static const int _maxPhones = 10;

  // ── Time Settings ─────────────────────────────────────────────────────────────
  bool _isLoadingTime = true;
  bool _isSavingTime = false;
  String _timeMode = 'auto';
  int _timeOffsetMinutes = 0;
  DateTime _manualDateTime = DateTime.now();
  String _timezone = 'Africa/Cairo';
  String _timeFormat = '24h';
  String _dateFormat = 'dd/MM/yyyy';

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
    _loadSettings();
    _loadBranches();
    _loadTimeSettings();
    SocketService.on('branch_updated', _handleBranchUpdated);
  }

  @override
  void dispose() {
    _nameArController.dispose();
    _nameEnController.dispose();
    for (final c in _phoneControllers) {
      c.dispose();
    }
    SocketService.off('branch_updated');
    super.dispose();
  }

  void _handleBranchUpdated(dynamic data) {
    if (data is! Map) return;
    final map = Map<String, dynamic>.from(data);
    final branchId = map['branchId'] as String?;
    final acceptingWebOrders = map['acceptingWebOrders'] as bool?;
    if (branchId != null && acceptingWebOrders != null) {
      setState(() {
        final index = _branches.indexWhere((b) => b['id'] == branchId);
        if (index != -1)
          _branches[index]['acceptingWebOrders'] = acceptingWebOrders;
      });
      context.read<BranchProvider>().updateBranchWebOrders(
        branchId,
        acceptingWebOrders,
      );
    }
  }

  Future<void> _loadSettings() async {
    setState(() => _isLoadingSettings = true);
    try {
      final api = context.read<RestaurantApiService>();
      final settings = await api.getRestaurantSettings();

      final phones = _decodePhonesJson(settings.phoneNumbers);
      final newControllers = phones
          .map((p) => TextEditingController(text: p))
          .toList();

      if (!mounted) return;

      setState(() {
        _currentLogoUrl = settings.logoUrl;
        _nameArController.text = settings.nameAr ?? '';
        _nameEnController.text = settings.nameEn ?? '';

        for (final c in _phoneControllers) c.dispose();
        _phoneControllers
          ..clear()
          ..addAll(newControllers);

        _isLoadingSettings = false;
      });

      context.read<SettingsProvider>().updateSettings(
        logoUrl: settings.logoUrl,
        nameAr: settings.nameAr,
        nameEn: settings.nameEn,
        phoneNumbers: settings.phoneNumbers,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل تحميل الإعدادات'),
            backgroundColor: Colors.red,
          ),
        );
        setState(() => _isLoadingSettings = false);
      }
    }
  }

  Future<void> _loadBranches() async {
    setState(() => _isLoadingBranches = true);
    try {
      final api = context.read<RestaurantApiService>();
      final branches = await api.getBranches();
      if (mounted) {
        setState(() {
          _branches = branches;
          _isLoadingBranches = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingBranches = false);
    }
  }

  // ── Time Settings ─────────────────────────────────────────────────────────────

  Future<void> _loadTimeSettings() async {
    setState(() => _isLoadingTime = true);
    try {
      final api = context.read<RestaurantApiService>();
      final data = await api.getTimeSettings();
      if (!mounted) return;
      if (data != null) {
        final baseStr = data['manualBaseTime'] as String?;
        setState(() {
          _timeMode = data['timeMode'] as String? ?? 'auto';
          _timeOffsetMinutes =
              (data['timeOffsetMinutes'] as num?)?.toInt() ?? 0;
          _timezone = data['timezone'] as String? ?? 'Africa/Cairo';
          _timeFormat = data['timeFormat'] as String? ?? '24h';
          _dateFormat = data['dateFormat'] as String? ?? 'dd/MM/yyyy';
          if (baseStr != null) {
            _manualDateTime = DateTime.tryParse(baseStr) ?? DateTime.now();
          }
          _isLoadingTime = false;
        });
        // Also update the provider so display is consistent
        await context.read<TimeSettingsProvider>().applyFromJson(data);
        await TimeHelper.reload();
      } else {
        setState(() => _isLoadingTime = false);
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingTime = false);
    }
  }

  Future<void> _saveTimeSettings() async {
    setState(() => _isSavingTime = true);
    try {
      final api = context.read<RestaurantApiService>();
      final payload = <String, dynamic>{
        'timeMode': _timeMode,
        'timeOffsetMinutes': _timeOffsetMinutes,
        'timezone': _timezone,
        'timeFormat': _timeFormat,
        'dateFormat': _dateFormat,
        if (_timeMode == 'manual') ...{
          'manualBaseTime': _manualDateTime.toIso8601String(),
          'manualBaseSetAt': DateTime.now().toIso8601String(),
        } else ...{
          'manualBaseTime': null,
          'manualBaseSetAt': null,
        },
      };
      final ok = await api.updateTimeSettings(payload);
      if (!mounted) return;
      if (ok) {
        final tsp = context.read<TimeSettingsProvider>();
        await tsp.applyFromJson(payload);
        await TimeHelper.reload();
        // Notify any connected POS sessions on other machines.
        SocketService.emit('settings:time_updated', {'type': 'time'});
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل حفظ إعدادات الوقت'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingTime = false);
    }
  }

  // ── Pick manual date/time ──────────────────────────────────────────────────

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

  // ── Logo ──────────────────────────────────────────────────────────────────────

  Future<void> _pickLogo() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null) return;

    if (bytes.lengthInBytes > 2 * 1024 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('حجم الصورة يتجاوز 2 ميغابايت'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }

    final ext = (file.extension ?? 'png').toLowerCase();
    final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
    final dataUri = 'data:$mime;base64,${base64Encode(bytes)}';

    setState(() => _isUploadingLogo = true);
    try {
      final api = context.read<RestaurantApiService>();
      final ok = await api.uploadLogo(dataUri);
      if (ok && mounted) {
        context.read<SettingsProvider>().updateSettings(logoUrl: dataUri);
        setState(() => _currentLogoUrl = dataUri);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل رفع الشعار'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingLogo = false);
    }
  }

  Future<void> _deleteLogo() async {
    final confirmed = await showDialog<bool>(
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
    if (confirmed != true) return;
    setState(() => _isUploadingLogo = true);
    try {
      final api = context.read<RestaurantApiService>();
      final ok = await api.deleteLogo();
      if (ok && mounted) {
        context.read<SettingsProvider>().clearLogo();
        setState(() => _currentLogoUrl = null);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingLogo = false);
    }
  }

  // ── Phone helpers ─────────────────────────────────────────────────────────────

  List<String> _decodePhonesJson(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) return decoded.cast<String>();
    } catch (_) {}
    return [];
  }

  void _addPhone() {
    if (_phoneControllers.length >= _maxPhones) return;
    setState(() => _phoneControllers.add(TextEditingController()));
  }

  void _removePhone(int index) {
    setState(() {
      _phoneControllers[index].dispose();
      _phoneControllers.removeAt(index);
    });
  }

  // ── Save all ──────────────────────────────────────────────────────────────────

  Future<void> _saveSettings() async {
    final nameAr = _nameArController.text.trim();
    if (nameAr.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('الاسم بالعربية مطلوب'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final nameEn = _nameEnController.text.trim();
    final phones = _phoneControllers
        .map((c) => c.text.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    final phonesJson = jsonEncode(phones);

    setState(() => _isSaving = true);
    try {
      final api = context.read<RestaurantApiService>();
      final ok = await api.updateRestaurantNameAndPhones(
        nameAr: nameAr,
        nameEn: nameEn.isEmpty ? null : nameEn,
        phoneNumbers: phonesJson,
      );
      if (ok && mounted) {
        context.read<SettingsProvider>().updateSettings(
          nameAr: nameAr,
          nameEn: nameEn.isEmpty ? null : nameEn,
          phoneNumbers: phonesJson,
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل حفظ الإعدادات'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // ── Web orders ────────────────────────────────────────────────────────────────

  Future<void> _toggleWebOrders(String branchId, bool newValue) async {
    setState(() => _togglingStatus[branchId] = true);
    try {
      final api = context.read<RestaurantApiService>();
      final result = await api.toggleBranchWebOrders(branchId, newValue);

      if (result.success && mounted) {
        setState(() {
          final index = _branches.indexWhere((b) => b['id'] == branchId);
          if (index != -1)
            _branches[index]['acceptingWebOrders'] = result.acceptingWebOrders;
        });
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل تحديث الحالة'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _togglingStatus[branchId] = false);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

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

        // ── Main settings card ────────────────────────────────────────────────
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

                      // ── Logo ─────────────────────────────────────────────
                      _buildLogoSubsection(),

                      const Divider(height: 40),

                      // ── Name ─────────────────────────────────────────────
                      _buildNameSubsection(),

                      const Divider(height: 40),

                      // ── Phone Numbers ─────────────────────────────────────
                      _buildPhonesSubsection(),

                      const SizedBox(height: 32),

                      // ── Save button ───────────────────────────────────────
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

        // ── Time / Date Settings card ─────────────────────────────────────────
        _buildTimeSettingsCard(),

        const SizedBox(height: 24),

        // ── Web Orders card ───────────────────────────────────────────────────
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.language_outlined,
                      color: Theme.of(context).colorScheme.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'الطلبات الإلكترونية',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const Text(
                            'التحكم في استقبال الطلبات من الموقع الإلكتروني لكل فرع',
                            style: TextStyle(color: Colors.grey, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(height: 24),
                if (_isLoadingBranches)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_branches.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: Text('لا توجد فروع متاحة')),
                  )
                else
                  Column(children: _branches.map(_buildBranchTile).toList()),
              ],
            ),
          ),
        ),

        const SizedBox(height: 24),

        // ── System info ───────────────────────────────────────────────────────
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
                _buildInfoTile('الإصدار', '1.0.0'),
                const Divider(),
                _buildInfoTile('نوع التطبيق', 'نظام المطاعم المتكامل'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ── Time Settings Card ────────────────────────────────────────────────────────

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
                  // Header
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
                    'تحكم في كيفية عرض الوقت والتاريخ على الفواتير وشاشة الكاشير',
                    style: TextStyle(color: Colors.grey, fontSize: 13),
                  ),
                  const Divider(height: 32),

                  // ── Time Mode ──────────────────────────────────────────────
                  _buildSectionLabel(Icons.radio_button_checked, 'وضع الوقت'),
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
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.comfortable,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _timeMode == 'auto'
                        ? 'يستخدم توقيت الجهاز تلقائياً — يمكن ضبط فرق في الدقائق إذا لزم'
                        : 'حدد تاريخاً ووقتاً يدوياً — يُحسب الوقت من لحظة الحفظ بشكل تراكمي',
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),

                  const Divider(height: 32),

                  // ── Auto: offset OR Manual: date+time picker ───────────────
                  if (_timeMode == 'auto') ...[
                    _buildSectionLabel(Icons.tune, 'فرق التوقيت (دقائق)'),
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
                              decimal: false,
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
                        const SizedBox(width: 12),
                        if (_timeOffsetMinutes != 0)
                          TextButton(
                            onPressed: () =>
                                setState(() => _timeOffsetMinutes = 0),
                            child: const Text('صفر'),
                          ),
                      ],
                    ),
                    if (_timeOffsetMinutes != 0) ...[
                      const SizedBox(height: 6),
                      Builder(
                        builder: (ctx) {
                          final adjusted = DateTime.now().add(
                            Duration(minutes: _timeOffsetMinutes),
                          );
                          final h = adjusted.hour.toString().padLeft(2, '0');
                          final m = adjusted.minute.toString().padLeft(2, '0');
                          return Text(
                            'الوقت الحالي بعد الضبط: $h:$m',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          );
                        },
                      ),
                    ],
                  ] else ...[
                    // Manual mode
                    _buildSectionLabel(Icons.calendar_today, 'تاريخ ووقت يدوي'),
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

                  // ── Timezone ───────────────────────────────────────────────
                  _buildSectionLabel(Icons.public, 'المنطقة الزمنية'),
                  const SizedBox(height: 4),
                  const Text(
                    'للعلم فقط — Windows يستخدم توقيت الجهاز تلقائياً',
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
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
                    items: _kTimezones.map((tz) {
                      return DropdownMenuItem(
                        value: tz,
                        child: Text(_kTimezoneLabels[tz] ?? tz),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _timezone = v);
                    },
                  ),

                  const Divider(height: 32),

                  // ── Time Format ────────────────────────────────────────────
                  _buildSectionLabel(Icons.schedule, 'تنسيق الوقت'),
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

                  // ── Date Format ────────────────────────────────────────────
                  _buildSectionLabel(Icons.date_range, 'تنسيق التاريخ'),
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
                      String preview;
                      try {
                        // Simple preview without intl to avoid import issues
                        final d = now.day.toString().padLeft(2, '0');
                        final mo = now.month.toString().padLeft(2, '0');
                        final y = now.year.toString();
                        preview = fmt
                            .replaceAll('dd', d)
                            .replaceAll('MM', mo)
                            .replaceAll('yyyy', y)
                            .replaceAll('MMM', _monthAbbr(now.month));
                      } catch (_) {
                        preview = fmt;
                      }
                      return DropdownMenuItem(value: fmt, child: Text(preview));
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _dateFormat = v);
                    },
                  ),

                  const SizedBox(height: 32),

                  // ── Save button ────────────────────────────────────────────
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

  Widget _buildSectionLabel(IconData icon, String label) {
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

  static String _monthAbbr(int month) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return months[month - 1];
  }

  // ── Logo subsection ───────────────────────────────────────────────────────────

  Widget _buildLogoSubsection() {
    final hasLogo = _currentLogoUrl != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.image_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 18,
            ),
            const SizedBox(width: 8),
            Text(
              'شعار المطعم',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Logo preview box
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
                ? _buildLogoImage(_currentLogoUrl!)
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
            'PNG أو JPG — الحجم الأقصى 2 ميغابايت — 300×150 بكسل (موصى به)',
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
          label: const Text('حذف اللوجو ', style: TextStyle(color: Colors.red)),
          onPressed: _isUploadingLogo ? null : _deleteLogo,
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: Colors.red),
          ),
        ),
      ],
    );
  }

  Widget _buildLogoImage(String logoUrl) {
    if (logoUrl.startsWith('http://') || logoUrl.startsWith('https://')) {
      return Image.network(
        logoUrl,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.broken_image_outlined,
              size: 40,
              color: Colors.red.shade300,
            ),
            const SizedBox(height: 6),
            Text(
              'تعذّر تحميل الصورة',
              style: TextStyle(color: Colors.red.shade400, fontSize: 12),
            ),
          ],
        ),
        loadingBuilder: (_, child, progress) => progress == null
            ? child
            : const Center(child: CircularProgressIndicator()),
      );
    }
    try {
      final bytes = base64Decode(logoUrl.split(',').last);
      return Image.memory(bytes, fit: BoxFit.contain);
    } catch (_) {
      return Icon(
        Icons.broken_image_outlined,
        size: 40,
        color: Colors.grey.shade400,
      );
    }
  }

  // ── Name subsection ───────────────────────────────────────────────────────────

  Widget _buildNameSubsection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.restaurant_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 18,
            ),
            const SizedBox(width: 8),
            Text(
              'اسم المطعم',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _nameArController,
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
          controller: _nameEnController,
          decoration: const InputDecoration(
            labelText: 'الاسم بالإنجليزية (اختياري)',
            hintText: 'Qasr Al Sham Restaurant',
            prefixIcon: Icon(Icons.translate),
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  // ── Phone subsection ──────────────────────────────────────────────────────────

  Widget _buildPhonesSubsection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.phone_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 18,
            ),
            const SizedBox(width: 8),
            Text(
              'أرقام الهاتف',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'يمكن إدخال أي صيغة: جوال، أرضي، رقم دولي — الحد الأقصى 10 أرقام',
          style: TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 14),

        if (_phoneControllers.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'لا توجد أرقام — اضغط "إضافة رقم" لإضافة أول رقم',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          ),

        ...List.generate(_phoneControllers.length, (i) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _phoneControllers[i],
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: 'رقم ${i + 1}',
                      hintText: '0133366300',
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
                  tooltip: 'حذف',
                  onPressed: () => _removePhone(i),
                ),
              ],
            ),
          );
        }),

        if (_phoneControllers.length < _maxPhones)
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

  // ── Branch tile ───────────────────────────────────────────────────────────────

  Widget _buildBranchTile(Map<String, dynamic> branch) {
    final branchId = branch['id'] as String;
    final nameAr = branch['nameAr'] as String? ?? branch['name'] as String;
    final address = branch['address'] as String?;
    final phone = branch['phone'] as String?;
    final isEnabled = branch['acceptingWebOrders'] as bool? ?? true;
    final isToggling = _togglingStatus[branchId] == true;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nameAr,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    if (address != null && address.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          address,
                          style: const TextStyle(
                            color: Colors.grey,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (phone != null && phone.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          phone,
                          style: const TextStyle(
                            color: Colors.grey,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (isToggling)
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Switch(
                  value: isEnabled,
                  onChanged: (value) => _toggleWebOrders(branchId, value),
                  activeColor: Colors.green,
                ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isEnabled ? Colors.green.shade50 : Colors.red.shade50,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  isEnabled ? Icons.language : Icons.block,
                  color: isEnabled ? Colors.green : Colors.red,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isEnabled
                        ? 'الطلبات مفعلة - يمكن للعملاء تقديم طلبات لهذا الفرع'
                        : 'الطلبات متوقفة - العملاء لن يتمكنوا من الطلب من هذا الفرع',
                    style: TextStyle(
                      color: isEnabled
                          ? Colors.green.shade800
                          : Colors.red.shade800,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
        ],
      ),
    );
  }

  Widget _buildInfoTile(String label, String value) {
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
