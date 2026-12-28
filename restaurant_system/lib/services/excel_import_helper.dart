import 'package:excel/excel.dart' hide Border;
import 'package:quickserve_shared/utils/log.dart';

/// Shared utilities for Excel import across all admin screens.
///
/// Rule: sheet name is FLEXIBLE (always use first sheet).
///       Column names are FIXED and matched case-insensitively.
///
/// excel ^4.0.6 notes:
///   - Use wb.tables (Map&lt;String, Sheet?&gt;) to access sheets.
///   - CellValue subtypes: TextCellValue, DoubleCellValue, IntCellValue, BoolCellValue.
///   - TextCellValue stores an excel-internal TextSpan; extract text via dynamic.
///   - All cell access uses safe ?. operators — no ! anywhere.

/// Returns the first non-null, non-empty sheet from [wb].
Sheet? excelFirstSheet(Excel wb) {
  // wb.tables is the stable API across excel versions
  for (final key in wb.tables.keys) {
    final s = wb.tables[key];
    if (s != null && s.rows.isNotEmpty) return s;
  }
  return null;
}

/// Builds a lowercase key → column-index map from the header row (row 0).
/// Example: {'namear': 0, 'name': 1, 'price': 2}
Map<String, int> excelBuildHeaderMap(Sheet sheet) {
  final map = <String, int>{};
  if (sheet.rows.isEmpty) return map;
  final header = sheet.rows[0];
  for (int i = 0; i < header.length; i++) {
    final key = _safeText(header[i]).toLowerCase();
    if (key.isNotEmpty) map[key] = i;
  }
  return map;
}

/// Reads a cell as a trimmed string. Returns '' if missing/null.
String excelCellStr(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return '';
  return _safeText(row[colIdx]);
}

/// Reads a cell as a double. Returns null if missing/unparseable.
double? excelCellDouble(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return null;
  final cell = row[colIdx];
  if (cell == null) return null;
  final v = cell.value;
  if (v == null) return null;
  try {
    if (v is DoubleCellValue) return v.value;
    if (v is IntCellValue) return v.value.toDouble();
  } catch (e) {
    Log.w('ExcelImportHelper', 'excelCellStr failed', e);
  }
  return double.tryParse(_safeText(cell).trim());
}

/// Reads a cell as an int. Returns null if missing/unparseable.
int? excelCellInt(List<Data?> row, int? colIdx) =>
    excelCellDouble(row, colIdx)?.toInt();

/// Reads a cell as a bool.
/// Truthy: true, 1, yes, نعم. Returns null if missing.
bool? excelCellBool(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return null;
  final cell = row[colIdx];
  if (cell == null) return null;
  final v = cell.value;
  if (v == null) return null;
  try {
    if (v is BoolCellValue) return v.value;
    if (v is IntCellValue) return v.value == 1;
  } catch (e) {
    Log.w('ExcelImportHelper', 'excelCellStr failed', e);
  }
  final s = _safeText(cell).toLowerCase().trim();
  if (s == 'true' || s == '1' || s == 'yes' || s == 'نعم') return true;
  if (s == 'false' || s == '0' || s == 'no' || s == 'لا') return false;
  return null;
}

// ─── Private helpers ─────────────────────────────────────────────────────────

/// Extracts a plain text string from a nullable [Data] cell.
/// Never throws. Never returns null. Uses every safe fallback.
String _safeText(Data? cell) {
  if (cell == null) return '';
  try {
    final v = cell.value;
    if (v == null) return '';
    // Numeric types — fast path
    if (v is IntCellValue) return v.value.toString();
    if (v is DoubleCellValue) return v.value.toString();
    if (v is BoolCellValue) return v.value.toString();
    if (v is TextCellValue) {
      // excel 4.x: TextCellValue.value is an internal TextSpan.
      // The TextSpan object has a .text field (String).
      // Use dynamic dispatch to avoid compile-time dependency on TextSpan type.
      try {
        final spanText = (v.value as dynamic).text;
        if (spanText is String && spanText.isNotEmpty) return spanText.trim();
      } catch (e) {
        Log.w('ExcelImportHelper', '_safeText failed', e);
      }
      // Second fallback: iterate children if TextSpan has them
      try {
        final children = (v.value as dynamic).children as List?;
        if (children != null) {
          final buf = StringBuffer();
          for (final child in children) {
            try {
              buf.write((child as dynamic).text ?? '');
            } catch (e) {
              Log.w('ExcelImportHelper', '_safeText failed', e);
            }
          }
          final s = buf.toString().trim();
          if (s.isNotEmpty) return s;
        }
      } catch (e) {
        Log.w('ExcelImportHelper', '_safeText failed', e);
      }
      // Last resort: CellValue.toString()
      return v.toString().trim();
    }
    // Any other CellValue subtype
    return v.toString().trim();
  } catch (_) {
    return '';
  }
}
