import 'dart:convert';

/// A command the on-device model proposes. Dart decides whether it runs.
sealed class TodoCommand {
  const TodoCommand();
}

final class AddTodo extends TodoCommand {
  const AddTodo(this.title);
  final String title;

  @override
  bool operator ==(Object other) => other is AddTodo && other.title == title;
  @override
  int get hashCode => Object.hash(AddTodo, title);
  @override
  String toString() => 'AddTodo($title)';
}

final class CompleteTodo extends TodoCommand {
  const CompleteTodo(this.target);

  /// Words naming the todo; resolved to a real todo by `matchTodo`.
  final String target;

  @override
  bool operator ==(Object other) =>
      other is CompleteTodo && other.target == target;
  @override
  int get hashCode => Object.hash(CompleteTodo, target);
  @override
  String toString() => 'CompleteTodo($target)';
}

final class ListTodos extends TodoCommand {
  const ListTodos();

  @override
  bool operator ==(Object other) => other is ListTodos;
  @override
  int get hashCode => (ListTodos).hashCode;
  @override
  String toString() => 'ListTodos()';
}

/// Tool schema handed to Needle. The example phrasings in the descriptions
/// lifted accuracy from ~9/15 to 14/15 in the 2026-09-24 spike; guarded by
/// `test/features/assistant/needle_engine_test.dart` (docs/adr/0001-*.md).
const todoToolsJson = r'''
[
  {
    "name": "add_todo",
    "description": "Add a task to the todo list. Use for anything the user needs, wants, or has to do: 'buy eggs', 'remind me to X', 'I need to X'.",
    "parameters": {
      "type": "object",
      "properties": {
        "title": {"type": "string", "description": "the task, e.g. 'buy eggs', 'call mom'"}
      },
      "required": ["title"]
    }
  },
  {
    "name": "complete_todo",
    "description": "Mark one existing task as done: 'done with X', 'finished X', 'tick off X', 'cross off X'.",
    "parameters": {
      "type": "object",
      "properties": {
        "target": {"type": "string", "description": "words naming the task"}
      },
      "required": ["target"]
    }
  },
  {
    "name": "list_todos",
    "description": "Show the todo list: 'what do I have to do', 'show my todos', 'list', 'what have I completed'.",
    "parameters": {"type": "object", "properties": {}}
  }
]
''';

/// Needle's reply, reduced to what the resolver needs.
class NeedleReply {
  const NeedleReply({
    required this.commands,
    required this.callCount,
    this.confidence,
  });

  /// Calls that mapped to a known tool with a non-blank argument.
  final List<TodoCommand> commands;

  /// Every call the model returned, including ones that did not map.
  final int callCount;

  /// Stored only: uncalibrated, never branch on it (ADR-0001).
  final double? confidence;
}

/// Parses Needle's output JSON; throws [FormatException] if [raw] is not a
/// JSON object.
NeedleReply parseNeedleReply(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Needle reply is not a JSON object');
  }
  final calls = decoded['function_calls'];
  final callList = calls is List ? calls : const [];
  final confidence = decoded['confidence'];
  return NeedleReply(
    commands: [for (final call in callList) ?_toCommand(call)],
    callCount: callList.length,
    confidence: confidence is num ? confidence.toDouble() : null,
  );
}

TodoCommand? _toCommand(Object? call) {
  if (call is! Map) return null;
  final arguments = call['arguments'] is Map ? call['arguments'] as Map : {};
  String? text(String key) {
    final value = arguments[key];
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  return switch (call['name']) {
    'add_todo' => switch (text('title')) {
      final title? => AddTodo(title),
      null => null,
    },
    'complete_todo' => switch (text('target')) {
      final target? => CompleteTodo(target),
      null => null,
    },
    'list_todos' => const ListTodos(),
    _ => null,
  };
}
