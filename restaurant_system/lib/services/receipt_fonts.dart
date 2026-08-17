import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;
import 'package:quickserve_shared/utils/log.dart';

/// Loads the Cairo Arabic fonts used by every receipt/report PDF from local
/// bundled assets, caching them for the session.
///
/// These used to be fetched from Google Fonts at print time
/// (`PdfGoogleFonts.cairoRegular()`), which meant a live internet connection
/// was required to print. Under heavy load or a flaky connection the fetch
/// would hang (freezing the print flow) or fail — and on failure the PDF was
/// rendered with a fallback font that has no Arabic glyphs, so receipts came
/// out as rows of �□▢ boxes. Bundling the fonts locally makes printing fully
/// offline and deterministic.
class ReceiptFonts {
  ReceiptFonts._();

  static pw.Font? _regular;
  static pw.Font? _bold;

  static Future<pw.Font> regular() async =>
      _regular ??= await _load('assets/fonts/Cairo-Regular.ttf');

  static Future<pw.Font> bold() async =>
      _bold ??= await _load('assets/fonts/Cairo-Bold.ttf');

  /// Drops the cached fonts (e.g. on OS memory-pressure signals). Cheap to
  /// rebuild — the next print just reloads the ~94 KB TTF assets.
  static void clearCache() {
    _regular = null;
    _bold = null;
  }

  /// Loads a bundled TTF into a [pw.Font]. On failure it logs loudly and
  /// rethrows rather than falling through to a default (glyphless) font —
  /// a hard failure that stops the print is safer than silently emitting a
  /// receipt full of □□□ boxes that the cashier might not notice.
  static Future<pw.Font> _load(String asset) async {
    try {
      return pw.Font.ttf(await rootBundle.load(asset));
    } catch (e, st) {
      Log.e('ReceiptFonts', '❌ ReceiptFonts: failed to load bundled font "$asset": $e\n$st');
      rethrow;
    }
  }
}
