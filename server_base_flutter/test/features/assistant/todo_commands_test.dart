import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:server_base_flutter/features/assistant/todo_commands.dart';

String reply(List<Map<String, Object?>> calls, {Object? confidence = 0.5}) =>
    jsonEncode({
      'type': 'call',
      'success': true,
      'function_calls': calls,
      'confidence': confidence,
    });

Map<String, Object?> call(
  String name, [
  Map<String, Object?> args = const {},
]) => {'name': name, 'arguments': args};

void main() {
  group('parseNeedleReply', () {
    test('maps add_todo', () {
      final r = parseNeedleReply(
        reply([
          call('add_todo', {'title': 'buy eggs'}),
        ]),
      );
      expect(r.commands, [const AddTodo('buy eggs')]);
      expect(r.callCount, 1);
    });

    test('maps complete_todo and list_todos', () {
      final r = parseNeedleReply(
        reply([
          call('complete_todo', {'target': 'milk'}),
          call('list_todos'),
        ]),
      );
      expect(r.commands, [const CompleteTodo('milk'), const ListTodos()]);
      expect(r.callCount, 2);
    });

    test('trims arguments', () {
      final r = parseNeedleReply(
        reply([
          call('add_todo', {'title': '  milk  '}),
        ]),
      );
      expect(r.commands, [const AddTodo('milk')]);
    });

    test('counts but drops unknown tools and blank or missing arguments', () {
      final r = parseNeedleReply(
        reply([
          call('get_weather', {'city': 'Lagos'}),
          call('add_todo', {'title': '   '}),
          call('complete_todo'),
        ]),
      );
      expect(r.commands, isEmpty);
      expect(r.callCount, 3);
    });

    test('empty or missing function_calls is zero calls', () {
      expect(parseNeedleReply(reply([])).callCount, 0);
      expect(parseNeedleReply('{"type":"call"}').callCount, 0);
    });

    test('reads confidence when numeric, null otherwise', () {
      expect(parseNeedleReply(reply([], confidence: 0.94)).confidence, 0.94);
      expect(parseNeedleReply(reply([], confidence: null)).confidence, isNull);
    });

    test('throws FormatException for non-object or invalid JSON', () {
      expect(() => parseNeedleReply('[]'), throwsFormatException);
      expect(() => parseNeedleReply('not json'), throwsFormatException);
    });
  });

  test('todoToolsJson declares exactly the three tools', () {
    final tools = jsonDecode(todoToolsJson) as List;
    expect(tools.map((t) => (t as Map)['name']), [
      'add_todo',
      'complete_todo',
      'list_todos',
    ]);
  });
}
