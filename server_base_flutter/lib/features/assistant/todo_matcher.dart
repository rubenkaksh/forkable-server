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

const _fillerWords = {
  'the',
  'a',
  'an',
  'my',
  'to',
  'thing',
  'todo',
  'task',
  'item',
};

final _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Finds which open todo [target] names. An exact (normalized) title wins;
/// otherwise every non-filler target word must prefix some title word.
TodoMatch matchTodo(String target, List<Todo> todos) {
  final open = [
    for (final t in todos)
      if (!t.isDone) t,
  ];
  final wanted = _normalize(target);
  if (wanted.isEmpty) return const NoMatch();

  final exact = [
    for (final t in open)
      if (_normalize(t.title) == wanted) t,
  ];
  if (exact.isNotEmpty) return _fromHits(exact);

  final words = [
    for (final w in wanted.split(' '))
      if (!_fillerWords.contains(w)) w,
  ];
  if (words.isEmpty) return const NoMatch();

  return _fromHits([
    for (final t in open)
      if (words.every(
        (w) => _normalize(t.title).split(' ').any((tw) => tw.startsWith(w)),
      ))
        t,
  ]);
}

TodoMatch _fromHits(List<Todo> hits) => switch (hits.length) {
  0 => const NoMatch(),
  1 => SingleMatch(hits.single),
  _ => MultipleMatches(hits),
};

String _normalize(String s) => s.toLowerCase().replaceAll(_nonWord, ' ').trim();
