import 'package:excel/excel.dart';
import 'package:grow_buddy_app/GB_Services/GB_AttendanceApi.dart';

/// One pupil's line in a report: what the three columns hold for that day.
class GB_ReportRow {
  const GB_ReportRow({
    required this.rollNumber,
    required this.name,
    required this.status,
  });

  final int? rollNumber;
  final String name;
  final GB_AttendanceStatus status;
}

/// One day's sheet in a class's report: the sheet's name (the date) and a row
/// per pupil.
class GB_ReportDay {
  const GB_ReportDay({required this.sheetName, required this.rows});

  /// The date, as the sheet is named — `2026-10-31`. Kept to ten characters
  /// with no `:` or `/`, which a sheet name may not carry.
  final String sheetName;

  final List<GB_ReportRow> rows;
}

/// Builds the `.xlsx` for one class: a sheet per date, each named by the date,
/// with Roll No. / Name / Attendance Status.
///
/// Pure — no I/O — so the encoding can be tested without a device or a server,
/// the same split the class archive keeps between its codec and its file
/// dialogs. [GB_DownloadsFile] writes the bytes this returns.
class GB_AttendanceReport {
  const GB_AttendanceReport._();

  static const List<String> columns = <String>[
    "Roll No.",
    "Name",
    "Attendance Status",
  ];

  /// Encodes [days] into a workbook and returns its bytes. A pupil's status is
  /// written "Present" or "Absent" — the register only carries who was marked,
  /// so a pupil absent from a day's register reads as Absent here.
  static List<int> buildWorkbook(List<GB_ReportDay> days) {
    final Excel workbook = Excel.createExcel();

    for (final GB_ReportDay day in days) {
      final Sheet sheet = workbook[day.sheetName];
      sheet.appendRow(
        columns.map<CellValue?>((String c) => TextCellValue(c)).toList(),
      );
      for (final GB_ReportRow row in day.rows) {
        sheet.appendRow(<CellValue?>[
          row.rollNumber == null
              ? TextCellValue("")
              : IntCellValue(row.rollNumber!),
          TextCellValue(row.name),
          TextCellValue(
            row.status == GB_AttendanceStatus.present ? "Present" : "Absent",
          ),
        ]);
      }
    }

    // createExcel() seeds a "Sheet1"; drop it so only the dated sheets ship.
    // Deleted after the real sheets exist, because a workbook must keep one.
    if (days.isNotEmpty) workbook.delete("Sheet1");

    final List<int>? bytes = workbook.encode();
    if (bytes == null) {
      throw StateError("The attendance workbook could not be encoded.");
    }
    return bytes;
  }
}
