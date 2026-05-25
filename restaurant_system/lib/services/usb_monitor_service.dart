import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class UsbDevice {
  final String name;
  final String vid;
  final String pid;
  final String instanceId;

  const UsbDevice({
    required this.name,
    required this.vid,
    required this.pid,
    required this.instanceId,
  });

  factory UsbDevice.fromMap(Map<String, dynamic> map) => UsbDevice(
        name: map['name'] as String? ?? '',
        vid: map['vid'] as String? ?? '',
        pid: map['pid'] as String? ?? '',
        instanceId: map['instanceId'] as String? ?? '',
      );

  String get vidPidKey => vid.isEmpty && pid.isEmpty ? '' : '${vid}:$pid';
}

/// Monitors physical USB device presence using native Windows SetupAPI.
///
/// Checks are independent of the Windows print spooler, so they reflect
/// actual cable connection status, not installed printer drivers.
class UsbMonitorService {
  static const _channel = MethodChannel('com.quickserve.pos/usb_monitor');

  Timer? _pollTimer;
  String _lastVidPidKey = '';
  bool _lastPresent = false;

  final _controller = StreamController<bool>.broadcast();

  /// Stream of USB presence changes. Emits `true` when the monitored
  /// VID:PID device is connected, `false` when disconnected.
  Stream<bool> get presenceStream => _controller.stream;

  /// Current known presence state.
  bool get isPresent => _lastPresent;

  /// Enumerate all connected USB devices.
  static Future<List<UsbDevice>> enumerateAll() async {
    try {
      final result = await _channel.invokeMethod<List>('enumerateAll');
      if (result == null) return [];
      return result
          .map((e) => UsbDevice.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      debugPrint('UsbMonitorService.enumerateAll error: $e');
      return [];
    }
  }

  /// Check if a specific VID:PID device is physically present.
  static Future<bool> isVidPidPresent(String vid, String pid) async {
    if (vid.isEmpty) return false;
    try {
      final result = await _channel.invokeMethod<bool>('isVidPidPresent', {
        'vid': vid,
        'pid': pid,
      });
      return result ?? false;
    } catch (e) {
      debugPrint('UsbMonitorService.isVidPidPresent error: $e');
      return false;
    }
  }

  /// Check if any device with the given VID is present.
  static Future<bool> isVidPresent(String vid) async {
    if (vid.isEmpty) return false;
    try {
      final result = await _channel.invokeMethod<bool>('isVidPresent', {
        'vid': vid,
      });
      return result ?? false;
    } catch (e) {
      debugPrint('UsbMonitorService.isVidPresent error: $e');
      return false;
    }
  }

  /// Start polling for presence of a specific VID:PID device.
  /// The [vid] and optional [pid] identify the USB device to watch.
  void startMonitoring(String vid, [String pid = '']) {
    stopMonitoring();
    _lastVidPidKey = pid.isNotEmpty ? '$vid:$pid' : vid;
    _lastPresent = false;
    _pollOnce();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _pollOnce());
  }

  /// Stop polling.
  void stopMonitoring() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// Check if any configured USB printer has its physical device present.
  /// This checks the real USB hardware via SetupAPI, not the spooler.
  Future<bool> hasConnectedUsbPrinter(List<String> vidPidKeys) async {
    if (vidPidKeys.isEmpty) return false;
    final devices = await enumerateAll();
    for (final device in devices) {
      if (vidPidKeys.contains(device.vidPidKey)) return true;
    }
    return false;
  }

  Future<void> _pollOnce() async {
    try {
      final present = _lastVidPidKey.contains(':')
          ? await isVidPidPresent(
              _lastVidPidKey.split(':')[0],
              _lastVidPidKey.split(':')[1],
            )
          : await isVidPresent(_lastVidPidKey);

      if (present != _lastPresent) {
        _lastPresent = present;
        if (!_controller.isClosed) _controller.add(present);
      }
    } catch (_) {}
  }

  void dispose() {
    stopMonitoring();
    _controller.close();
  }
}
