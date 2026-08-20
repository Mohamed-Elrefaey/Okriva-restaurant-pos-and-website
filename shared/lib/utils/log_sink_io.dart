import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Appends log lines to a file next to the app's data.
///
/// Release builds print to a console nobody on a till can see, so a failure in
/// the field could only ever be inferred. Writing the same lines to a file
/// means a problem can be read rather than guessed at.
///
/// Writes are queued and flushed together: logging happens on hot paths and a
/// synchronous write per line would be felt.
class LogSink {
  const LogSink._();

  static final List<String> _pending = [];
  static Timer? _flushTimer;
  static File? _file;
  static bool _opening = false;

  /// Kept small — this is for diagnosing the last few minutes, not an archive.
  static const int _maxBytes = 2 * 1024 * 1024;

  static Future<File?> _open() async {
    final existing = _file;
    if (existing != null) return existing;
    if (_opening) return null;
    _opening = true;
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File(p.join(dir.path, 'restopos.log'));
      if (!await file.exists()) {
        await file.create(recursive: true);
      } else if (await file.length() > _maxBytes) {
        // Single roll-over: keep one previous file, discard anything older.
        final previous = File(p.join(dir.path, 'restopos.prev.log'));
        if (await previous.exists()) await previous.delete();
        await file.rename(previous.path);
        await File(p.join(dir.path, 'restopos.log')).create(recursive: true);
      }
      _file = File(p.join(dir.path, 'restopos.log'));
      return _file;
    } catch (_) {
      return null;
    } finally {
      _opening = false;
    }
  }

  static void write(String line) {
    _pending.add('${DateTime.now().toIso8601String()} $line');
    _flushTimer ??= Timer(const Duration(seconds: 2), _flush);
  }

  static Future<void> _flush() async {
    _flushTimer = null;
    if (_pending.isEmpty) return;
    final lines = List<String>.from(_pending);
    _pending.clear();
    try {
      final file = await _open();
      if (file == null) return;
      await file.writeAsString('${lines.join('\n')}\n',
          mode: FileMode.append, flush: true);
    } catch (_) {
      // Logging must never be the thing that breaks a sale.
    }
  }

  /// Where the file lives, for showing the operator.
  static Future<String?> path() async => (await _open())?.path;
}
