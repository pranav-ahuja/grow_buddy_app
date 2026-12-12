import 'package:flutter/services.dart';

/// A failure saving a file to the device's Downloads folder, with a message
/// the UI can show as-is.
class GB_DownloadException implements Exception {
  GB_DownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Writes a file straight into the device's public Downloads folder.
///
/// Backed by the `growbuddy/downloads` platform channel (see `MainActivity` on
/// Android), which uses MediaStore on Android 10+ — no storage permission, and
/// the file lands in Downloads itself rather than an app-private directory.
///
/// The class archive deliberately uses the system "Save as" dialog instead;
/// this path exists for the attendance report, which writes one file per class
/// and would otherwise put the teacher through a dialog for each one.
class GB_DownloadsFile {
  const GB_DownloadsFile._();

  static const MethodChannel _channel = MethodChannel("growbuddy/downloads");

  /// The media type for an `.xlsx` workbook.
  static const String xlsxMimeType =
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";

  /// Saves [bytes] as [fileName] in Downloads and returns the name it was
  /// stored under. MediaStore de-duplicates, so "Nursery.xlsx" can come back as
  /// "Nursery (1).xlsx" when one already exists.
  ///
  /// Throws [GB_DownloadException] on any failure — including a platform that
  /// has no such channel (iOS, desktop, web), where the caller should fall back
  /// to a save dialog or tell the user.
  static Future<String> save({
    required String fileName,
    required Uint8List bytes,
    String mimeType = xlsxMimeType,
  }) async {
    try {
      final String? savedAs = await _channel.invokeMethod<String>(
        "saveToDownloads",
        <String, dynamic>{
          "fileName": fileName,
          "bytes": bytes,
          "mimeType": mimeType,
        },
      );
      return savedAs ?? fileName;
    } on MissingPluginException {
      throw GB_DownloadException(
        "Saving to Downloads is only supported on Android in this build.",
      );
    } on PlatformException catch (error) {
      throw GB_DownloadException(
        error.message ?? "Could not save the file to Downloads.",
      );
    }
  }
}
