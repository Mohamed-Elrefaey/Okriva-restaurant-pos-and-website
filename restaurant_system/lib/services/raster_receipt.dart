import 'dart:typed_data';
import 'package:printing/printing.dart';
import 'package:quickserve_shared/utils/log.dart';

/// Converts a receipt PDF into a **continuous** ESC/POS raster byte stream for
/// a thermal printer.
///
/// Why raster instead of sending the PDF to the Windows driver: the driver
/// treats every print as a fixed-length page and silently clips anything past
/// the first page — which is why long shift reports lost most of their
/// categories. Rasterising the whole report into one tall 1-bit image and
/// emitting it as `GS v 0` raster commands makes the printer feed paper and
/// print until the image ends, with no page concept at all. It also renders
/// Arabic perfectly, because the text is baked into the image (independent of
/// the printer's own font/codepage).
class RasterReceipt {
  RasterReceipt._();

  // ESC/POS control sequences.
  static const _init = <int>[0x1B, 0x40]; // ESC @  — reset
  static const _feed = <int>[0x1B, 0x64, 0x04]; // ESC d 4 — feed 4 lines
  static const _cut = <int>[0x1D, 0x56, 0x00]; // GS V 0 — full cut

  /// Rasterises [pdfBytes] to a [dots]-wide 1-bit image and returns the full
  /// ESC/POS byte stream (init + raster bands + feed + cut).
  ///
  /// [dots] is the printer's horizontal resolution in dots: 384 for a 58 mm
  /// printer, 576 for an 80 mm printer.
  static Future<Uint8List> encodePdf(
    Uint8List pdfBytes, {
    required int dots,
  }) async {
    // Pick a DPI so the rendered page comes out exactly [dots] wide. The
    // report page is 72.1 mm wide, so dpi = dots / (72.1 mm in inches).
    const pageWidthInches = 72.1 / 25.4;
    final dpi = dots / pageWidthInches;

    final out = <int>[];
    out.addAll(_init);

    final bytesPerRow = (dots + 7) ~/ 8;
    var totalRows = 0;
    var pageCount = 0;

    await for (final page in Printing.raster(pdfBytes, dpi: dpi)) {
      pageCount++;
      final w = page.width;
      final h = page.height;
      final px = page.pixels; // RGBA, row-major, w*h*4 bytes.
      Log.d(
        'RasterReceipt',
        '🖨️ RasterReceipt: page $pageCount rasterised to ${w}x$h '
            'pixels (${px.length} raw bytes)',
      );

      // Emit the page in horizontal bands. Splitting keeps each GS v 0 command
      // within any printer's image buffer; bands print contiguously (no gap).
      const bandHeight = 128;
      for (var y0 = 0; y0 < h; y0 += bandHeight) {
        final bh = (y0 + bandHeight <= h) ? bandHeight : (h - y0);

        // GS v 0 header: m=0, xL/xH = bytes/row, yL/yH = rows in this band.
        out.addAll([
          0x1D,
          0x76,
          0x30,
          0x00,
          bytesPerRow & 0xFF,
          (bytesPerRow >> 8) & 0xFF,
          bh & 0xFF,
          (bh >> 8) & 0xFF,
        ]);

        for (var y = y0; y < y0 + bh; y++) {
          for (var b = 0; b < bytesPerRow; b++) {
            var byte = 0;
            for (var bit = 0; bit < 8; bit++) {
              final x = b * 8 + bit;
              // Pad to the right of the actual raster width with white.
              var dark = false;
              if (x < w && x < dots) {
                final i = (y * w + x) * 4;
                final a = px[i + 3];
                if (a >= 32) {
                  final lum =
                      (px[i] * 299 + px[i + 1] * 587 + px[i + 2] * 114) ~/ 1000;
                  dark = lum < 128;
                }
              }
              if (dark) byte |= (0x80 >> bit);
            }
            out.add(byte);
          }
        }
        totalRows += bh;
      }
    }

    out.addAll(_feed);
    out.addAll(_cut);

    Log.d(
      'RasterReceipt',
      '🖨️ RasterReceipt: encoded ${out.length} bytes '
          '($pageCount page(s), $totalRows rows, $dots dots wide, dpi=${dpi.toStringAsFixed(1)})',
    );
    if (pageCount == 0) {
      // Printing.raster() yielded nothing — the printer would receive only
      // init+feed+cut (a blank paper feed), which looks like "nothing
      // printed" even though the send itself "succeeds".
      Log.e(
        'RasterReceipt',
        '❌ RasterReceipt: Printing.raster() produced ZERO pages — '
            'the PDF failed to rasterise (malformed PDF or unsupported on this platform).',
      );
    }
    return Uint8List.fromList(out);
  }

  /// The standard thermal roll width for this deployment, in dots.
  /// Confirmed 80 mm paper (measured width) — matches the 72.1 mm print
  /// area every other receipt in the app already uses. 576 dots = 72.1 mm
  /// at 203 dpi, the standard resolution for 80 mm thermal printers.
  /// (384 would be for a 58 mm printer — not this deployment.)
  static const int defaultDots = 576;
}
