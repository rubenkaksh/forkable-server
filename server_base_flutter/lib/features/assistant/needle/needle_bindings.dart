import 'dart:ffi';

import 'package:ffi/ffi.dart';

typedef _InitC = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);
typedef NeedleInitFn =
    int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);
typedef _CompleteC =
    Int32 Function(Pointer<Utf8>, Int32, Pointer<Uint8>, Int32);
typedef NeedleCompleteFn =
    int Function(Pointer<Utf8>, int, Pointer<Uint8>, int);
typedef _ResetC = Void Function();
typedef NeedleResetFn = void Function();

/// Raw bindings to the Needle 2 C API (`native/needle/needle.h`).
///
/// Status returns are negative on failure; positive values are normal
/// (`init` returns cached prefix tokens, `complete` generated tokens).
class NeedleBindings {
  NeedleBindings(DynamicLibrary lib)
    : init = lib.lookupFunction<_InitC, NeedleInitFn>('needle_init'),
      complete = lib.lookupFunction<_CompleteC, NeedleCompleteFn>(
        'needle_complete',
      ),
      reset = lib.lookupFunction<_ResetC, NeedleResetFn>('needle_reset');

  /// The app build links Needle statically (see `*/Needle.xcconfig`), so the
  /// symbols live in the running process. Tests pass a host dylib instead.
  factory NeedleBindings.process() => NeedleBindings(DynamicLibrary.process());

  final NeedleInitFn init;
  final NeedleCompleteFn complete;
  final NeedleResetFn reset;
}
