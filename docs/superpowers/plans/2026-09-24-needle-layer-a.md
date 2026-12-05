# Needle Layer A (on-device command bar) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

> **Code status:** Task 3's FFI/isolate code was executed during the 2026-09-24 spike and behaves as written. **The code in Tasks 2, 4, 5 and 6 is an unverified draft: verify it, do not transcribe it.** Run every test and fix the draft if it is wrong. The tests encode the required behaviour; the implementation sketches do not.

**Goal:** A chat-style command bar at the bottom of the todos screen. Free text is resolved on-device by Needle 2 into add / complete / list, then run, asked back, or rejected.

**Architecture:** `NeedleEngine` (FFI, background isolate, serialized) implements `IntentModel` and returns Needle's raw JSON. `parseNeedleReply` maps it to `TodoCommand`s. `CommandResolver` combines that with `matchTodo` (fuzzy name→todo) into a `CommandOutcome`: `RunCommand` / `AskBack` / `NotUnderstood`. `CommandBar` renders the outcome, and `TodosScreen` executes `RunCommand`s through the existing `TodosRepository`.

**Tech Stack:** Flutter 3.47 / Dart 3.12, `dart:ffi` + `package:ffi`, Needle 2 static libs (HF rev `32e9e3a`), `flutter_test`.

**Spec:** `docs/adr/0001-on-device-command-resolution-with-needle2-ffi.md` + decision log `learn/slm-decisions.md`.

## Global Constraints

- All work is in `server_base_flutter/`. Never edit `server_base_client/` or server generated code. No server changes in this plan.
- Vocabulary is exactly three tools: `add_todo(title)`, `complete_todo(target)`, `list_todos()`. No new server endpoints.
- Needle's `confidence` must never drive a branch (uncalibrated, per ADR-0001). It may only be stored.
- Never act on a guess: more than one call, or more than one matching todo, means `AskBack`, never "run the first".
- Empty or whitespace input must not reach the model (Needle invents a `list_todos` call for it).
- No retry on engine failure or timeout: fail fast to `NotUnderstood`.
- Existing tests in `test/screens/todos_screen_test.dart` must keep passing unchanged in behaviour.
- Before running the real-engine tests: `server_base_flutter/tool/fetch_needle.sh` (idempotent).
- Commands: run from `server_base_flutter/`: `rtk test flutter test <path>`; lint with `flutter analyze` and `dart format lib test`.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Empty or whitespace input** must return `NotUnderstood` without calling the model. Pinned in Task 5.
2. **A multi-call reply** (verbatim spike case "cross off call mom") must ask back, and only offer options that resolve. Pinned in Task 5.
3. **Completed todos** must never be match targets, so "done with milk" can't re-complete a done todo. Pinned in Task 4.
4. **Non-ASCII titles** ("Café au lait") must still match. The normaliser must keep Unicode letters. Pinned in Task 4.
5. **Engine unavailable** (missing lib, Intel Mac, symbol lookup failure) must become `NeedleException` → `NotUnderstood`, and the screen must still build with no FFI touched until the first command. Pinned in Tasks 3 and 5, and by the existing screen tests staying green in Task 6.

---

### Task 1: Static linking + raw FFI bindings — DONE (commit `70b391c`, controller spike)

Produces `lib/features/assistant/needle/needle_bindings.dart`:
`NeedleBindings(DynamicLibrary lib)`, `NeedleBindings.process()`, fields
`NeedleInitFn init` (`int Function(Pointer<Utf8> system, Pointer<Utf8> toolsJson, Pointer<Utf8> indexPath)`),
`NeedleCompleteFn complete` (`int Function(Pointer<Utf8> input, int maxNewTokens, Pointer<Uint8> out, int outCapacity)`),
`NeedleResetFn reset` (`void Function()`). Negative return = failure.
Host dylib for tests: `native/needle/host/libneedle.dylib` (built by `tool/fetch_needle.sh`).

---

### Task 2: Command types, tool schema, reply parser

**Files:**
- Create: `server_base_flutter/lib/features/assistant/todo_commands.dart`
- Test: `server_base_flutter/test/features/assistant/todo_commands_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `sealed class TodoCommand`; `AddTodo(String title)`, `CompleteTodo(String target)`, `ListTodos()` (all `const`, value equality); `const String todoToolsJson`; `class NeedleReply { List<TodoCommand> commands; int callCount; double? confidence; }`; `NeedleReply parseNeedleReply(String raw)` (throws `FormatException` for non-object/invalid JSON).

- [ ] **Step 1: Write the failing tests**

```dart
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

Map<String, Object?> call(String name, [Map<String, Object?> args = const {}]) =>
    {'name': name, 'arguments': args};

void main() {
  group('parseNeedleReply', () {
    test('maps add_todo', () {
      final r = parseNeedleReply(reply([call('add_todo', {'title': 'buy eggs'})]));
      expect(r.commands, [const AddTodo('buy eggs')]);
      expect(r.callCount, 1);
    });

    test('maps complete_todo and list_todos', () {
      final r = parseNeedleReply(reply([
        call('complete_todo', {'target': 'milk'}),
        call('list_todos'),
      ]));
      expect(r.commands, [const CompleteTodo('milk'), const ListTodos()]);
      expect(r.callCount, 2);
    });

    test('trims arguments', () {
      final r = parseNeedleReply(reply([call('add_todo', {'title': '  milk  '})]));
      expect(r.commands, [const AddTodo('milk')]);
    });

    test('counts but drops unknown tools and blank or missing arguments', () {
      final r = parseNeedleReply(reply([
        call('get_weather', {'city': 'Lagos'}),
        call('add_todo', {'title': '   '}),
        call('complete_todo'),
      ]));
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
    expect(tools.map((t) => (t as Map)['name']),
        ['add_todo', 'complete_todo', 'list_todos']);
  });
}
```

- [ ] **Step 2: Run to verify it fails.** `rtk test flutter test test/features/assistant/todo_commands_test.dart` should fail with a compile error because `todo_commands.dart` doesn't exist yet.

- [ ] **Step 3: Implement.** Draft below. `todoToolsJson` must be **byte-for-byte this schema**; it scored 14/15 in the spike (`learn/needle-tools-baseline.json`).

```dart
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
    commands: [
      for (final call in callList)
        if (_toCommand(call) case final command?) command,
    ],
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
```

- [ ] **Step 4: Run to verify it passes.** Run the same command; all tests should pass.
- [ ] **Step 5: Lint + commit.** Run `dart format lib test && flutter analyze` (no issues), then:

```bash
git add server_base_flutter/lib/features/assistant/todo_commands.dart server_base_flutter/test/features/assistant/todo_commands_test.dart
git commit -m "feat: Needle todo tool schema and reply parser"
```

---

### Task 3: NeedleEngine (FFI in a background isolate) + real-engine eval

**Files:**
- Create: `server_base_flutter/lib/features/assistant/needle/needle_engine.dart`
- Create: `server_base_flutter/dart_test.yaml`
- Test: `server_base_flutter/test/features/assistant/needle_engine_test.dart`

**Interfaces:**
- Consumes: `NeedleBindings` (Task 1), `todoToolsJson`, `parseNeedleReply`, `AddTodo`/`CompleteTodo`/`ListTodos` (Task 2).
- Produces: `abstract interface class IntentModel { Future<String> complete(String input); }`; `class NeedleException implements Exception { final String message; }`; `class NeedleEngine implements IntentModel { NeedleEngine({String? libraryPath, String toolsJson = todoToolsJson, Duration timeout = const Duration(seconds: 5)}); }`. The constructor must not touch FFI; FFI is only used inside `complete`.

Critical detail: the `Isolate.run` closure may capture **only local `String?`/`String` variables**, never `this`. `NeedleEngine` holds a `Future`, which cannot be sent to an isolate.

- [ ] **Step 1: Write the failing tests**

`dart_test.yaml`:
```yaml
tags:
  needle:
    timeout: 2x
```

`test/features/assistant/needle_engine_test.dart`:
```dart
@Tags(['needle'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:server_base_flutter/features/assistant/needle/needle_engine.dart';
import 'package:server_base_flutter/features/assistant/todo_commands.dart';

const _dylib = 'native/needle/host/libneedle.dylib';
final Object _skip =
    File(_dylib).existsSync() ? false : 'run tool/fetch_needle.sh first';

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

  test('concurrent calls are serialized and each gets its own answer',
      () async {
    final engine = NeedleEngine(libraryPath: _dylib);
    final replies = await Future.wait([
      engine.complete('buy eggs'),
      engine.complete('tick off groceries'),
    ]);
    expect(parseNeedleReply(replies[0]).commands, [const AddTodo('buy eggs')]);
    expect(parseNeedleReply(replies[1]).commands,
        [const CompleteTodo('groceries')]);
  }, skip: _skip);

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
        engine.complete('buy eggs'), throwsA(isA<NeedleException>()));
  });
}
```

- [ ] **Step 2: Run to verify it fails.** First run `tool/fetch_needle.sh`, then `rtk test flutter test test/features/assistant/needle_engine_test.dart`. It should fail with a compile error because `needle_engine.dart` doesn't exist yet.

- [ ] **Step 3: Implement.** The FFI body below was executed in the spike (reset → init → complete per call gives deterministic, CLI-identical output).

```dart
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../todo_commands.dart';
import 'needle_bindings.dart';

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

/// Runs Needle 2 in a background isolate. The C API owns one process-global
/// conversation, so calls are serialized and each one resets it first.
class NeedleEngine implements IntentModel {
  NeedleEngine({
    this.libraryPath,
    this.toolsJson = todoToolsJson,
    this.timeout = const Duration(seconds: 5),
  });

  /// Null in the app (statically linked into the Runner); a host dylib path
  /// in tests.
  final String? libraryPath;
  final String toolsJson;
  final Duration timeout;

  Future<void> _queue = Future.value();

  @override
  Future<String> complete(String input) {
    // Locals only: the isolate closure must not capture `this`.
    final path = libraryPath;
    final tools = toolsJson;
    final run = _queue.then(
      (_) => Isolate.run(() => _completeSync(path, tools, input)),
    );
    _queue = run.then((_) {}, onError: (_) {});
    return run.timeout(
      timeout,
      onTimeout: () =>
          throw NeedleException('timed out after ${timeout.inMilliseconds} ms'),
    );
  }
}

const _maxNewTokens = 256;
const _outCapacity = 16384;

String _completeSync(String? libraryPath, String toolsJson, String input) {
  final NeedleBindings bindings;
  try {
    bindings = NeedleBindings(
      libraryPath == null
          ? DynamicLibrary.process()
          : DynamicLibrary.open(libraryPath),
    );
  } on Object catch (e) {
    throw NeedleException('on-device model unavailable: $e');
  }

  final tools = toolsJson.toNativeUtf8();
  final text = input.toNativeUtf8();
  final out = calloc<Uint8>(_outCapacity);
  try {
    bindings.reset();
    final initResult = bindings.init(nullptr, tools, nullptr);
    if (initResult < 0) throw NeedleException('needle_init failed ($initResult)');
    final generated = bindings.complete(text, _maxNewTokens, out, _outCapacity);
    if (generated < 0) {
      throw NeedleException('needle_complete failed ($generated)');
    }
    return out.cast<Utf8>().toDartString();
  } finally {
    calloc.free(tools);
    calloc.free(text);
    calloc.free(out);
  }
}
```

- [ ] **Step 4: Run to verify it passes.** Run the same command; all 4 tests should pass. If `flutter test` cannot load the dylib, stop and report the error. Do not weaken or skip the tests.
- [ ] **Step 5: Lint + commit.** Run `dart format lib test && flutter analyze`, then:

```bash
git add server_base_flutter/lib/features/assistant/needle/needle_engine.dart server_base_flutter/dart_test.yaml server_base_flutter/test/features/assistant/needle_engine_test.dart
git commit -m "feat: NeedleEngine runs Needle 2 over FFI in a background isolate"
```

---

### Task 4: Fuzzy todo matcher

**Files:**
- Create: `server_base_flutter/lib/features/assistant/todo_matcher.dart`
- Test: `server_base_flutter/test/features/assistant/todo_matcher_test.dart`

**Interfaces:**
- Consumes: `Todo` from `package:server_base_client/server_base_client.dart` (fields `int? id`, `String userId`, `String title`, `bool isDone`, `DateTime createdAt`).
- Produces: `sealed class TodoMatch`; `NoMatch()`, `SingleMatch(Todo todo)`, `MultipleMatches(List<Todo> candidates)`; `TodoMatch matchTodo(String target, List<Todo> todos)`.

Rules: only open (`!isDone`) todos are considered. A normalized exact title match wins (one → single, several → multiple). Otherwise every non-filler target word must be a prefix of some title word. Normalization lowercases, turns every non-letter/non-digit (Unicode-aware) into a space, and collapses whitespace.

- [ ] **Step 1: Write the failing tests**

```dart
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
```

- [ ] **Step 2: Run to verify it fails.** `rtk test flutter test test/features/assistant/todo_matcher_test.dart` should fail with a compile error.

- [ ] **Step 3: Implement (draft)**

```dart
import 'package:server_base_client/server_base_client.dart';

sealed class TodoMatch {
  const TodoMatch();
}

final class NoMatch extends TodoMatch {
  const NoMatch();
}

final class SingleMatch extends TodoMatch {
  const SingleMatch(this.todo);
  final Todo todo;
}

final class MultipleMatches extends TodoMatch {
  const MultipleMatches(this.candidates);
  final List<Todo> candidates;
}

const _fillerWords = {'the', 'a', 'an', 'my', 'to', 'thing', 'todo', 'task', 'item'};

final _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Finds which open todo [target] names. An exact (normalized) title wins;
/// otherwise every non-filler target word must prefix some title word.
TodoMatch matchTodo(String target, List<Todo> todos) {
  final open = [for (final t in todos) if (!t.isDone) t];
  final wanted = _normalize(target);
  if (wanted.isEmpty) return const NoMatch();

  final exact = [for (final t in open) if (_normalize(t.title) == wanted) t];
  if (exact.isNotEmpty) return _fromHits(exact);

  final words = [for (final w in wanted.split(' ')) if (!_fillerWords.contains(w)) w];
  if (words.isEmpty) return const NoMatch();

  return _fromHits([
    for (final t in open)
      if (words.every((w) => _normalize(t.title).split(' ').any((tw) => tw.startsWith(w)))) t,
  ]);
}

TodoMatch _fromHits(List<Todo> hits) => switch (hits.length) {
      0 => const NoMatch(),
      1 => SingleMatch(hits.single),
      _ => MultipleMatches(hits),
    };

String _normalize(String s) => s.toLowerCase().replaceAll(_nonWord, ' ').trim();
```

- [ ] **Step 4: Run to verify it passes.** Run the same command; all tests should pass.
- [ ] **Step 5: Lint + commit.** Run `dart format lib test && flutter analyze`, then:

```bash
git add server_base_flutter/lib/features/assistant/todo_matcher.dart server_base_flutter/test/features/assistant/todo_matcher_test.dart
git commit -m "feat: fuzzy matcher resolves command targets to open todos"
```

---

### Task 5: CommandResolver + shared test fakes

**Files:**
- Create: `server_base_flutter/lib/features/assistant/command_resolver.dart`
- Create: `server_base_flutter/test/support/fakes.dart`
- Test: `server_base_flutter/test/features/assistant/command_resolver_test.dart`

**Interfaces:**
- Consumes: `IntentModel`, `NeedleException` (Task 3); `parseNeedleReply`, `TodoCommand` types (Task 2); `matchTodo`, `TodoMatch` types (Task 4).
- Produces: `sealed class CommandOutcome`; `sealed class RunCommand extends CommandOutcome { String get label; }` with `RunAdd(String title)` (label `Add “title”`), `RunComplete(Todo todo)` (label `Complete “title”`, equality by `todo.id`), `RunList()` (label `Show todos`); `AskBack(String question, List<RunCommand> options)`; `NotUnderstood(String message)`; `const int maxInputLength = 280`; `class CommandResolver { CommandResolver(IntentModel model); Future<CommandOutcome> resolve(String input, List<Todo> todos); }`. Test support: `FakeIntentModel`, `needleReply(...)`, `needleCall(...)`, `FakeTodosRepository` (moved in Task 6).

Resolution rules:
1. Trim the input. If it's empty → `NotUnderstood('Type what you want to do.')`. If it's over `maxInputLength` → `NotUnderstood('That is too long. Try a shorter command.')`. In both cases the model is **not called**.
2. The model throws anything, or the reply fails to parse → `NotUnderstood("The on-device model couldn't process that.")`.
3. `callCount == 0` → `NotUnderstood("Sorry, I didn't understand that.")`.
4. `callCount == 1` and exactly one mapped command: Add → `RunAdd`; List → `RunList`; Complete → single match `RunComplete`, multiple → `AskBack('Which one?', candidates as RunComplete)`, none → `NotUnderstood('No open todo matches “<target>”.')`.
5. Otherwise (multiple calls, or unmapped calls): build options from every mapped command (Complete expands to all its matches; no match contributes nothing), de-duplicated in order. No options → `NotUnderstood("Sorry, I didn't understand that.")`; otherwise → `AskBack('Did you mean…', options)`.

- [ ] **Step 1: Write the fakes and the failing tests**

`test/support/fakes.dart`:
```dart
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
]) =>
    {'name': name, 'arguments': arguments};
```

`test/features/assistant/command_resolver_test.dart`:
```dart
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
    final model = FakeIntentModel((_) => needleReply([needleCall('list_todos')]));
    final resolver = CommandResolver(model);
    expect(await resolver.resolve('', []), isA<NotUnderstood>());
    expect(await resolver.resolve('   ', []), isA<NotUnderstood>());
    expect(model.inputs, isEmpty);
  });

  test('over-long input never reaches the model', () async {
    final model = FakeIntentModel((_) => needleReply([]));
    final outcome =
        await CommandResolver(model).resolve('a' * (maxInputLength + 1), []);
    expect(outcome, isA<NotUnderstood>());
    expect(model.inputs, isEmpty);
  });

  test('input is trimmed before the model sees it', () async {
    final model = FakeIntentModel(
        (_) => needleReply([needleCall('add_todo', {'title': 'x'})]));
    await CommandResolver(model).resolve('  buy eggs  ', []);
    expect(model.inputs, ['buy eggs']);
  });

  test('add becomes RunAdd', () async {
    final outcome = await replying(
      needleReply([needleCall('add_todo', {'title': 'buy eggs'})]),
    ).resolve('buy eggs', []);
    expect(outcome, const RunAdd('buy eggs'));
  });

  test('list becomes RunList', () async {
    final outcome =
        await replying(needleReply([needleCall('list_todos')])).resolve('list', []);
    expect(outcome, const RunList());
  });

  test('complete with one match becomes RunComplete', () async {
    final milk = todo(1, 'Milk');
    final outcome = await replying(
      needleReply([needleCall('complete_todo', {'target': 'milk'})]),
    ).resolve('mark milk done', [milk, todo(2, 'Eggs')]);
    expect(outcome, RunComplete(milk));
  });

  test('complete with several matches asks which one', () async {
    final mom = todo(1, 'Call mom');
    final dad = todo(2, 'Call dad');
    final outcome = await replying(
      needleReply([needleCall('complete_todo', {'target': 'call'})]),
    ).resolve('done with call', [mom, dad]);
    expect(outcome, isA<AskBack>());
    expect((outcome as AskBack).options, [RunComplete(mom), RunComplete(dad)]);
  });

  test('complete with no match names the target', () async {
    final outcome = await replying(
      needleReply([needleCall('complete_todo', {'target': 'laundry'})]),
    ).resolve('done with laundry', [todo(1, 'Milk')]);
    expect(outcome, isA<NotUnderstood>());
    expect((outcome as NotUnderstood).message, contains('laundry'));
  });

  test('no call is not understood', () async {
    final outcome =
        await replying(needleReply([])).resolve("what's the weather", []);
    expect(outcome, isA<NotUnderstood>());
  });

  test('multi-call reply asks back and offers only resolvable options',
      () async {
    // Verbatim spike output for "cross off call mom".
    final outcome = await replying(needleReply([
      needleCall('complete_todo', {'target': 'cross off'}),
      needleCall('add_todo', {'title': 'call mom'}),
    ])).resolve('cross off call mom', [todo(1, 'Call mom')]);
    expect(outcome, isA<AskBack>());
    expect((outcome as AskBack).options, [const RunAdd('call mom')]);
  });

  test('a single unknown tool call is not understood', () async {
    final outcome = await replying(
      needleReply([needleCall('get_weather', {'city': 'Lagos'})]),
    ).resolve('weather in lagos', []);
    expect(outcome, isA<NotUnderstood>());
  });

  test('engine failure is not understood', () async {
    final resolver = CommandResolver(
        FakeIntentModel((_) => throw const NeedleException('unavailable')));
    expect(await resolver.resolve('buy eggs', []), isA<NotUnderstood>());
  });

  test('unparseable reply is not understood', () async {
    expect(await replying('not json').resolve('buy eggs', []),
        isA<NotUnderstood>());
  });

  test('labels', () {
    expect(const RunAdd('milk').label, 'Add “milk”');
    expect(RunComplete(todo(1, 'Milk')).label, 'Complete “Milk”');
    expect(const RunList().label, 'Show todos');
  });
}
```

- [ ] **Step 2: Run to verify it fails.** `rtk test flutter test test/features/assistant/command_resolver_test.dart` should fail with a compile error.

- [ ] **Step 3: Implement (draft)**

```dart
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
  String get label => 'Add “$title”';
  @override
  bool operator ==(Object other) => other is RunAdd && other.title == title;
  @override
  int get hashCode => Object.hash(RunAdd, title);
}

final class RunComplete extends RunCommand {
  const RunComplete(this.todo);
  final Todo todo;

  @override
  String get label => 'Complete “${todo.title}”';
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

const maxInputLength = 280;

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
      return const NotUnderstood("The on-device model couldn't process that.");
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
    return options.isEmpty ? _notUnderstood : AskBack('Did you mean…', options);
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
          NoMatch() => NotUnderstood('No open todo matches “$target”.'),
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
```

- [ ] **Step 4: Run to verify it passes.** Run the same command; all tests should pass.
- [ ] **Step 5: Lint + commit.** Run `dart format lib test && flutter analyze`, then:

```bash
git add server_base_flutter/lib/features/assistant/command_resolver.dart server_base_flutter/test/support/fakes.dart server_base_flutter/test/features/assistant/command_resolver_test.dart
git commit -m "feat: CommandResolver maps model replies to run / ask-back / not-understood"
```

---

### Task 6: CommandBar UI + TodosScreen integration

**Files:**
- Create: `server_base_flutter/lib/features/assistant/command_bar.dart`
- Modify: `server_base_flutter/lib/screens/todos_screen.dart` (add a `resolver` param, a `_runCommand`, and the `CommandBar` at the bottom of the `Column`)
- Modify: `server_base_flutter/test/support/fakes.dart` (move `FakeTodosRepository` here, verbatim)
- Modify: `server_base_flutter/test/screens/todos_screen_test.dart` (delete its `FakeTodosRepository` class; `import '../support/fakes.dart';`)
- Test: `server_base_flutter/test/features/assistant/command_bar_test.dart`

**Interfaces:**
- Consumes: `CommandResolver`, `CommandOutcome`, `RunCommand`, `RunAdd`, `RunComplete`, `RunList`, `AskBack`, `NotUnderstood` (Task 5); `NeedleEngine` (Task 3); `FakeIntentModel`, `needleReply`, `needleCall` (Task 5).
- Produces: `CommandBar({Key? key, required CommandResolver resolver, required List<Todo> Function() todos, required Future<String> Function(RunCommand command) onRun})`; `TodosScreen({Key? key, TodosRepository repository = const TodosRepository(), CommandResolver? resolver})`. Widget keys: `commandField`, `commandSendButton`, `askBackOption-<index>`, `askBackCancel`.

Behaviour: on submit → resolve with the current todos. `RunCommand` → `onRun`, clear the field, show the returned message in a SnackBar. `AskBack` → show the question and one `ActionChip` per option plus a Cancel chip above the field; tapping an option runs it. `NotUnderstood` → SnackBar with the message, **and the field keeps its text** so the user can rephrase. While busy, the field is disabled and a small spinner replaces the send button. `TodosScreen` builds its default resolver lazily as `CommandResolver(NeedleEngine())`. Constructing `NeedleEngine` touches no FFI, so the existing screen tests stay green.

- [ ] **Step 1: Move `FakeTodosRepository`** from `test/screens/todos_screen_test.dart` into `test/support/fakes.dart` without changes (add the `server_base_client` and `todos_repository.dart` imports there), and import `../support/fakes.dart` in the screen test. Run `rtk test flutter test test/screens/todos_screen_test.dart`; it should pass.

- [ ] **Step 2: Write the failing widget tests** (`test/features/assistant/command_bar_test.dart`)

```dart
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
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: TodosScreen(
        repository: repository,
        resolver: CommandResolver(FakeIntentModel((_) => reply)),
      ),
    ),
  ));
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
    await pumpScreen(tester,
        reply: needleReply([needleCall('add_todo', {'title': 'buy eggs'})]));

    await submitCommand(tester, 'buy eggs');

    expect(find.text('buy eggs'), findsOneWidget);
    expect(find.text('Added “buy eggs”'), findsOneWidget);
    final field =
        tester.widget<TextField>(find.byKey(const Key('commandField')));
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('a complete command with one match completes it',
      (tester) async {
    await pumpScreen(tester,
        todos: [todo(1, 'Buy milk')],
        reply: needleReply([needleCall('complete_todo', {'target': 'milk'})]));

    await submitCommand(tester, 'mark milk done');

    expect(isDone(tester, 1), isTrue);
    expect(find.text('Completed “Buy milk”'), findsOneWidget);
  });

  testWidgets('an ambiguous command asks back and runs the picked option',
      (tester) async {
    await pumpScreen(tester,
        todos: [todo(1, 'Call mom'), todo(2, 'Call dad')],
        reply: needleReply([needleCall('complete_todo', {'target': 'call'})]));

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
    await pumpScreen(tester,
        todos: [todo(1, 'Call mom'), todo(2, 'Call dad')],
        reply: needleReply([needleCall('complete_todo', {'target': 'call'})]));

    await submitCommand(tester, 'done with call');
    await tester.tap(find.byKey(const Key('askBackCancel')));
    await tester.pumpAndSettle();

    expect(find.text('Which one?'), findsNothing);
    expect(isDone(tester, 1), isFalse);
    expect(isDone(tester, 2), isFalse);
  });

  testWidgets('not understood shows a message and keeps the text',
      (tester) async {
    await pumpScreen(tester, reply: needleReply([]));

    await submitCommand(tester, "what's the weather");

    expect(find.text("Sorry, I didn't understand that."), findsOneWidget);
    final field =
        tester.widget<TextField>(find.byKey(const Key('commandField')));
    expect(field.controller!.text, "what's the weather");
  });
}
```

- [ ] **Step 3: Run to verify it fails.** `rtk test flutter test test/features/assistant/command_bar_test.dart` should fail with a compile error because `resolver` isn't a parameter yet.

- [ ] **Step 4: Implement `command_bar.dart` (draft)**

```dart
import 'package:flutter/material.dart';
import 'package:server_base_client/server_base_client.dart';

import 'command_resolver.dart';

/// Chat-style input at the bottom of the todos screen. Free text is resolved
/// on-device; ambiguous results ask back with choice chips.
class CommandBar extends StatefulWidget {
  const CommandBar({
    super.key,
    required this.resolver,
    required this.todos,
    required this.onRun,
  });

  final CommandResolver resolver;

  /// The todos a command may refer to, read at submit time.
  final List<Todo> Function() todos;

  /// Executes a resolved command and returns the confirmation to show.
  final Future<String> Function(RunCommand command) onRun;

  @override
  State<CommandBar> createState() => _CommandBarState();
}

class _CommandBarState extends State<CommandBar> {
  final _controller = TextEditingController();
  var _busy = false;
  AskBack? _askBack;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _askBack = null;
    });
    final outcome = await widget.resolver.resolve(
      _controller.text,
      widget.todos(),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    switch (outcome) {
      case RunCommand():
        await _run(outcome);
      case AskBack():
        setState(() => _askBack = outcome);
      case NotUnderstood(:final message):
        _show(message);
    }
  }

  Future<void> _run(RunCommand command) async {
    setState(() {
      _busy = true;
      _askBack = null;
    });
    try {
      final message = await widget.onRun(command);
      _controller.clear();
      _show(message);
    } catch (e) {
      _show('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final askBack = _askBack;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (askBack != null) ...[
          Text(askBack.question),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (index, option) in askBack.options.indexed)
                ActionChip(
                  key: Key('askBackOption-$index'),
                  label: Text(option.label),
                  onPressed: _busy ? null : () => _run(option),
                ),
              ActionChip(
                key: const Key('askBackCancel'),
                label: const Text('Cancel'),
                onPressed: () => setState(() => _askBack = null),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        TextField(
          key: const Key('commandField'),
          controller: _controller,
          enabled: !_busy,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            hintText: 'Tell me what to do…',
            border: const OutlineInputBorder(),
            suffixIcon: _busy
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    key: const Key('commandSendButton'),
                    onPressed: _submit,
                    icon: const Icon(Icons.send),
                  ),
          ),
        ),
      ],
    );
  }
}
```

- [ ] **Step 5: Integrate into `todos_screen.dart` (draft)**. Add these imports: `../features/assistant/command_bar.dart`, `../features/assistant/command_resolver.dart`, `../features/assistant/needle/needle_engine.dart`. Then:

```dart
// Constructor + field:
const TodosScreen({
  super.key,
  this.repository = const TodosRepository(),
  this.resolver,
});

/// Overridable so tests can substitute a fake model; defaults to on-device
/// Needle, which touches no FFI until the first command.
final CommandResolver? resolver;

// In _TodosScreenState:
late final CommandResolver _resolver =
    widget.resolver ?? CommandResolver(NeedleEngine());

Future<String> _runCommand(RunCommand command) async {
  switch (command) {
    case RunAdd(:final title):
      await widget.repository.create(title);
      await _loadTodos();
      return 'Added “$title”';
    case RunComplete(:final todo):
      await widget.repository.complete(todo.id!);
      await _loadTodos();
      return 'Completed “${todo.title}”';
    case RunList():
      await _loadTodos();
      final open = _todos?.where((t) => !t.isDone).length ?? 0;
      return open == 1 ? '1 open todo' : '$open open todos';
  }
}

// Last children of the Column in build(), after the Expanded list:
const SizedBox(height: 16),
CommandBar(
  resolver: _resolver,
  todos: () => _todos ?? const [],
  onRun: _runCommand,
),
```

- [ ] **Step 6: Run all tests.** `rtk test flutter test` should pass everything, including the untouched screen tests and the Task 3 real-engine tests.
- [ ] **Step 7: Lint + commit.** Run `dart format lib test && flutter analyze`, then:

```bash
git add server_base_flutter/lib/features/assistant/command_bar.dart server_base_flutter/lib/screens/todos_screen.dart server_base_flutter/test/support/fakes.dart server_base_flutter/test/screens/todos_screen_test.dart server_base_flutter/test/features/assistant/command_bar_test.dart
git commit -m "feat: on-device command bar on the todos screen"
```

---

### Task 7: Docs + live check (controller)

- [ ] Update `AGENTS.md`: replace the "IMPORTANT: After building the first version…" paragraph with a short app description (todos + on-device Needle command bar), and add "run `server_base_flutter/tool/fetch_needle.sh` once before a native build". Keep the MCP section and the checklist.
- [ ] Hand-off to the user: with `serverpod start` running, `hot_restart`, then type "buy eggs", "tick off eggs" and "cross off call mom" in the macOS app. This proves `DynamicLibrary.process()` resolves at runtime, which nm only showed at link time. Check `tail_flutter_logs`.
