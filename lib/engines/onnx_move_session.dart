import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:onnxruntime/onnxruntime.dart';

/// One opponent network held by ONNX Runtime: the session, the queue its
/// questions wait in, and its release.
///
/// The session holds the weights and is the only thing here that is
/// expensive. Inference is serialised and positions go in one at a time:
/// one run at a time keeps the network on the one thread it was built with,
/// and lets [dispose] release the session only once nothing is running on
/// it. What a position is encoded as and what the answer means belong to
/// the model that owns the session.
final class OnnxMoveSession {
  OnnxMoveSession._(this._session);

  /// Builds the session for [model], the `.onnx` bytes, off the calling
  /// isolate. Throws what the runtime throws: a build without it, a damaged
  /// file, a machine the library will not load on.
  static Future<OnnxMoveSession> open(Uint8List model) async {
    OrtEnv.instance.init();
    final address = await Isolate.run(() {
      // Each isolate initialises the runtime for itself.
      OrtEnv.instance.init();
      return createOnnxSession(model);
    });
    return OnnxMoveSession._(OrtSession.fromAddress(address));
  }

  final OrtSession _session;
  Future<void> _turn = Future.value();
  bool _disposed = false;

  /// Whether [dispose] has been called: nothing more is asked of it.
  bool get disposed => _disposed;

  /// Runs [ask] once every question before it has been answered.
  Future<T> inTurn<T>(Future<T> Function() ask) {
    final answer = _turn.then((_) => ask());
    _turn = answer.then((_) {}, onError: (Object _) {});
    return answer;
  }

  /// The network's first output for [inputs], which are released whatever
  /// happens: its one row as numbers, or null when it answered in a shape
  /// that is not a row of numbers. A run that fails throws.
  Future<List<double>?> firstOutput(Map<String, OrtValueTensor> inputs) async {
    final options = OrtRunOptions();
    try {
      return await _runElsewhere(_session.address, options.address, {
        for (final MapEntry(:key, :value) in inputs.entries) key: value.address,
      });
    } finally {
      for (final input in inputs.values) {
        input.release();
      }
      options.release();
    }
  }

  /// Releases the session once the question it may be answering is done.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_turn.then((_) => _session.release()));
  }
}

/// Runs the session at [session] on the tensors at [inputs] in an isolate
/// of its own and answers its first output, as [_row] reads it.
///
/// Not the wrapper's `runAsync`: its one worker isolate never answers a run
/// that failed, so the question waits for ever and every later one waits
/// behind it. Here the session, the options and the tensors cross as native
/// addresses — the wrapper's own worker adopts them the same way — the
/// outputs are read and released on the far side, and a failure comes back
/// as the error it is. The encoding and the softmax stay on the caller.
Future<List<double>?> _runElsewhere(
  int session,
  int options,
  Map<String, int> inputs,
) => Isolate.run(() => _run(session, options, inputs));

List<double>? _run(int session, int options, Map<String, int> inputs) {
  final outputs = OrtSession.fromAddress(session)
      .run(OrtRunOptions.fromAddress(options), {
        for (final MapEntry(:key, :value) in inputs.entries)
          key: OrtValueTensor.fromAddress(value),
      });
  try {
    // Output 0 is the move head. Maia's graph has a value head after it,
    // which the repertoire builder does not ask about.
    return outputs.isEmpty ? null : _row(outputs.first?.value);
  } finally {
    for (final output in outputs) {
      output?.release();
    }
  }
}

/// The one row of a `[1, n]` output, or a flat `[n]` one, copied out so it
/// does not outlive the tensor it came from. Null when the value is not
/// numbers at all.
List<double>? _row(Object? value) {
  if (value is! List<Object?>) return null;
  final head = value.isEmpty ? null : value.first;
  final row = head is List<Object?> ? head : value;
  final numbers = <double>[];
  for (final cell in row) {
    if (cell is! num) return null;
    numbers.add(cell.toDouble());
  }
  return numbers;
}

typedef _Status = Pointer<Void>;
typedef _Handle = Pointer<Void>;

/// The five ONNX Runtime C entry points the Dart wrapper does not reach.
typedef _SessionCalls = ({
  _Status Function(Pointer<_Handle>) createOptions,
  _Status Function(_Handle, int) setIntraOpThreads,
  _Status Function(_Handle) disableMemPattern,
  _Status Function(_Handle, _Handle, int, _Handle, Pointer<_Handle>)
  createSession,
  void Function(_Handle) releaseOptions,
});

/// Builds the ONNX session for [model] and returns its native address.
///
/// Two session options decide whether an opponent model is reproducible,
/// and the Dart wrapper exposes neither, so they are set through the C API
/// before the session exists. Memory patterns are off because with this
/// runtime and the Maia model the first run and every later run otherwise
/// disagree in the fourth decimal — 0.9220 against 0.9206 for the same
/// position (docs/ALGORITHM.md#maia-repeatability) — and a tree built from
/// numbers that change on the second ask cannot be reproduced or compared. One
/// intra-op thread is the other half of that: the runtime's thread pool
/// sums partial results in whatever order the threads finish.
///
/// Meant to be called inside `Isolate.run`. Parsing 45 MB of graph is one
/// long synchronous native call, which would stop the app dead; the session
/// outlives the isolate and is adopted with `OrtSession.fromAddress`.
int createOnnxSession(Uint8List model) {
  final calls = _bind();
  final options = calloc<_Handle>();
  final session = calloc<_Handle>();
  final buffer = calloc<Uint8>(model.length);
  void check(_Status status) => OrtStatus.checkOrtStatus(status.cast());
  try {
    check(calls.createOptions(options));
    check(calls.setIntraOpThreads(options.value, 1));
    check(calls.disableMemPattern(options.value));
    buffer.asTypedList(model.length).setAll(0, model);
    check(
      calls.createSession(
        OrtEnv.instance.ptr.cast(),
        buffer.cast(),
        model.length,
        options.value,
        session,
      ),
    );
    return session.value.address;
  } finally {
    if (options.value != nullptr) calls.releaseOptions(options.value);
    calloc.free(buffer);
    calloc.free(session);
    calloc.free(options);
  }
}

_SessionCalls _bind() {
  final api = OrtEnv.instance.ortApiPtr.ref;
  return (
    createOptions:
        api.CreateSessionOptions.cast<
              NativeFunction<_Status Function(Pointer<_Handle>)>
            >()
            .asFunction(),
    setIntraOpThreads:
        api.SetIntraOpNumThreads.cast<
              NativeFunction<_Status Function(_Handle, Int32)>
            >()
            .asFunction(),
    disableMemPattern:
        api.DisableMemPattern.cast<NativeFunction<_Status Function(_Handle)>>()
            .asFunction(),
    createSession:
        api.CreateSessionFromArray.cast<
              NativeFunction<
                _Status Function(
                  _Handle,
                  _Handle,
                  IntPtr,
                  _Handle,
                  Pointer<_Handle>,
                )
              >
            >()
            .asFunction(),
    releaseOptions:
        api.ReleaseSessionOptions.cast<NativeFunction<Void Function(_Handle)>>()
            .asFunction(),
  );
}
