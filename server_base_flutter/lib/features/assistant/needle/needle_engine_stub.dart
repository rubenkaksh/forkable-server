import '../todo_commands.dart';
import 'intent_model.dart';

/// Stand-in used where dart:ffi does not exist (web). Same constructor as the
/// FFI engine so callers compile unchanged; every call reports the on-device
/// model as unavailable, which the resolver turns into NotUnderstood.
class NeedleEngine implements IntentModel {
  NeedleEngine({
    this.libraryPath,
    this.toolsJson = todoToolsJson,
    this.timeout = const Duration(seconds: 5),
  });

  final String? libraryPath;
  final String toolsJson;
  final Duration timeout;

  @override
  Future<String> complete(String input) async => throw const NeedleException(
    'on-device model unavailable on this platform',
  );
}
