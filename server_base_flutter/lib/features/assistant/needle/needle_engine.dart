// The real engine needs dart:ffi, which web does not have; there the stub
// reports the on-device model as unavailable (ADR-0001).
export 'intent_model.dart';
export 'needle_engine_stub.dart'
    if (dart.library.ffi) 'needle_engine_ffi.dart';
