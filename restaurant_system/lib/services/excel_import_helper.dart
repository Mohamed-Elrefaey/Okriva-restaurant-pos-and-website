import 'package:excel/excel.dart' hide Border;

/// Shared utilities for Excel import across all admin screens.
///
/// Rule: sheet name is FLEXIBLE (always use first sheet).
///       Column names are FIXED and matched case-insensitively.
///
/// excel ^4.0.6: Data.value is CellValue? — use typed subclasses
/// (DoubleCellValue, IntCellValue, TextCellValue, BoolCellValue).

/// Returns the first available sheet in [wb], regardless of sheet name.
Sheet? excelFirstSheet(Excel wb) {
  if (wb.sheets.isEmpty) return null;
  return wb.sheets.values.first;
}

/// Builds a lowercase key → column-index map from the header row (row 0).
/// Example: {'namear': 0, 'name': 1, 'orderindex': 2}
Map<String, int> excelBuildHeaderMap(Sheet sheet) {
  final map = <String, int>{};
  if (sheet.rows.isEmpty) return map;
  final header = sheet.rows[0];
  for (int i = 0; i < header.length; i++) {
    final raw = header[i]?.value;
    if (raw == null) continue;
    final key = _cellValueToString(raw).trim().toLowerCase();
    if (key.isNotEmpty) map[key] = i;
  }
  return map;
}

/// Reads a cell as a trimmed string. Returns '' if missing/null.
String excelCellStr(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return '';
  final raw = row[colIdx]?.value;
  if (raw == null) return '';
  return _cellValueToString(raw).trim();
}

/// Reads a cell as a double. Returns null if missing/unparseable.
double? excelCellDouble(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return null;
  final raw = row[colIdx]?.value;
  if (raw == null) return null;
  if (raw is DoubleCellValue) return raw.value;
  if (raw is IntCellValue)    return raw.value.toDouble();
  return double.tryParse(_cellValueToString(raw).trim());
}

/// Reads a cell as an int. Returns null if missing/unparseable.
int? excelCellInt(List<Data?> row, int? colIdx) =>
    excelCellDouble(row, colIdx)?.toInt();

/// Reads a cell as a bool.
/// Truthy: true, 1, yes, نعم. Returns null if missing.
bool? excelCellBool(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return null;
  final raw = row[colIdx]?.value;
  if (raw == null) return null;
  if (raw is BoolCellValue) return raw.value;
  if (raw is IntCellValue)  return raw.value == 1;
  final s = _cellValueToString(raw).toLowerCase().trim();
  return s == 'true' || s == '1' || s == 'yes' || s == 'نعم';
}

/// Converts any CellValue subtype to a plain string.
///
/// In excel ^4.0.6, TextCellValue.value is an excel-internal TextSpan whose
/// default toString() returns "Instance of 'TextSpan'", not the actual text.
/// We extract the text via dynamic dispatch on the TextSpan's `.text` field.
String _cellValueToString(CellValue v) {
  if (v is DoubleCellValue) return v.value.toString();
  if (v is IntCellValue)    return v.value.toString();
  if (v is BoolCellValue)   return v.value.toString();
  if (v is TextCellValue) {
    // TextSpan (excel's internal class) has a `.text` String? field.
    // Use dynamic dispatch to avoid compile-time type dependency.
    try {
      final text = (v.value as dynamic).text?.toString() ?? '';
      if (text.isNotEmpty) return text;
    } catch (_) {}
    // Fallback: CellValue-level toString (may be overridden in some versions)
    return v.toString();
  }
  // FormulaCellValue, DateCellValue, TimeCellValue, etc.
  return v.toString();
}
