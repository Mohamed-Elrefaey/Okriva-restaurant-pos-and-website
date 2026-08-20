/// Web build: no filesystem to write to, and the browser console already keeps
/// the output.
class LogSink {
  const LogSink._();
  static void write(String line) {}
  static Future<String?> path() async => null;
}
