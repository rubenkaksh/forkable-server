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
