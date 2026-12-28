import 'dart:convert';
import 'dart:io';
import 'package:quickserve_shared/utils/log.dart';

class BluetoothDevice {
  final String name;
  final String address;

  BluetoothDevice({required this.name, required this.address});

  @override
  String toString() => '$name ($address)';
}

class BluetoothScanner {
  static Future<List<BluetoothDevice>> scan() async {
    try {
      final result = await Process.run('powershell', [
        '-NonInteractive',
        '-NoProfile',
        '-Command',
        r'''
$bt = Get-WmiObject -Class BluetoothDevice -Namespace "root\cimv2\bluetooth" -ErrorAction SilentlyContinue
if (-not $bt) {
  # Fallback: use Get-PnpDevice for Bluetooth radios
  $bt = Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -like "*printer*" -or $_.FriendlyName -like "*POS*" -or $_.FriendlyName -like "*thermal*" }
}
$bt | ForEach-Object {
  [PSCustomObject]@{
    Name    = $_.Name -or $_.FriendlyName -or "Unknown"
    Address = $_.DeviceID -or $_.InstanceId -or ""
  }
} | ConvertTo-Json -Compress
''',
      ]);

      if (result.exitCode == 0) {
        final out = result.stdout.toString().trim();
        if (out.isNotEmpty && out != 'null') {
          dynamic data;
          try {
            data = jsonDecode(out);
          } catch (_) {
            return [];
          }
          if (data is List) {
            return data
                .map(
                  (d) => BluetoothDevice(
                    name:
                        d['Name']?.toString() ??
                        d['FriendlyName']?.toString() ??
                        'Unknown',
                    address:
                        d['Address']?.toString() ??
                        d['InstanceId']?.toString() ??
                        '',
                  ),
                )
                .toList();
          }
          if (data is Map) {
            return [
              BluetoothDevice(
                name: data['Name']?.toString() ?? 'Unknown',
                address: data['Address']?.toString() ?? '',
              ),
            ];
          }
        }
      }
      return [];
    } catch (e) {
      Log.e('BluetoothScanner', 'BluetoothScanner error: $e');
      return [];
    }
  }

  /// Get list of paired Bluetooth devices from Windows
  static Future<List<BluetoothDevice>> getPairedDevices() async {
    try {
      final result = await Process.run('powershell', [
        '-NonInteractive',
        '-NoProfile',
        '-Command',
        r'''
$devices = Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue
$devices | ForEach-Object {
  [PSCustomObject]@{
    Name    = $_.FriendlyName
    Address = $_.InstanceId
  }
} | ConvertTo-Json -Compress
''',
      ]);

      if (result.exitCode == 0) {
        final out = result.stdout.toString().trim();
        if (out.isNotEmpty && out != 'null') {
          dynamic data;
          try {
            data = jsonDecode(out);
          } catch (_) {
            return [];
          }
          if (data is List) {
            return data
                .map(
                  (d) => BluetoothDevice(
                    name: d['Name']?.toString() ?? 'Unknown',
                    address: d['Address']?.toString() ?? '',
                  ),
                )
                .toList();
          }
        }
      }
      return [];
    } catch (e) {
      Log.e('BluetoothScanner', 'BluetoothScanner getPairedDevices error: $e');
      return [];
    }
  }
}
