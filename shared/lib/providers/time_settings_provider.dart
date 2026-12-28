import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Manages time/date display settings for the POS system.
///
/// Modes:
///   - "auto"   → uses [DateTime.now()] + [timeOffsetMinutes] offset
///   - "manual" → frozen clock: [manualBaseTime] + elapsed since [manualBaseSetAt]
class TimeSettingsProvider extends ChangeNotifier {
  // ── Persisted fields ─────────────────────────────────────────────────────────
  String _timeMode = 'auto'; // 'auto' | 'manual'
  int _timeOffsetMinutes = 0;
  DateTime? _manualBaseTime;
  DateTime? _manualBaseSetAt;
  String _timezone = 'Africa/Cairo'; // informational only on Windows
  String _timeFormat = '24h'; // '12h' | '24h'
  String _dateFormat = 'dd/MM/yyyy'; // see [_kDateFormats]

  // ── SharedPreferences keys ───────────────────────────────────────────────────
  static const _kTimeMode = 'time_settings_mode';
  static const _kOffset = 'time_settings_offset';
  static const _kManualBase = 'time_settings_manual_base';
  static const _kManualSetAt = 'time_settings_manual_set_at';
  static const _kTimezone = 'time_settings_timezone';
  static const _kTimeFormat = 'time_settings_time_format';
  static const _kDateFormat = 'time_settings_date_format';

  // ── Public getters ───────────────────────────────────────────────────────────
  String get timeMode => _timeMode;
  int get timeOffsetMinutes => _timeOffsetMinutes;
  DateTime? get manualBaseTime => _manualBaseTime;
  String get timezone => _timezone;
  String get timeFormat => _timeFormat;
  String get dateFormat => _dateFormat;

  TimeSettingsProvider() {
    _loadFromPrefs();
  }

  // ── Time resolution ──────────────────────────────────────────────────────────

  /// Returns the "current" time according to the active settings.
  DateTime now() {
    if (_timeMode == 'manual' &&
        _manualBaseTime != null &&
        _manualBaseSetAt != null) {
      // Manual mode: frozen base + elapsed real time
      final elapsed = DateTime.now().difference(_manualBaseSetAt!);
      return _manualBaseTime!.add(elapsed);
    }
    // Auto mode: real time + offset
    return DateTime.now().add(Duration(minutes: _timeOffsetMinutes));
  }

  // ── Formatting ───────────────────────────────────────────────────────────────

  /// Formats a [DateTime] as time only (respects 12h/24h setting).
  String formatTime(DateTime dt) {
    if (_timeFormat == '12h') {
      return DateFormat('hh:mm a').format(dt);
    }
    return DateFormat('HH:mm').format(dt);
  }

  /// Formats a [DateTime] as date only (respects dateFormat setting).
  String formatDate(DateTime dt) {
    try {
      return DateFormat(_dateFormat).format(dt);
    } catch (_) {
      return DateFormat('dd/MM/yyyy').format(dt);
    }
  }

  /// Formats a [DateTime] as date + time.
  String formatDateTime(DateTime dt) => '${formatDate(dt)}  ${formatTime(dt)}';

  // ── Update from API / UI ─────────────────────────────────────────────────────

  /// Applies settings received from backend and persists them.
  Future<void> applyFromJson(Map<String, dynamic> json) async {
    _timeMode = json['timeMode'] as String? ?? 'auto';
    _timeOffsetMinutes = (json['timeOffsetMinutes'] as num?)?.toInt() ?? 0;
    _timezone = json['timezone'] as String? ?? 'Africa/Cairo';
    _timeFormat = json['timeFormat'] as String? ?? '24h';
    _dateFormat = json['dateFormat'] as String? ?? 'dd/MM/yyyy';

    final baseStr = json['manualBaseTime'] as String?;
    final setAtStr = json['manualBaseSetAt'] as String?;
    _manualBaseTime = baseStr != null ? DateTime.tryParse(baseStr) : null;
    _manualBaseSetAt = setAtStr != null ? DateTime.tryParse(setAtStr) : null;

    await _saveToPrefs();
    notifyListeners();
  }

  /// Updates individual fields (used by the settings UI before saving to server).
  Future<void> update({
    String? timeMode,
    int? timeOffsetMinutes,
    DateTime? manualBaseTime,
    DateTime? manualBaseSetAt,
    String? timezone,
    String? timeFormat,
    String? dateFormat,
  }) async {
    if (timeMode != null) _timeMode = timeMode;
    if (timeOffsetMinutes != null) _timeOffsetMinutes = timeOffsetMinutes;
    if (manualBaseTime != null) _manualBaseTime = manualBaseTime;
    if (manualBaseSetAt != null) _manualBaseSetAt = manualBaseSetAt;
    if (timezone != null) _timezone = timezone;
    if (timeFormat != null) _timeFormat = timeFormat;
    if (dateFormat != null) _dateFormat = dateFormat;

    await _saveToPrefs();
    notifyListeners();
  }

  /// Builds the JSON payload to send to PUT /api/restaurants/time.
  Map<String, dynamic> toJson() => {
        'timeMode': _timeMode,
        'timeOffsetMinutes': _timeOffsetMinutes,
        'manualBaseTime': _manualBaseTime?.toIso8601String(),
        'manualBaseSetAt': _manualBaseSetAt?.toIso8601String(),
        'timezone': _timezone,
        'timeFormat': _timeFormat,
        'dateFormat': _dateFormat,
      };

  // ── Persistence ──────────────────────────────────────────────────────────────

  Future<void> _loadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _timeMode = prefs.getString(_kTimeMode) ?? 'auto';
    _timeOffsetMinutes = prefs.getInt(_kOffset) ?? 0;
    _timezone = prefs.getString(_kTimezone) ?? 'Africa/Cairo';
    _timeFormat = prefs.getString(_kTimeFormat) ?? '24h';
    _dateFormat = prefs.getString(_kDateFormat) ?? 'dd/MM/yyyy';

    final baseStr = prefs.getString(_kManualBase);
    final setAtStr = prefs.getString(_kManualSetAt);
    _manualBaseTime = baseStr != null ? DateTime.tryParse(baseStr) : null;
    _manualBaseSetAt = setAtStr != null ? DateTime.tryParse(setAtStr) : null;

    notifyListeners();
  }

  Future<void> _saveToPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTimeMode, _timeMode);
    await prefs.setInt(_kOffset, _timeOffsetMinutes);
    await prefs.setString(_kTimezone, _timezone);
    await prefs.setString(_kTimeFormat, _timeFormat);
    await prefs.setString(_kDateFormat, _dateFormat);

    if (_manualBaseTime != null) {
      await prefs.setString(_kManualBase, _manualBaseTime!.toIso8601String());
    } else {
      await prefs.remove(_kManualBase);
    }
    if (_manualBaseSetAt != null) {
      await prefs.setString(_kManualSetAt, _manualBaseSetAt!.toIso8601String());
    } else {
      await prefs.remove(_kManualSetAt);
    }
  }
}

// ── Static helper (usable without BuildContext, e.g. in PrintService) ────────

/// Reads time/date settings from SharedPreferences and formats a [DateTime].
/// Call [TimeHelper.formatDateTime], [TimeHelper.formatTime], [TimeHelper.formatDate]
/// from anywhere — no context or provider needed.
class TimeHelper {
  static String? _timeFormat;
  static String? _dateFormat;
  static String? _timeMode;
  static int? _offsetMinutes;
  static DateTime? _manualBase;
  static DateTime? _manualSetAt;

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    _timeMode = prefs.getString('time_settings_mode') ?? 'auto';
    _offsetMinutes = prefs.getInt('time_settings_offset') ?? 0;
    _timeFormat = prefs.getString('time_settings_time_format') ?? '24h';
    _dateFormat = prefs.getString('time_settings_date_format') ?? 'dd/MM/yyyy';
    final b = prefs.getString('time_settings_manual_base');
    final s = prefs.getString('time_settings_manual_set_at');
    _manualBase = b != null ? DateTime.tryParse(b) : null;
    _manualSetAt = s != null ? DateTime.tryParse(s) : null;
  }

  static DateTime now() {
    if (_timeMode == 'manual' && _manualBase != null && _manualSetAt != null) {
      return _manualBase!.add(DateTime.now().difference(_manualSetAt!));
    }
    return DateTime.now().add(Duration(minutes: _offsetMinutes ?? 0));
  }

  static String formatTime(DateTime dt) {
    final local = dt.toLocal();
    if ((_timeFormat ?? '24h') == '12h') {
      return DateFormat('hh:mm a').format(local);
    }
    return DateFormat('HH:mm').format(local);
  }

  static String formatDate(DateTime dt) {
    final local = dt.toLocal();
    try {
      return DateFormat(_dateFormat ?? 'dd/MM/yyyy').format(local);
    } catch (_) {
      return DateFormat('dd/MM/yyyy').format(local);
    }
  }

  static String formatDateTime(DateTime dt) =>
      '${formatDate(dt)}  ${formatTime(dt)}';
}
