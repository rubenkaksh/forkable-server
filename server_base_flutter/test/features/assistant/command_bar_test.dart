import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:server_base_client/server_base_client.dart';
import 'package:server_base_flutter/features/assistant/command_resolver.dart';
import 'package:server_base_flutter/screens/todos_screen.dart';

import '../../support/fakes.dart';

Todo todo(int id, String title) => Todo(
  id: id,
  userId: 'test-user',
  title: title,
  isDone: false,
  createdAt: DateTime(2026),
);

Future<FakeTodosRepository> pumpScreen(
  WidgetTester tester, {
  required String reply,
  List<Todo> todos = const [],
}) async {
  final repository = FakeTodosRepository([...todos]);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TodosScreen(
          repository: repository,
          resolver: CommandResolver(FakeIntentModel((_) => reply)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Future<void> submitCommand(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('commandField')), text);
  await tester.testTextInput.receiveAction(TextInputAction.send);
  await tester.pumpAndSettle();
}

bool isDone(WidgetTester tester, int id) =>
    tester.widget<CheckboxListTile>(find.byKey(Key('todo-$id'))).value!;

void main() {
  testWidgets('an add command creates the todo and confirms', (tester) async {
    await pumpScreen(
      tester,
      reply: needleReply([
        needleCall('add_todo', {'title': 'buy eggs'}),
      ]),
    );

    await submitCommand(tester, 'buy eggs');

    expect(find.text('buy eggs'), findsOneWidget);
    expect(find.text('Added “buy eggs”'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const Key('commandField')),
    );
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('a complete command with one match completes it', (tester) async {
    await pumpScreen(
      tester,
      todos: [todo(1, 'Buy milk')],
      reply: needleReply([
        needleCall('complete_todo', {'target': 'milk'}),
      ]),
    );

    await submitCommand(tester, 'mark milk done');

    expect(isDone(tester, 1), isTrue);
    expect(find.text('Completed “Buy milk”'), findsOneWidget);
  });

  testWidgets('an ambiguous command asks back and runs the picked option', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      todos: [todo(1, 'Call mom'), todo(2, 'Call dad')],
      reply: needleReply([
        needleCall('complete_todo', {'target': 'call'}),
      ]),
    );

    await submitCommand(tester, 'done with call');

    expect(find.text('Which one?'), findsOneWidget);
    expect(find.text('Complete “Call mom”'), findsOneWidget);
    expect(find.text('Complete “Call dad”'), findsOneWidget);
    expect(isDone(tester, 1), isFalse);

    await tester.tap(find.byKey(const Key('askBackOption-0')));
    await tester.pumpAndSettle();

    expect(isDone(tester, 1), isTrue);
    expect(isDone(tester, 2), isFalse);
    expect(find.text('Which one?'), findsNothing);
  });

  testWidgets('cancel dismisses the ask-back without acting', (tester) async {
    await pumpScreen(
      tester,
      todos: [todo(1, 'Call mom'), todo(2, 'Call dad')],
      reply: needleReply([
        needleCall('complete_todo', {'target': 'call'}),
      ]),
    );

    await submitCommand(tester, 'done with call');
    await tester.tap(find.byKey(const Key('askBackCancel')));
    await tester.pumpAndSettle();

    expect(find.text('Which one?'), findsNothing);
    expect(isDone(tester, 1), isFalse);
    expect(isDone(tester, 2), isFalse);
  });

  testWidgets('not understood shows a message and keeps the text', (
    tester,
  ) async {
    await pumpScreen(tester, reply: needleReply([]));

    await submitCommand(tester, "what's the weather");

    expect(find.text("Sorry, I didn't understand that."), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const Key('commandField')),
    );
    expect(field.controller!.text, "what's the weather");
  });
}
