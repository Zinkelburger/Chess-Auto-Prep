import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A disk that takes [room] bytes of the files named `*.part` and then says
/// it is full, as a real one does in the middle of a download. Everything
/// else is the real disk's. Run code on it with [run].
final class FullDisk extends IOOverrides {
  FullDisk(this.room);

  int room;

  /// The `.part` files opened and not closed again.
  int open = 0;

  Future<T> run<T>(Future<T> Function() body) =>
      IOOverrides.runWithIOOverrides(body, this);

  @override
  File createFile(String path) => path.endsWith('.part')
      ? _FullFile(this, super.createFile(path))
      : super.createFile(path);
}

/// The members a download uses; any other throws.
final class _FullFile implements File {
  _FullFile(this._disk, this._real);

  final FullDisk _disk;
  final File _real;

  @override
  String get path => _real.path;

  @override
  Future<bool> exists() => _real.exists();

  @override
  Future<int> length() => _real.length();

  @override
  Future<File> rename(String newPath) => _real.rename(newPath);

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _real.delete(recursive: recursive);

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async {
    final handle = await _real.open(mode: mode);
    _disk.open++;
    return _FullHandle(_disk, handle);
  }

  @override
  IOSink openWrite({
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
  }) => IOSink(_Consumer(this, mode), encoding: encoding);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FullHandle implements RandomAccessFile {
  _FullHandle(this._disk, this._real);

  final FullDisk _disk;
  final RandomAccessFile _real;

  @override
  String get path => _real.path;

  /// Writes what still fits, then fails.
  @override
  Future<RandomAccessFile> writeFrom(
    List<int> buffer, [
    int start = 0,
    int? end,
  ]) async {
    final stop = end ?? buffer.length;
    final fits = (stop - start).clamp(0, _disk.room);
    _disk.room -= fits;
    await _real.writeFrom(buffer, start, start + fits);
    if (fits == stop - start) return this;
    throw FileSystemException(
      'writeFrom failed',
      path,
      OSError('No space left on device', Platform.isWindows ? 112 : 28),
    );
  }

  @override
  Future<void> close() async {
    await _real.close();
    _disk.open--;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What dart:io's own `File.openWrite` writes through.
final class _Consumer implements StreamConsumer<List<int>> {
  _Consumer(this._file, this._mode);

  final File _file;
  final FileMode _mode;
  RandomAccessFile? _handle;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    final handle = _handle ??= await _file.open(mode: _mode);
    try {
      await for (final chunk in stream) {
        await handle.writeFrom(chunk);
      }
    } on Object {
      await close();
      rethrow;
    }
  }

  @override
  Future<void> close() async {
    final handle = _handle;
    _handle = null;
    await handle?.close();
  }
}
