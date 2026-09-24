import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../todo_commands.dart';
import 'needle_bindings.dart';

/// Turns free text into Needle's raw reply JSON. The resolver depends on
/// this rather than on FFI, so tests use a fake and an engine swap touches
/// one class.
abstract interface class IntentModel {
  Future<String> complete(String input);
}

class NeedleException implements Exception {
  const NeedleException(this.message);
  final String message;

  @override
  String toString() => 'NeedleException: $message';
}

/// Runs Needle 2 in a background isolate. The C API owns one process-global
/// conversation, so calls are serialized and each one resets it first.
class NeedleEngine implements IntentModel {
  NeedleEngine({
    this.libraryPath,
    this.toolsJson = todoToolsJson,
    this.timeout = const Duration(seconds: 5),
  });

  /// Null in the app (statically linked into the Runner); a host dylib path
  /// in tests.
  final String? libraryPath;
  final String toolsJson;
  final Duration timeout;

  Future<void> _queue = Future.value();

  @override
  Future<String> complete(String input) {
    // Locals only: handed to the top-level runner so the closure sent to
    // the isolate never captures `this` (a NeedleEngine holds Futures,
    // which are unsendable across isolates).
    final path = libraryPath;
    final tools = toolsJson;
    final run = _queue.then((_) => _runInIsolate(path, tools, input));
    _queue = run.then((_) {}, onError: (_) {});
    return run.timeout(
      timeout,
      onTimeout: () =>
          throw NeedleException('timed out after ${timeout.inMilliseconds} ms'),
    );
  }
}

/// Top-level so the closure passed to [Isolate.run] captures only [path],
/// [tools] and [input] — never `this`.
Future<String> _runInIsolate(String? path, String tools, String input) =>
    Isolate.run(() => _completeSync(path, tools, input));

const _maxNewTokens = 256;
const _outCapacity = 16384;

String _completeSync(String? libraryPath, String toolsJson, String input) {
  final NeedleBindings bindings;
  try {
    bindings = NeedleBindings(
      libraryPath == null
          ? DynamicLibrary.process()
          : DynamicLibrary.open(libraryPath),
    );
  } on Object catch (e) {
    throw NeedleException('on-device model unavailable: $e');
  }

  final tools = toolsJson.toNativeUtf8();
  final text = input.toNativeUtf8();
  final out = calloc<Uint8>(_outCapacity);
  try {
    bindings.reset();
    final initResult = bindings.init(nullptr, tools, nullptr);
    if (initResult < 0) {
      throw NeedleException('needle_init failed ($initResult)');
    }
    final generated = bindings.complete(text, _maxNewTokens, out, _outCapacity);
    if (generated < 0) {
      throw NeedleException('needle_complete failed ($generated)');
    }
    return out.cast<Utf8>().toDartString();
  } finally {
    calloc.free(tools);
    calloc.free(text);
    calloc.free(out);
  }
}
