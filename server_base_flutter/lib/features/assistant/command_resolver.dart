import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:server_base_client/server_base_client.dart';

import 'needle/needle_engine.dart';
import 'todo_commands.dart';
import 'todo_matcher.dart';

sealed class CommandOutcome {
  const CommandOutcome();
}

/// A command ready to run: every todo reference is resolved to a [Todo].
sealed class RunCommand extends CommandOutcome {
  const RunCommand();

  /// Short text for a choice chip.
  String get label;
}

final class RunAdd extends RunCommand {
  const RunAdd(this.title);
  final String title;

  @override
  String get label => 'Add \u201c$title\u201d';
  @override
  bool operator ==(Object other) => other is RunAdd && other.title == title;
  @override
  int get hashCode => Object.hash(RunAdd, title);
}

final class RunComplete extends RunCommand {
  const RunComplete(this.todo);
  final Todo todo;

  @override
  String get label => 'Complete \u201c${todo.title}\u201d';
  @override
  bool operator ==(Object other) =>
      other is RunComplete && other.todo.id == todo.id;
  @override
  int get hashCode => Object.hash(RunComplete, todo.id);
}

final class RunList extends RunCommand {
  const RunList();

  @override
  String get label => 'Show todos';
  @override
  bool operator ==(Object other) => other is RunList;
  @override
  int get hashCode => (RunList).hashCode;
}

/// Ambiguous: never act on a guess, let the user pick.
final class AskBack extends CommandOutcome {
  const AskBack(this.question, this.options);
  final String question;
  final List<RunCommand> options;
}

final class NotUnderstood extends CommandOutcome {
  const NotUnderstood(this.message);
  final String message;
}

const int maxInputLength = 280;

const _notUnderstood = NotUnderstood("Sorry, I didn't understand that.");

/// Turns free text into a [CommandOutcome] via the on-device model.
class CommandResolver {
  CommandResolver(this.model);

  final IntentModel model;

  Future<CommandOutcome> resolve(String input, List<Todo> todos) async {
    final text = input.trim();
    // Needle invents a list_todos call for empty input (spike 2026-09-24).
    if (text.isEmpty) return const NotUnderstood('Type what you want to do.');
    if (text.length > maxInputLength) {
      return const NotUnderstood('That is too long. Try a shorter command.');
    }

    final NeedleReply reply;
    try {
      reply = parseNeedleReply(await model.complete(text));
    } on Object {
      return kIsWeb
          ? const NotUnderstood(
              'The on-device model only runs in the macOS and iOS apps.',
            )
          : const NotUnderstood("The on-device model couldn't process that.");
    }

    if (reply.callCount == 0) return _notUnderstood;
    if (reply.callCount == 1 && reply.commands.length == 1) {
      return _single(reply.commands.single, todos);
    }

    final options = <RunCommand>[];
    for (final command in reply.commands) {
      for (final option in _options(command, todos)) {
        if (!options.contains(option)) options.add(option);
      }
    }
    return options.isEmpty
        ? _notUnderstood
        : AskBack('Did you mean\u2026', options);
  }

  CommandOutcome _single(TodoCommand command, List<Todo> todos) =>
      switch (command) {
        AddTodo(:final title) => RunAdd(title),
        ListTodos() => const RunList(),
        CompleteTodo(:final target) => switch (matchTodo(target, todos)) {
          SingleMatch(:final todo) => RunComplete(todo),
          MultipleMatches(:final candidates) => AskBack(
            'Which one?',
            [for (final t in candidates) RunComplete(t)],
          ),
          NoMatch() => NotUnderstood(
            'No open todo matches \u201c$target\u201d.',
          ),
        },
      };

  List<RunCommand> _options(TodoCommand command, List<Todo> todos) =>
      switch (command) {
        AddTodo(:final title) => [RunAdd(title)],
        ListTodos() => const [RunList()],
        CompleteTodo(:final target) => switch (matchTodo(target, todos)) {
          SingleMatch(:final todo) => [RunComplete(todo)],
          MultipleMatches(:final candidates) => [
            for (final t in candidates) RunComplete(t),
          ],
          NoMatch() => const [],
        },
      };
}
