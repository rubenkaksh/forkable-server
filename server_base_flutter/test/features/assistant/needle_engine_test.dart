@Tags(['needle'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:server_base_flutter/features/assistant/needle/needle_engine.dart';
import 'package:server_base_flutter/features/assistant/todo_commands.dart';

const _dylib = 'native/needle/host/libneedle.dylib';
final Object _skip = File(_dylib).existsSync()
    ? false
    : 'run tool/fetch_needle.sh first';

/// Spike baseline (2026-09-24): 14/15. null = the model should make no call.
const _cases = <(String, TodoCommand?)>[
  ('add milk to my list', AddTodo('milk')),
  ('remind me to call mom', AddTodo('call mom')),
  ('buy eggs', AddTodo('buy eggs')),
  ('i finished the dentist thing', CompleteTodo('dentist')),
  ('mark milk done', CompleteTodo('milk')),
  ('done with laundry', CompleteTodo('laundry')),
  ('what do I still have to do', ListTodos()),
  ('show everything', ListTodos()),
  ('what have I completed', ListTodos()),
  ('milk', AddTodo('milk')),
  ('tick off groceries', CompleteTodo('groceries')),
  ('I need to renew my passport before march', AddTodo('renew passport')),
  ('cross off call mom', CompleteTodo('call mom')),
  ('list', ListTodos()),
  ("what's the weather", null),
];

String _key(TodoCommand c) => switch (c) {
  AddTodo(:final title) => 'add:${title.toLowerCase()}',
  CompleteTodo(:final target) => 'complete:${target.toLowerCase()}',
  ListTodos() => 'list',
};

void main() {
  test('resolves a simple add through the real engine', () async {
    final engine = NeedleEngine(libraryPath: _dylib);
    final reply = parseNeedleReply(await engine.complete('buy eggs'));
    expect(reply.commands, [const AddTodo('buy eggs')]);
  }, skip: _skip);

  test(
    'concurrent calls are serialized and each gets its own answer',
    () async {
      final engine = NeedleEngine(libraryPath: _dylib);
      final replies = await Future.wait([
        engine.complete('buy eggs'),
        engine.complete('tick off groceries'),
      ]);
      expect(parseNeedleReply(replies[0]).commands, [
        const AddTodo('buy eggs'),
      ]);
      expect(parseNeedleReply(replies[1]).commands, [
        const CompleteTodo('groceries'),
      ]);
    },
    skip: _skip,
  );

  test('eval: tool schema keeps the 14/15 spike baseline', () async {
    final engine = NeedleEngine(libraryPath: _dylib);
    final misses = <String>[];
    for (final (input, expected) in _cases) {
      final reply = parseNeedleReply(await engine.complete(input));
      final ok = expected == null
          ? reply.callCount == 0
          : reply.callCount == 1 &&
                reply.commands.length == 1 &&
                _key(reply.commands.single) == _key(expected);
      if (!ok) misses.add(input);
    }
    expect(misses.length, lessThanOrEqualTo(1), reason: 'misses: $misses');
  }, skip: _skip);

  test('a missing library surfaces as NeedleException', () async {
    final engine = NeedleEngine(libraryPath: '/nonexistent/libneedle.dylib');
    await expectLater(
      engine.complete('buy eggs'),
      throwsA(isA<NeedleException>()),
    );
  });
}
