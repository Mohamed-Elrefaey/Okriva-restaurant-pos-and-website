import 'package:excel/excel.dart' hide Border;

/// Shared utilities for Excel import across all admin screens.
///
/// Rule: sheet name is FLEXIBLE (always use first sheet).
///       Column names are FIXED and matched case-insensitively.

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
    final key = header[i]?.value?.toString().trim().toLowerCase() ?? '';
    if (key.isNotEmpty) map[key] = i;
  }
  return map;
}

/// Reads a cell as a trimmed string. Returns '' if missing/null.
String excelCellStr(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return '';
  return row[colIdx]?.value?.toString().trim() ?? '';
}

/// Reads a cell as a double. Returns null if missing/unparseable.
double? excelCellDouble(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return null;
  final v = row[colIdx]?.value;
  if (v == null) return null;
  if (v is double) return v;
  if (v is int) return v.toDouble();
  return double.tryParse(v.toString().trim());
}

/// Reads a cell as an int. Returns null if missing/unparseable.
int? excelCellInt(List<Data?> row, int? colIdx) =>
    excelCellDouble(row, colIdx)?.toInt();

/// Reads a cell as a bool.
/// Truthy: true, 1, yes, نعم. Returns null if missing.
bool? excelCellBool(List<Data?> row, int? colIdx) {
  if (colIdx == null || colIdx >= row.length) return null;
  final v = row[colIdx]?.value;
  if (v == null) return null;
  if (v is bool) return v;
  if (v is int) return v == 1;
  final s = v.toString().toLowerCase().trim();
  return s == 'true' || s == '1' || s == 'yes' || s == 'نعم';
}
