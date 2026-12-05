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
