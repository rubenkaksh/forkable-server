import 'dart:async';
import 'dart:convert';

import 'package:server_base_flutter/features/assistant/needle/needle_engine.dart';

/// Stands in for Needle: returns canned reply JSON and records inputs.
class FakeIntentModel implements IntentModel {
  FakeIntentModel(this._reply);

  final FutureOr<String> Function(String input) _reply;
  final inputs = <String>[];

  @override
  Future<String> complete(String input) async {
    inputs.add(input);
    return _reply(input);
  }
}

String needleReply(List<Map<String, Object?>> calls) => jsonEncode({
  'type': 'call',
  'success': true,
  'function_calls': calls,
  'confidence': 0.5,
});

Map<String, Object?> needleCall(
  String name, [
  Map<String, Object?> arguments = const {},
]) => {'name': name, 'arguments': arguments};
