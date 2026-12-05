import 'package:flutter_test/flutter_test.dart';
import 'package:server_base_client/server_base_client.dart';
import 'package:server_base_flutter/features/assistant/command_resolver.dart';
import 'package:server_base_flutter/features/assistant/needle/needle_engine.dart';

import '../../support/fakes.dart';

Todo todo(int id, String title, {bool done = false}) => Todo(
  id: id,
  userId: 'u',
  title: title,
  isDone: done,
  createdAt: DateTime(2026),
);

CommandResolver replying(String json) =>
    CommandResolver(FakeIntentModel((_) => json));

void main() {
  test('empty and whitespace input never reach the model', () async {
    final model = FakeIntentModel(
      (_) => needleReply([needleCall('list_todos')]),
    );
    final resolver = CommandResolver(model);
    expect(await resolver.resolve('', []), isA<NotUnderstood>());
    expect(await resolver.resolve('   ', []), isA<NotUnderstood>());
    expect(model.inputs, isEmpty);
  });

  test('over-long input never reaches the model', () async {
    final model = FakeIntentModel((_) => needleReply([]));
    final outcome = await CommandResolver(
      model,
    ).resolve('a' * (maxInputLength + 1), []);
    expect(outcome, isA<NotUnderstood>());
    expect(model.inputs, isEmpty);
  });

  test('input is trimmed before the model sees it', () async {
    final model = FakeIntentModel(
      (_) => needleReply([
        needleCall('add_todo', {'title': 'x'}),
      ]),
    );
    await CommandResolver(model).resolve('  buy eggs  ', []);
    expect(model.inputs, ['buy eggs']);
  });

  test('add becomes RunAdd', () async {
    final outcome = await replying(
      needleReply([
        needleCall('add_todo', {'title': 'buy eggs'}),
      ]),
    ).resolve('buy eggs', []);
    expect(outcome, const RunAdd('buy eggs'));
  });

  test('list becomes RunList', () async {
    final outcome = await replying(
      needleReply([needleCall('list_todos')]),
    ).resolve('list', []);
    expect(outcome, const RunList());
  });

  test('complete with one match becomes RunComplete', () async {
    final milk = todo(1, 'Milk');
    final outcome = await replying(
      needleReply([
        needleCall('complete_todo', {'target': 'milk'}),
      ]),
    ).resolve('mark milk done', [milk, todo(2, 'Eggs')]);
    expect(outcome, RunComplete(milk));
  });

  test('complete with several matches asks which one', () async {
    final mom = todo(1, 'Call mom');
    final dad = todo(2, 'Call dad');
    final outcome = await replying(
      needleReply([
        needleCall('complete_todo', {'target': 'call'}),
      ]),
    ).resolve('done with call', [mom, dad]);
    expect(outcome, isA<AskBack>());
    expect((outcome as AskBack).options, [RunComplete(mom), RunComplete(dad)]);
  });

  test('complete with no match names the target', () async {
    final outcome = await replying(
      needleReply([
        needleCall('complete_todo', {'target': 'laundry'}),
      ]),
    ).resolve('done with laundry', [todo(1, 'Milk')]);
    expect(outcome, isA<NotUnderstood>());
    expect((outcome as NotUnderstood).message, contains('laundry'));
  });

  test('no call is not understood', () async {
    final outcome = await replying(
      needleReply([]),
    ).resolve("what's the weather", []);
    expect(outcome, isA<NotUnderstood>());
  });

  test(
    'multi-call reply asks back and offers only resolvable options',
    () async {
      // Verbatim spike output for "cross off call mom".
      final outcome = await replying(
        needleReply([
          needleCall('complete_todo', {'target': 'cross off'}),
          needleCall('add_todo', {'title': 'call mom'}),
        ]),
      ).resolve('cross off call mom', [todo(1, 'Call mom')]);
      expect(outcome, isA<AskBack>());
      expect((outcome as AskBack).options, [const RunAdd('call mom')]);
    },
  );

  test('a single unknown tool call is not understood', () async {
    final outcome = await replying(
      needleReply([
        needleCall('get_weather', {'city': 'Lagos'}),
      ]),
    ).resolve('weather in lagos', []);
    expect(outcome, isA<NotUnderstood>());
  });

  test('engine failure is not understood', () async {
    final resolver = CommandResolver(
      FakeIntentModel((_) => throw const NeedleException('unavailable')),
    );
    expect(await resolver.resolve('buy eggs', []), isA<NotUnderstood>());
  });

  test('unparseable reply is not understood', () async {
    expect(
      await replying('not json').resolve('buy eggs', []),
      isA<NotUnderstood>(),
    );
  });

  test('labels', () {
    expect(const RunAdd('milk').label, 'Add “milk”');
    expect(RunComplete(todo(1, 'Milk')).label, 'Complete “Milk”');
    expect(const RunList().label, 'Show todos');
  });
}
