part of 'meeting_detail_workspace.dart';

class _TranscriptDraft {
  _TranscriptDraft(this.source) : text = source.content;

  final SourceInput source;
  String text;
  String reason = '';
  String? error;
  bool saving = false;

  bool get dirty => text != source.content || reason.trim().isNotEmpty;
  bool get canSave =>
      !saving &&
      text != source.content &&
      text.trim().isNotEmpty &&
      transcriptFits(text);
}

class _InlineTranscriptEditor extends StatefulWidget {
  const _InlineTranscriptEditor({
    super.key,
    required this.draft,
    required this.editable,
    required this.onSave,
    required this.onCancel,
  });

  final _TranscriptDraft draft;
  final bool editable;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  @override
  State<_InlineTranscriptEditor> createState() =>
      _InlineTranscriptEditorState();
}

class _InlineTranscriptEditorState extends State<_InlineTranscriptEditor> {
  late final _text = TextEditingController(text: widget.draft.text);
  late final _reason = TextEditingController(text: widget.draft.reason);

  @override
  void dispose() {
    _text.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final draft = widget.draft;
    final editable = widget.editable && !draft.saving;
    void save() {
      if (editable && draft.canSave) widget.onSave();
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): save,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!draft.saving) widget.onCancel();
        },
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            autofocus: true,
            readOnly: !editable,
            controller: _text,
            minLines: 2,
            maxLines: 12,
            style: Theme.of(context).textTheme.bodyLarge
                ?.copyWith(height: 1.55),
            textDirection: paragraphDirection(draft.source.content),
            decoration: const InputDecoration(
              labelText: 'Transcript text',
              alignLabelWithHint: true,
            ),
            onChanged: (text) => setState(() => draft.text = text),
          ),
          SizedBox(height: tokens.spaceSm),
          TextField(
            readOnly: !editable,
            controller: _reason,
            inputFormatters: [LengthLimitingTextInputFormatter(500)],
            decoration: const InputDecoration(
              labelText: 'Reason (optional)',
              isDense: true,
            ),
            onChanged: (text) => draft.reason = text,
          ),
          if (draft.error case final error?) ...[
            SizedBox(height: tokens.spaceXs),
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.danger),
              ),
            ),
          ],
          SizedBox(height: tokens.spaceXs),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Wrap(
              spacing: tokens.spaceXs,
              children: [
                TextButton(
                  onPressed: draft.saving ? null : widget.onCancel,
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: editable && draft.canSave ? save : null,
                  child: const Text('Save'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SpeakerNameAnchor extends StatefulWidget {
  const _SpeakerNameAnchor({
    required this.label,
    required this.original,
    required this.name,
    required this.suggestions,
    required this.onRename,
    required this.style,
    this.line,
  });

  final String label, original;
  final String? name;
  final Future<List<String>> Function(String) suggestions;
  final Future<void> Function(String?)? onRename;
  final TextStyle? style;
  final ({String text, TextDirection direction, Color tint})? line;

  @override
  State<_SpeakerNameAnchor> createState() => _SpeakerNameAnchorState();
}

class _SpeakerNameAnchorState extends State<_SpeakerNameAnchor> {
  final _tap = TapGestureRecognizer();

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  Widget _label(VoidCallback? open) {
    if (widget.line case final line?) {
      _tap.onTap = open;
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: line.direction == TextDirection.rtl
                  ? '\u2066${widget.label}:\u2069 '
                  : '${widget.label}: ',
              style: TextStyle(fontWeight: FontWeight.w700, color: line.tint),
              recognizer: open == null ? null : _tap,
            ),
            TextSpan(text: line.text),
          ],
        ),
        textDirection: line.direction,
        style: widget.style,
      );
    }
    return Text(widget.label, style: widget.style);
  }

  @override
  Widget build(BuildContext context) {
    final change = widget.onRename;
    if (change == null) return _label(null);
    final tokens = AgpThemeTokens.of(context);
    return MenuAnchor(
      style: MenuStyle(
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        backgroundColor: WidgetStatePropertyAll(tokens.surfaceElevated),
      ),
      menuChildren: [
        _SpeakerNameEditor(
          original: widget.original,
          name: widget.name,
          suggestions: widget.suggestions,
          onRename: change,
        ),
      ],
      builder: (context, menu, child) {
        void toggle() => menu.isOpen ? menu.close() : menu.open();
        return widget.line != null
            ? _label(toggle)
            : Tooltip(
                message: 'Rename speaker',
                child: InkWell(
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  onTap: toggle,
                  mouseCursor: SystemMouseCursors.click,
                  child: _label(null),
                ),
              );
      },
    );
  }
}

class _SpeakerNameEditor extends StatefulWidget {
  const _SpeakerNameEditor({
    required this.original,
    required this.name,
    required this.suggestions,
    required this.onRename,
  });

  final String original;
  final String? name;
  final Future<List<String>> Function(String) suggestions;
  final Future<void> Function(String?) onRename;

  @override
  State<_SpeakerNameEditor> createState() => _SpeakerNameEditorState();
}

class _SpeakerNameEditorState extends State<_SpeakerNameEditor> {
  late final _name = TextEditingController(
    text: widget.name ?? widget.original,
  );
  final _focus = FocusNode();
  late Future<List<String>> _suggestions = widget.suggestions('');
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _name.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _name.text.length,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save({bool reset = false}) async {
    if (_saving) return;
    final menu = MenuController.maybeOf(context);
    try {
      final name = reset ? null : SpeakerNames.validate(_name.text);
      setState(() {
        _saving = true;
        _error = null;
      });
      await widget.onRename(name);
      if (mounted) menu?.close();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is ArgumentError
            ? error.message.toString()
            : 'Could not rename this speaker. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): _save,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          MenuController.maybeOf(context)?.close();
        },
      },
      child: SizedBox(
        width: 296,
        child: Padding(
          padding: EdgeInsets.all(tokens.spaceMd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                autofocus: true,
                focusNode: _focus,
                readOnly: _saving,
                controller: _name,
                decoration: const InputDecoration(
                  labelText: 'Speaker name',
                  isDense: true,
                ),
                onChanged: (value) => setState(() {
                  _suggestions = widget.suggestions(value);
                  _error = null;
                }),
                onSubmitted: (_) => _save(),
              ),
              FutureBuilder<List<String>>(
                future: _suggestions,
                builder: (context, snapshot) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final name in snapshot.data ?? const <String>[])
                      TextButton(
                        style: TextButton.styleFrom(
                          alignment: AlignmentDirectional.centerStart,
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: _saving
                            ? null
                            : () {
                                _name.value = TextEditingValue(
                                  text: name,
                                  selection: TextSelection.collapsed(
                                    offset: name.length,
                                  ),
                                );
                                _focus.requestFocus();
                              },
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
              if (_error case final error?)
                Text(
                  error,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.danger,
                  ),
                ),
              SizedBox(height: tokens.spaceSm),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: tokens.spaceXs,
                children: [
                  if (widget.name != null)
                    TextButton(
                      onPressed: _saving ? null : () => _save(reset: true),
                      child: const Text('Use original label'),
                    ),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: const Text('Rename'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
