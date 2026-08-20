import 'package:flutter/foundation.dart';

import 'log_sink.dart';

/// Leveled logging.
///
/// The codebase had 534 bare `debugPrint` calls with no levels and no way to
/// quiet them. `debugPrint` is not stripped from release builds — it is just a
/// rate-limited `print` — so every one of those lines ran on customer machines,
/// including ones echoing order contents and server payloads.
///
/// Levels here are filtered by [minLevel], which defaults to `debug` in debug
/// builds and `warn` in release. Diagnostics stay available while developing
/// and disappear from shipped builds; warnings and errors always survive,
/// because a silent failure in production is worse than a noisy one.
///
/// ```dart
/// Log.d('SYNC', 'processing ${rows.length} rows');   // dev only
/// Log.w('SYNC', 'queue is backing up');              // always
/// Log.e('SYNC', 'upload failed', error, stackTrace); // always
/// ```
enum LogLevel { debug, info, warn, error, none }

class Log {
  const Log._();

  /// Lowest level that gets printed. Assign to change it at runtime (e.g. a
  /// hidden "verbose logging" switch in settings for diagnosing a live site).
  static LogLevel minLevel = kReleaseMode ? LogLevel.warn : LogLevel.debug;

  static bool _enabled(LogLevel level) => level.index >= minLevel.index;

  /// Lowest level written to the log file, independent of what reaches the
  /// console. Release builds print at `warn` and nobody standing at a till can
  /// see a console anyway, so the file keeps more than the screen does — it is
  /// the only way a field problem gets diagnosed rather than guessed at.
  static LogLevel fileLevel = LogLevel.info;

  static void _emit(LogLevel level, String tag, String message,
      [Object? error, StackTrace? stackTrace]) {
    final toConsole = _enabled(level);
    final toFile = level.index >= fileLevel.index;
    if (!toConsole && !toFile) return;
    final label = switch (level) {
      LogLevel.debug => 'D',
      LogLevel.info => 'I',
      LogLevel.warn => 'W',
      LogLevel.error => 'E',
      LogLevel.none => '?',
    };
    if (toFile) {
      LogSink.write('[$label][$tag] $message'
          '${error != null ? '  cause: $error' : ''}');
    }
    if (!toConsole) return;
    debugPrint('[$label][$tag] $message');
    if (error != null) debugPrint('[$label][$tag]   cause: $error');
    // Stack traces only in debug — they are long and rarely actionable in the
    // field, where the message and cause are what get reported.
    if (stackTrace != null && !kReleaseMode) debugPrint('$stackTrace');
  }

  /// Routine diagnostics. Dropped in release.
  static void d(String tag, String message) =>
      _emit(LogLevel.debug, tag, message);

  /// Notable but expected events. Dropped in release.
  static void i(String tag, String message) =>
      _emit(LogLevel.info, tag, message);

  /// Something recoverable went wrong. Kept in release.
  static void w(String tag, String message, [Object? error]) =>
      _emit(LogLevel.warn, tag, message, error);

  /// Something failed. Kept in release.
  static void e(String tag, String message,
          [Object? error, StackTrace? stackTrace]) =>
      _emit(LogLevel.error, tag, message, error, stackTrace);
}
