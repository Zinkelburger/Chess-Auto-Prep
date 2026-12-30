import 'dart:async';
import 'dart:io';

/// Writes [chunks], a download on its way in, to [file]: from its start, or
/// onto its end with [FileMode.append]. Answers false when [stop] completed
/// before the last chunk came, which ends the transfer at once, even one
/// that is stalled.
///
/// The next chunk is asked for only once the one before is in the file, so
/// what is held in memory stays small however slow the disk, and the first
/// error, the disk's or the transfer's, ends both and is thrown. `openWrite`
/// does neither: its sink keeps every chunk not written yet, and once a write
/// has failed its `flush` never completes. Whatever ends the transfer, the
/// file is closed and holds the start of what came.
Future<bool> writeArriving(
  File file,
  Stream<List<int>> chunks, {
  FileMode mode = FileMode.write,
  Future<void>? stop,
}) async {
  final RandomAccessFile handle;
  try {
    handle = await file.open(mode: mode);
  } on Object {
    // One never listened to would hold its connection open.
    unawaited(chunks.listen(null).cancel());
    rethrow;
  }
  final arriving = StreamIterator(chunks);
  var stopped = false;
  unawaited(
    stop?.then((_) {
      stopped = true;
      // Ends a wait for the next chunk too.
      return arriving.cancel();
    }),
  );
  try {
    while (!stopped && await arriving.moveNext()) {
      await handle.writeFrom(arriving.current);
    }
    return !stopped;
  } finally {
    // Not waited for: a stalled connection may take its time to close.
    unawaited(arriving.cancel());
    await handle.close();
  }
}
