import 'dart:io';

/// Why the file at [path] cannot be read, or null when it can. It is opened
/// and closed, not read, so a large one costs nothing.
Future<Object?> whyUnreadable(String path) async {
  try {
    final file = await File(path).open();
    await file.close();
    return null;
  } on Object catch (error) {
    // A name no file can have is an argument error, not the disk's.
    return error;
  }
}
