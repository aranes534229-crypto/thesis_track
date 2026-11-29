import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Thrown when the chosen file is not a DOCX/PDF or is 700 KB or larger.
class InvalidChapterFileException implements Exception {
  const InvalidChapterFileException();

  String get message => 'File must be a DOCX or PDF under 700 KB.';
}

class PickedChapterFile {
  const PickedChapterFile({required this.fileName, required this.bytes});

  final String fileName;
  final Uint8List bytes;

  /// The size of the file in KB. Shown to the student before the upload
  /// is confirmed.
  double get sizeInKb => bytes.length / 1024;
}

class ChapterFileService {
  static const int maxFileSizeBytes = 700 * 1024;

  /// Opens the file picker and reads the chosen file.
  ///
  /// Returns null when the user cancels the picker. Throws
  /// [InvalidChapterFileException] when the file is not allowed.
  Future<PickedChapterFile?> pickChapterFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['docx', 'pdf'],
    );

    if (file == null) {
      return null;
    }

    final bytes = await file.readAsBytes();
    final extension = _extensionOf(file.name);

    if (extension != 'docx' && extension != 'pdf') {
      throw const InvalidChapterFileException();
    }

    if (bytes.length >= maxFileSizeBytes) {
      throw const InvalidChapterFileException();
    }

    return PickedChapterFile(fileName: file.name, bytes: bytes);
  }

  /// Downloads the bytes through the browser, using the original file name.
  Future<void> downloadBytes({
    required String fileName,
    required Uint8List bytes,
  }) async {
    await FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeTypeFor(fileName),
    );
  }

  /// The browser content type for a DOCX or PDF file.
  String mimeTypeFor(String fileName) {
    if (_extensionOf(fileName) == 'pdf') {
      return 'application/pdf';
    }
    return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  }

  String? _extensionOf(String fileName) {
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex < 0 || dotIndex == fileName.length - 1) {
      return null;
    }
    return fileName.substring(dotIndex + 1).toLowerCase();
  }
}
