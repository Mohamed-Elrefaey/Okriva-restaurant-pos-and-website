import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/utils/log_sink.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import '../../services/local_database.dart';
import '../../services/restaurant_api_service.dart';
import '../../services/server_upload_service.dart';
import '../../services/socket_service.dart';
import 'package:quickserve_shared/models/user_role.dart';
import 'package:quickserve_shared/utils/log.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isLoadingSettings = true;
  bool _isSaving = false;
  bool _isSavingDiscount = false;
  bool _isUploadingToServer = false;
  Function(Map<String, dynamic>)? _webOrdersCallback;

  // ── Restaurant profile ────────────────────────────────────────────────────
  String? _currentLogoBase64;
  bool _isUploadingLogo = false;
  final _nameArCtrl = TextEditingController();
  final _nameEnCtrl = TextEditingController();
  final _slugCtrl = TextEditingController();
  final _announcementCtrl = TextEditingController();
  final _discountPercentageCtrl = TextEditingController();
  bool _announcementEnabled = false;
  String _announcementDirection = 'rtl';
  final List<TextEditingController> _phoneCtrlList = [];
  static const int _maxPhones = 10;
  bool _isSlugManuallyEdited = false;
  String _previousNameAr = '';
  String _previousNameEn = '';

  // ── Time Settings ─────────────────────────────────────────────────────────
  bool _isLoadingTime = true;
  bool _isSavingTime = false;
  String _timeMode = 'auto';
  int _timeOffsetMinutes = 0;
  DateTime _manualDateTime = DateTime.now();
  String _timezone = 'Africa/Cairo';
  String _timeFormat = '24h';
  String _dateFormat = 'dd/MM/yyyy';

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
    _webOrdersCallback = (data) {
      final accepting = data['acceptingWebOrders'] == true;
      if (mounted) {
        setState(() => _webOrdersEnabled = accepting);
        context.read<SettingsProvider>().setWebOrdersEnabled(accepting);
        OfflineDatabaseService.getPreference('last_restaurant_slug').then((
          slug,
        ) {
          if (slug != null) {
            OfflineDatabaseService.updateWebOrdersStatus(slug, accepting);
          }
        });
      }
    };
    SocketService.onWebOrdersStatus(_webOrdersCallback!);
    _loadAll();
  }

  @override
  void dispose() {
    _nameArCtrl.dispose();
    _nameEnCtrl.dispose();
    _announcementCtrl.dispose();
    _discountPercentageCtrl.dispose();
    for (final c in _phoneCtrlList) {
      c.dispose();
    }
    if (_webOrdersCallback != null) {
      SocketService.removeCallback(_webOrdersCallback!);
    }
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadSettings(),
      _loadTimeSettings(),
      _loadUsers(),
      _loadWebOrdersStatus(),
    ]);
  }

  Future<void> _loadWebOrdersStatus() async {
    try {
      final api = context.read<RestaurantApiService>();
      final settingsProvider = context.read<SettingsProvider>();
      final slug = await OfflineDatabaseService.getPreference(
        'last_restaurant_slug',
      );
      if (slug != null) {
        final row = await OfflineDatabaseService.getRestaurant(slug);
        if (row != null) {
          _webOrdersEnabled = row['accepting_web_orders'] == 1;
        }
      }
      if (api.token != null) {
        final status = await api.getWebOrdersStatus();
        if (status != null) {
          _webOrdersEnabled = status.acceptingWebOrders;
          final lastSlug = await OfflineDatabaseService.getPreference(
            'last_restaurant_slug',
          );
          if (lastSlug != null) {
            await OfflineDatabaseService.updateWebOrdersStatus(
              lastSlug,
              _webOrdersEnabled,
            );
          }
        }
      }
      settingsProvider.setWebOrdersEnabled(_webOrdersEnabled);
    } catch (e) {
      Log.w('Settings', '_loadWebOrdersStatus failed', e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadUsers() async {
    setState(() => _isLoadingUsers = true);
    try {
      final api = context.read<RestaurantApiService>();
      final allUsers = await api.getUsers();
      if (mounted) {
        setState(() {
          _users = allUsers
              .where((u) => u.isActive)
              .map((u) => u.toJson())
              .toList();
          _isLoadingUsers = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingUsers = false);
    }
  }

  // ── Restaurant profile ────────────────────────────────────────────────────

  Future<void> _loadSettings() async {
    setState(() => _isLoadingSettings = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final discountPercentage = prefs.getDouble('discount_percentage') ?? 0;
      final profile = await LocalDatabase.getRestaurantProfile();
      if (!mounted) return;

      final phones = _decodePhonesJson(profile?['phone_numbers'] as String?);
      final controllers = phones
          .map((p) => TextEditingController(text: p))
          .toList();

      final slug = profile?['slug'] as String? ?? '';
      final slugFromServer = await _loadSlugFromServer();

      setState(() {
        _discountPercentageCtrl.text = discountPercentage
            .toStringAsFixed(2)
            .replaceAll(RegExp(r'\.00$'), '');
        _currentLogoBase64 = profile?['logo_base64'] as String?;
        _nameArCtrl.text = profile?['name_ar'] as String? ?? '';
        _nameEnCtrl.text = profile?['name_en'] as String? ?? '';
        _slugCtrl.text = slugFromServer.isNotEmpty ? slugFromServer : slug;
        _previousNameAr = _nameArCtrl.text;
        _previousNameEn = _nameEnCtrl.text;
        if (_slugCtrl.text.isEmpty) {
          _slugCtrl.text = generateSlug(_nameEnCtrl.text, _nameArCtrl.text);
        }
        for (final c in _phoneCtrlList) {
          c.dispose();
        }
        _phoneCtrlList
          ..clear()
          ..addAll(controllers);
        _isLoadingSettings = false;
      });

      // Seed SettingsProvider
      if (!mounted) return;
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

  // ── Announcement sentences ───────────────────────────────────────────────
  // Several sentences are stored in the single announcementText column, one per
  // line. That keeps the schema (and the website) unchanged: existing one-line
  // text simply reads back as a single sentence.

  List<String> get _announcementLines => _announcementCtrl.text
      .split('\n')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  void _setAnnouncementLines(List<String> lines) {
    setState(() => _announcementCtrl.text = lines.join('\n'));
  }

  Future<String?> _promptSentence({String initial = ''}) async {
    final ctrl = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(initial.isEmpty ? 'إضافة جملة' : 'تعديل الجملة'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 180,
            maxLines: 2,
            textDirection: TextDirection.rtl,
            decoration: const InputDecoration(
              hintText: 'مثال: عروضنا مستمرة اليوم…',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    return (result == null || result.isEmpty) ? null : result;
  }

  Widget _buildAnnouncementList() {
    final lines = _announcementLines;
    final enabled = _announcementEnabled;

    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: IgnorePointer(
        ignoring: !enabled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Text(
                  'جمل الشريط الإعلاني',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 8),
                Text(
                  '(${lines.length})',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () async {
                    final s = await _promptSentence();
                    if (s != null) _setAnnouncementLines([...lines, s]);
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('إضافة جملة'),
                ),
              ],
            ),
            if (lines.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: AppTheme.textSecondary.withAlpha(60),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'لا توجد جمل — اضغط «إضافة جملة» لكتابة أول إعلان',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              )
            else
              for (var i = 0; i < lines.length; i++)
                Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 13,
                      backgroundColor: AppTheme.primaryColor.withAlpha(30),
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryColor,
                        ),
                      ),
                    ),
                    title: Text(lines[i], style: const TextStyle(fontSize: 13)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'تعديل',
                          icon: const Icon(Icons.edit, size: 18),
                          onPressed: () async {
                            final s = await _promptSentence(initial: lines[i]);
                            if (s == null) return;
                            final next = [...lines]..[i] = s;
                            _setAnnouncementLines(next);
                          },
                        ),
                        IconButton(
                          tooltip: 'حذف',
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: AppTheme.errorColor,
                          ),
                          onPressed: () {
                            final next = [...lines]..removeAt(i);
                            _setAnnouncementLines(next);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 4),
            const Text(
              'تظهر الجمل متتابعة في الشريط، ولا تُحفظ إلا بالضغط على «حفظ الإعدادات».',
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  /// Shows where the diagnostic log lives and copies the path.
  ///
  /// Release builds log to a console no one standing at a till can see, so a
  /// fault in the field could only be described second-hand. The file makes it
  /// something that can be read and sent.
  Widget _buildLogSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.article_outlined, size: 18),
            SizedBox(width: 6),
            Text(
              'سجل التشخيص',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'ملف يسجّل الأخطاء والتحذيرات. أرسله عند الإبلاغ عن مشكلة.',
          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 8),
        FutureBuilder<String?>(
          future: LogSink.path(),
          builder: (context, snapshot) {
            final path = snapshot.data;
            if (path == null) {
              return const Text(
                '— لم يُنشأ الملف بعد',
                style: TextStyle(fontSize: 11),
              );
            }
            return Row(
              children: [
                Expanded(
                  child: SelectableText(
                    path,
                    style: const TextStyle(fontSize: 11),
                    maxLines: 2,
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('نسخ'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: path));
                    _snack('تم نسخ مسار الملف');
                  },
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<String> _loadSlugFromServer() async {
    try {
      final api = context.read<RestaurantApiService>();
      final settings = await api.getRestaurantSettings();
      // Assigned inside setState: the switch and the direction dropdown are
      // plain fields, so without a rebuild they kept showing their defaults
      // even after the real values arrived.
      if (mounted) {
        setState(() {
          _announcementEnabled = settings.announcementEnabled;
          _announcementCtrl.text = settings.announcementText ?? '';
          _announcementDirection = settings.announcementDirection;
        });
      }
      final slug = settings.slug;
      if (slug != null && slug.isNotEmpty) return slug;
    } catch (e) {
      Log.w('Settings', '_loadSlugFromServer failed', e);
    }
    return '';
  }

  Future<void> _saveSettings() async {
    final nameAr = _nameArCtrl.text.trim();
    if (nameAr.isEmpty) {
      _snack('الاسم بالعربية مطلوب', error: true);
      return;
    }
    final nameEn = _nameEnCtrl.text.trim();
    final slug = _slugCtrl.text.trim();
    if (slug.isEmpty) {
      _snack('الرابط المختصر مطلوب', error: true);
      return;
    }
    if (!RegExp(r'^[a-z0-9-]{1,30}$').hasMatch(slug)) {
      _snack(
        'الرابط المختصر: أحرف إنجليزية وأرقام وشرطات فقط (30 حرفاً)',
        error: true,
      );
      return;
    }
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
        slug: slug,
        phoneNumbers: phonesJson,
      );
      if (mounted) {
        context.read<SettingsProvider>().updateSettings(
          nameAr: nameAr,
          nameEn: nameEn.isNotEmpty ? nameEn : null,
          phoneNumbers: phonesJson,
        );
        // Sync name/phones/slug to server so Customer Web sees the change.
        final ok = await context
            .read<RestaurantApiService>()
            .updateRestaurantNameAndPhones(
              nameAr: nameAr,
              nameEn: nameEn.isNotEmpty ? nameEn : null,
              slug: slug,
              phoneNumbers: phonesJson,
              announcementEnabled: _announcementEnabled,
              announcementText: _announcementCtrl.text.trim(),
              announcementDirection: _announcementDirection,
            );
        if (ok) {
          _previousNameAr = nameAr;
          _previousNameEn = nameEn;
          _snack('تم حفظ الإعدادات');
        } else {
          Log.e(
            'Settings',
            '⚠️ _saveSettings: server update failed — saved locally only',
          );
          _snack('حُفظ محلياً — تعذر الوصول إلى الخادم');
        }
      }
    } catch (e) {
      if (mounted) _snack('خطأ: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _saveDiscountPercentage() async {
    final discountPercentage =
        double.tryParse(_discountPercentageCtrl.text.trim()) ?? -1;
    if (discountPercentage < 0 || discountPercentage > 100) {
      _snack('نسبة الخصم يجب أن تكون بين 0 و100', error: true);
      return;
    }

    setState(() => _isSavingDiscount = true);
    try {
      await context.read<SettingsProvider>().updateSettings(
        discountPercentage: discountPercentage,
      );
      if (mounted) _snack('تم حفظ نسبة الخصم محليًا على هذا الجهاز');
    } catch (e) {
      if (mounted) _snack('تعذر حفظ نسبة الخصم: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSavingDiscount = false);
    }
  }

  // ── Logo ──────────────────────────────────────────────────────────────────

  Future<void> _pickLogo() async {
    final settingsProvider = context.read<SettingsProvider>();
    final apiService = context.read<RestaurantApiService>();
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
        settingsProvider.updateSettings(logoUrl: dataUri);
        setState(() => _currentLogoBase64 = dataUri);
      }
      try {
        await apiService.uploadLogo(dataUri);
      } catch (e) {
        Log.w('Settings', '_pickLogo failed', e);
      }
    } catch (e) {
      if (mounted) _snack('خطأ: $e', error: true);
    } finally {
      if (mounted) setState(() => _isUploadingLogo = false);
    }
  }

  Future<void> _deleteLogo() async {
    final settingsProvider = context.read<SettingsProvider>();
    final apiService = context.read<RestaurantApiService>();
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
        settingsProvider.clearLogo();
        setState(() => _currentLogoBase64 = null);
      }
      try {
        await apiService.deleteLogo();
      } catch (e) {
        Log.w('Settings', '_deleteLogo failed', e);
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
        if (baseStr != null) {
          _manualDateTime = DateTime.tryParse(baseStr) ?? DateTime.now();
        }
        _isLoadingTime = false;
      });
      // Apply to provider
      await context.read<TimeSettingsProvider>().applyFromJson({
        'timeMode': _timeMode,
        'timeOffsetMinutes': _timeOffsetMinutes,
        'timezone': _timezone,
        'timeFormat': _timeFormat,
        'dateFormat': _dateFormat,
        'manualBaseTime': ?baseStr,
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

  Future<void> _toggleWebOrders(bool enabled) async {
    setState(() => _isTogglingWebOrders = true);
    try {
      final api = context.read<RestaurantApiService>();
      final settingsProvider = context.read<SettingsProvider>();
      final result = await api.updateWebOrdersStatus(enabled);
      if (result.success) {
        _webOrdersEnabled = result.acceptingWebOrders;
      } else {
        _webOrdersEnabled = enabled;
      }
      final slug = await OfflineDatabaseService.getPreference(
        'last_restaurant_slug',
      );
      if (slug != null) {
        await OfflineDatabaseService.updateWebOrdersStatus(
          slug,
          _webOrdersEnabled,
        );
      }
      settingsProvider.setWebOrdersEnabled(_webOrdersEnabled);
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
    } catch (e) {
      Log.w('Settings', '_decodePhonesJson failed', e);
    }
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

  // ── Slug / Short URL helpers ──────────────────────────────────────────────

  static String _transliterateArabic(String arabic) {
    const mapping = {
      'ا': 'a',
      'أ': 'a',
      'إ': 'a',
      'آ': 'a',
      'ب': 'b',
      'ت': 't',
      'ث': 'th',
      'ج': 'j',
      'ح': 'h',
      'خ': 'kh',
      'د': 'd',
      'ذ': 'th',
      'ر': 'r',
      'ز': 'z',
      'س': 's',
      'ش': 'sh',
      'ص': 's',
      'ض': 'd',
      'ط': 't',
      'ظ': 'z',
      'ع': 'a',
      'غ': 'gh',
      'ف': 'f',
      'ق': 'q',
      'ك': 'k',
      'ل': 'l',
      'م': 'm',
      'ن': 'n',
      'ه': 'h',
      'و': 'w',
      'ي': 'y',
      'ة': 'h',
      'ى': 'a',
      'ئ': 'a',
      'ؤ': 'w',
      ' ': '-',
    };
    final buf = StringBuffer();
    for (var i = 0; i < arabic.length; i++) {
      buf.write(mapping[arabic[i]] ?? '');
    }
    return buf.toString();
  }

  static String generateSlug(String nameEn, String nameAr) {
    final base = nameEn.trim().isNotEmpty
        ? nameEn
        : _transliterateArabic(nameAr);
    String slug = base
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'\s+'), '-')
        .replaceAll(RegExp(r'[^a-z0-9\-]'), '')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    if (slug.length > 30) {
      slug = slug.substring(0, 30);
      slug = slug.replaceAll(RegExp(r'-+$'), '');
    }
    return slug.isNotEmpty ? slug : 'restaurant';
  }

  void _autoGenerateSlug() {
    if (!_isSlugManuallyEdited) {
      _slugCtrl.text = generateSlug(_nameEnCtrl.text, _nameArCtrl.text);
    }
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
                      _buildSlugSection(),
                      const Divider(height: 40),
                      _buildLogSection(),
                      const Divider(height: 40),
                      _buildPhonesSection(),
                      const Divider(height: 40),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('إظهار الشريط الإعلاني في الموقع'),
                        subtitle: const Text('يظهر أعلى صفحة طلبات العملاء'),
                        value: _announcementEnabled,
                        onChanged: (value) =>
                            setState(() => _announcementEnabled = value),
                      ),
                      const SizedBox(height: 8),
                      _buildAnnouncementList(),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _announcementDirection,
                        decoration: const InputDecoration(
                          labelText: 'اتجاه حركة الشريط الإعلاني',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'rtl',
                            child: Text('من اليمين إلى اليسار'),
                          ),
                          DropdownMenuItem(
                            value: 'ltr',
                            child: Text('من اليسار إلى اليمين'),
                          ),
                        ],
                        onChanged: !_announcementEnabled
                            ? null
                            : (value) => setState(
                                () => _announcementDirection = value ?? 'rtl',
                              ),
                      ),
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

        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'خصم المنتجات',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text('تُحفظ النسبة على هذا الجهاز وتُطبق على طلبات الكاشير.'),
                const SizedBox(height: 16),
                TextField(
                  controller: _discountPercentageCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'نسبة الخصم (%)',
                    helperText: 'اكتب 0 لإلغاء الخصم، أو نسبة من 0 إلى 100',
                    suffixText: '%',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: _isSavingDiscount
                        ? null
                        : _saveDiscountPercentage,
                    icon: _isSavingDiscount
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save_outlined),
                    label: const Text('حفظ الخصم محليًا'),
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 24),

        // ── Upload everything to the server ───────────────────────────────
        _buildServerUploadCard(),

        const SizedBox(height: 24),

        // ── Time/Date settings ────────────────────────────────────────────
        _buildTimeSettingsCard(),

        const SizedBox(height: 24),

        // ── Web Orders Toggle ────────────────────────────────────────────
        _buildWebOrdersCard(),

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
                const Divider(),
                _infoTile('المطور', 'mohamed elrefaey'),
                const Divider(),
                _infoTile('رقم الهاتف', '01100508108'),
                const Divider(),
                _infoTile('البريد الإلكتروني', 'mohamedahmed1422001@gmail.com'),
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
        errorBuilder: (_, _, _) => const Icon(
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
          onChanged: (_) => _autoGenerateSlug(),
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
          onChanged: (_) => _autoGenerateSlug(),
        ),
      ],
    );
  }

  Widget _buildSlugSection() {
    final nameChanged =
        _nameArCtrl.text != _previousNameAr ||
        _nameEnCtrl.text != _previousNameEn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(Icons.link, 'الرابط المختصر'),
        const SizedBox(height: 14),
        TextField(
          controller: _slugCtrl,
          decoration: InputDecoration(
            labelText: 'الرابط المختصر (Short URL)',
            hintText: 'restaurant-name',
            prefixIcon: const Icon(Icons.link),
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: const Icon(Icons.refresh, size: 20),
              onPressed: () {
                setState(() {
                  _isSlugManuallyEdited = false;
                  _slugCtrl.text = generateSlug(
                    _nameEnCtrl.text,
                    _nameArCtrl.text,
                  );
                });
              },
              tooltip: 'إعادة تعيين إلى الاسم التلقائي',
            ),
          ),
          onChanged: (value) {
            setState(() {
              if (!_isSlugManuallyEdited) {
                _isSlugManuallyEdited = true;
              }
            });
          },
        ),
        const SizedBox(height: 4),
        Text(
          'أحرف إنجليزية وأرقام وشرطات فقط — 30 حرفاً كحد أقصى',
          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
        ),
        if (_isSlugManuallyEdited && nameChanged)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.amber.shade200),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 16,
                    color: Colors.amber.shade800,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'اسم المطعم تغير ولكن الرابط لم يتغير — اضغط زر التحديث لإعادة التعيين',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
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

  // ── Upload all local data to the server ─────────────────────────────────

  /// Pushes the full local menu (categories, products, extras, delivery areas,
  /// restaurant name/logo) up to the currently configured server.
  ///
  /// Exists for the "switched to a new/empty server" case: the desktop app
  /// still holds everything in its offline cache, but the new server's
  /// database starts empty so the customer website shows nothing. Nothing is
  /// ever deleted server-side, and anything already there is skipped.
  Widget _buildServerUploadCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.cloud_upload_outlined,
                  color: AppTheme.primaryColor,
                ),
                const SizedBox(width: 10),
                Text(
                  'رفع البيانات إلى السيرفر',
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'يرفع كل البيانات المحفوظة على هذا الجهاز إلى السيرفر الحالي:\n'
              'اسم المطعم وأرقامه وشعاره، التصنيفات، الإضافات، المنتجات '
              '(بمقاساتها وصورها)، ومناطق التوصيل.\n\n'
              'البيانات المحلية هي المرجع: العنصر الموجود على السيرفر '
              'يتم تحديثه من هذا الجهاز، والعنصر الناقص يتم إنشاؤه. '
              'لا يتم حذف أي سجلات موجودة على السيرفر فقط.',
              style: TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                icon: _isUploadingToServer
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.cloud_upload),
                label: const Text(
                  'رفع كل البيانات إلى السيرفر',
                  style: TextStyle(fontSize: 16),
                ),
                onPressed: _isUploadingToServer
                    ? null
                    : _uploadEverythingToServer,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _uploadEverythingToServer() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('رفع البيانات إلى السيرفر'),
          content: const Text(
            'سيتم رفع كل التصنيفات والمنتجات والإضافات ومناطق التوصيل '
            'وبيانات المطعم من هذا الجهاز إلى السيرفر الحالي.\n\n'
            'تأكد أن الإنترنت متصل وأنك مسجّل دخول كأدمن.\n'
            'قد تستغرق العملية عدة دقائق حسب عدد المنتجات والصور.',
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton.icon(
              icon: const Icon(Icons.cloud_upload),
              label: const Text('رفع'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final api = context.read<RestaurantApiService>();
    setState(() => _isUploadingToServer = true);

    // Live progress dialog — the upload can take minutes on a large menu.
    final progress = ValueNotifier<String>('جارٍ التحضير...');
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: progress,
                  builder: (_, msg, _) => Text(msg),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    ServerUploadResult? result;
    Object? failure;
    try {
      result = await ServerUploadService.uploadAll(
        api: api,
        onProgress: (msg) => progress.value = msg,
      );
    } catch (e) {
      failure = e;
    }

    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // close progress dialog
    setState(() => _isUploadingToServer = false);
    progress.dispose();

    if (failure != null) {
      _snack('فشل الرفع: $failure', error: true);
      return;
    }

    final r = result!;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Row(
            children: [
              Icon(
                r.hasErrors ? Icons.warning_amber_rounded : Icons.check_circle,
                color: r.hasErrors ? Colors.orange : Colors.green,
              ),
              const SizedBox(width: 8),
              Text(r.hasErrors ? 'تم الرفع مع بعض الأخطاء' : 'تم الرفع بنجاح'),
            ],
          ),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(r.summaryAr, style: const TextStyle(height: 1.8)),
                  if (r.hasErrors) ...[
                    const Divider(height: 28),
                    Text(
                      'الأخطاء (${r.errors.length}):',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    ...r.errors
                        .take(15)
                        .map(
                          (e) => Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              '• $e',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                    if (r.errors.length > 15)
                      Text(
                        '... و${r.errors.length - 15} أخطاء أخرى',
                        style: const TextStyle(fontSize: 12),
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('حسناً'),
            ),
          ],
        ),
      ),
    );
  }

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
                              if (n != null) {
                                setState(() => _timeOffsetMinutes = n);
                              }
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

  // ── Web Orders card ──────────────────────────────────────────────────────

  Widget _buildWebOrdersCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.language_rounded,
                  color: _webOrdersEnabled ? Colors.green : Colors.orange,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'طلبات الموقع الإلكتروني',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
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
                    activeThumbColor: Colors.green,
                  ),
              ],
            ),
            const SizedBox(height: 6),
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
              'المستخدمون على الخادم — متزامن مع جميع الأجهزة',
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
    final isAdmin = UserRole.isAdmin(role);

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
      text: isEdit ? user['name'] as String? ?? '' : '',
    );
    final pinCtrl = TextEditingController();
    final pin2Ctrl = TextEditingController();
    String selectedRole = isEdit
        ? (user['role'] as String? ?? 'CASHIER')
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
                    initialValue: selectedRole,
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

                final api = context.read<RestaurantApiService>();
                if (isEdit) {
                  // ── Update on server ───────────────────────────────────
                  final userId = user['id'] as String;
                  final fields = <String, dynamic>{'name': name};
                  if (!isSelf) fields['role'] = selectedRole;
                  if (pin.isNotEmpty) fields['pin'] = pin;
                  final updated = await api.updateUser(userId, fields);
                  if (updated != null) {
                    final idx = _users.indexWhere((u) => u['id'] == userId);
                    if (idx != -1) {
                      _users[idx] = updated.toJson();
                    }
                  }
                } else {
                  // ── Create on server ───────────────────────────────────
                  final created = await api.createUser({
                    'name': name,
                    'username': name,
                    'pin': pin,
                    'role': selectedRole,
                    'isActive': true,
                  });
                  if (created != null) {
                    _users.add(created.toJson());
                  }
                }
                // Sync local cache from server so offline login works
                await LocalDatabase.syncUsersFromServer(api);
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
    final isAdmin = UserRole.isAdmin(role);

    if (isAdmin) {
      final adminCount = _users.where((u) {
        return UserRole.isAdmin(u['role'] as String?);
      }).length;
      if (adminCount <= 1) {
        if (!mounted) return;
        _snack('يجب أن يبقى مدير واحد على الأقل', error: true);
        return;
      }
    }

    if (!mounted) return;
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
      if (!mounted) return;
      final userId = user['id'] as String;
      final api = context.read<RestaurantApiService>();
      await api.updateUser(userId, {'isActive': false});
      // Sync local cache so deactivated user can't login offline
      await LocalDatabase.syncUsersFromServer(api);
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
