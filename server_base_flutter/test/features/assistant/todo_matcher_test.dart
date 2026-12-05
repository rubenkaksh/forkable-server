import 'package:flutter_test/flutter_test.dart';
import 'package:server_base_client/server_base_client.dart';
import 'package:server_base_flutter/features/assistant/todo_matcher.dart';

Todo todo(int id, String title, {bool done = false}) => Todo(
  id: id,
  userId: 'u',
  title: title,
  isDone: done,
  createdAt: DateTime(2026),
);

List<int?> ids(TodoMatch m) => switch (m) {
  NoMatch() => [],
  SingleMatch(:final todo) => [todo.id],
  MultipleMatches(:final candidates) => [for (final t in candidates) t.id],
};

void main() {
  test('exact title beats a longer title containing it', () {
    final m = matchTodo('milk', [todo(1, 'Oat milk'), todo(2, 'Milk')]);
    expect(m, isA<SingleMatch>());
    expect(ids(m), [2]);
  });

  test('exact match ignores case and punctuation', () {
    expect(ids(matchTodo('MILK', [todo(1, 'Milk!')])), [1]);
  });

  test('partial words match a longer title', () {
    final m = matchTodo('dentist', [todo(1, 'Book dentist appointment')]);
    expect(ids(m), [1]);
  });

  test('word prefixes match', () {
    expect(ids(matchTodo('groc', [todo(1, 'Groceries')])), [1]);
  });

  test('filler words are ignored', () {
    expect(ids(matchTodo('the dentist thing', [todo(1, 'Dentist')])), [1]);
  });

  test('several partial matches are ambiguous', () {
    final m = matchTodo('call', [todo(1, 'Call mom'), todo(2, 'Call dad')]);
    expect(m, isA<MultipleMatches>());
    expect(ids(m), [1, 2]);
  });

  test('duplicate exact titles are ambiguous', () {
    final m = matchTodo('milk', [todo(1, 'Milk'), todo(2, 'milk')]);
    expect(m, isA<MultipleMatches>());
  });

  test('completed todos are never targets', () {
    final m = matchTodo('milk', [todo(1, 'Milk', done: true)]);
    expect(m, isA<NoMatch>());
  });

  test('no overlap is no match', () {
    expect(matchTodo('laundry', [todo(1, 'Milk')]), isA<NoMatch>());
  });

  test('empty or filler-only target is no match', () {
    expect(matchTodo('   ', [todo(1, 'Milk')]), isA<NoMatch>());
    expect(matchTodo('the thing', [todo(1, 'Milk')]), isA<NoMatch>());
  });

  test('non-ASCII titles match', () {
    expect(ids(matchTodo('café', [todo(1, 'Café au lait')])), [1]);
  });
}
