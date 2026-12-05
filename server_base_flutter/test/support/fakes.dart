import 'dart:async';
import 'dart:convert';

import 'package:server_base_client/server_base_client.dart';
import 'package:server_base_flutter/features/assistant/needle/needle_engine.dart';
import 'package:server_base_flutter/features/todos/todos_repository.dart';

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

/// In-memory fake standing in for the real network-backed [TodosRepository]
/// (no server/auth needed to exercise the screen).
class FakeTodosRepository implements TodosRepository {
  final List<Todo> _todos;
  var _nextId = 1;

  FakeTodosRepository([List<Todo>? initialTodos]) : _todos = initialTodos ?? [];

  @override
  Future<Todo> create(String title) async {
    final todo = Todo(
      id: _nextId++,
      userId: 'test-user',
      title: title,
      isDone: false,
      createdAt: DateTime(2026),
    );
    _todos.insert(0, todo);
    return todo;
  }

  @override
  Future<List<Todo>> list() async => List.unmodifiable(_todos);

  @override
  Future<Todo> complete(int todoId) async {
    final todo = _todos.firstWhere((t) => t.id == todoId);
    todo.isDone = true;
    return todo;
  }
}
