import 'package:flutter/material.dart';

import '../../desktop_transcription_vocabulary.dart';
import '../duo/duo_mark.dart';
import '../theme/agp_theme_tokens.dart';
import 'settings_kit.dart';

/// Settings → Recording & transcription → Vocabulary.
///
/// Names, products, acronyms and jargon every transcription engine is asked
/// to spell the user's way. Adding and editing happen inline, in the group,
/// like the rest of Settings. "Add from Memory" suggests terms from personal
/// memory and meeting titles; the user picks which to keep.
class VocabularySettings extends StatefulWidget {
  const VocabularySettings({super.key, required this.vocabulary, this.suggest});

  final TranscriptionVocabulary vocabulary;

  /// Candidate terms from personal memory and meeting titles. Null hides
  /// "Add from Memory".
  final Future<List<String>> Function()? suggest;

  static const addKey = ValueKey<String>('vocabulary-add');
  static const fromMemoryKey = ValueKey<String>('vocabulary-from-memory');
  static const termFieldKey = ValueKey<String>('vocabulary-term');
  static const aliasFieldKey = ValueKey<String>('vocabulary-alias');
  static const saveKey = ValueKey<String>('vocabulary-save');
  static const addSelectedKey = ValueKey<String>('vocabulary-add-selected');
  static ValueKey<String> editKey(String term) =>
      ValueKey<String>('vocabulary-edit-$term');
  static ValueKey<String> removeKey(String term) =>
      ValueKey<String>('vocabulary-remove-$term');
  static ValueKey<String> suggestionKey(String term) =>
      ValueKey<String>('vocabulary-suggestion-$term');

  @override
  State<VocabularySettings> createState() => _VocabularySettingsState();
}

/// -1 while adding a new term; the row index while editing one.
const _adding = -1;

class _VocabularySettingsState extends State<VocabularySettings> {
  final _term = TextEditingController();
  final _alias = TextEditingController();
  int? _editing;

  /// The spelling of the term being edited, as it was when editing began.
  String? _original;
  String? _error;

  // "Add from Memory": null while closed, empty list once loaded with none.
  bool _suggesting = false;
  List<String>? _suggestions;
  final _picked = <String>{};

  @override
  void dispose() {
    _term.dispose();
    _alias.dispose();
    super.dispose();
  }

  void _edit(int index) {
    final terms = widget.vocabulary.terms;
    setState(() {
      _editing = index;
      _original = index == _adding ? null : terms[index].term;
      _error = null;
      _term.text = index == _adding ? '' : terms[index].term;
      _alias.text = index == _adding ? '' : terms[index].soundsLike ?? '';
    });
  }

  void _closeForm() => setState(() {
    _editing = null;
    _error = null;
  });

  Future<void> _save() async {
    final index = _editing;
    if (index == null) return;
    try {
      if (index == _adding) {
        await widget.vocabulary.add(_term.text, soundsLike: _alias.text);
      } else {
        await widget.vocabulary.replace(
          _original!,
          _term.text,
          soundsLike: _alias.text,
        );
      }
      if (mounted) _closeForm();
    } on VocabularyFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save the vocabulary. Try again.');
      }
    }
  }

  Future<void> _remove(String term) async {
    try {
      await widget.vocabulary.remove(term);
      if (mounted && _editing != null) _closeForm();
    } on VocabularyFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save the vocabulary. Try again.');
      }
    }
  }

  Future<void> _openSuggestions() async {
    final suggest = widget.suggest;
    if (suggest == null) return;
    setState(() {
      _suggesting = true;
      _suggestions = null;
      _picked.clear();
      _error = null;
    });
    List<String> found;
    try {
      found = await suggest();
    } catch (_) {
      found = const [];
    }
    if (!mounted || !_suggesting) return;
    final existing = {
      for (final item in widget.vocabulary.terms) item.term.toLowerCase(),
    };
    setState(() {
      _suggestions = [
        for (final term in found)
          if (!existing.contains(term.toLowerCase())) term,
      ];
    });
  }

  Future<void> _addPicked() async {
    final suggestions = _suggestions ?? const <String>[];
    try {
      await widget.vocabulary.addAll(suggestions.where(_picked.contains));
      if (mounted) {
        setState(() {
          _suggesting = false;
          _picked.clear();
        });
      }
    } on VocabularyFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save the vocabulary. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.vocabulary,
      builder: (context, _) {
        final vocabulary = widget.vocabulary;
        final terms = vocabulary.terms;
        final locked = vocabulary.loadError != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsGroupTitle(
              'Vocabulary',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.suggest != null)
                    TextButton.icon(
                      key: VocabularySettings.fromMemoryKey,
                      onPressed: locked || _suggesting
                          ? null
                          : _openSuggestions,
                      icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                      label: const Text('Add from Memory'),
                    ),
                  const SizedBox(width: 4),
                  TextButton.icon(
                    key: VocabularySettings.addKey,
                    onPressed: locked || _editing == _adding
                        ? null
                        : () => _edit(_adding),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add term'),
                  ),
                ],
              ),
            ),
            SettingsGroup(
              children: [
                if (vocabulary.loadError case final error?)
                  SettingsNotice(error),
                if (_suggesting) _suggestionPanel(context),
                if (_editing == _adding) _form(context),
                if (terms.isEmpty && _editing != _adding && !_suggesting)
                  _empty(context),
                for (final (index, item) in terms.indexed)
                  if (_editing == index)
                    _form(context)
                  else
                    _row(context, index, item, locked),
                if (_error case final error? when _editing == null)
                  SettingsNotice(error),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
              child: Text(
                'Sent with every transcription, live and saved. "Sounds '
                'like" also fixes the text when an engine mishears.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: AgpThemeTokens.of(context).textMuted),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _row(
    BuildContext context,
    int index,
    VocabularyTerm item,
    bool locked,
  ) {
    final tokens = AgpThemeTokens.of(context);
    return SettingsRow(
      label: item.term,
      helper: item.soundsLike == null
          ? null
          : 'Sounds like “${item.soundsLike}”',
      stackBelow: 0,
      control: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: VocabularySettings.editKey(item.term),
            tooltip: 'Edit ${item.term}',
            visualDensity: VisualDensity.compact,
            iconSize: 17,
            color: tokens.textSecondary,
            onPressed: locked ? null : () => _edit(index),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            key: VocabularySettings.removeKey(item.term),
            tooltip: 'Remove ${item.term}',
            visualDensity: VisualDensity.compact,
            iconSize: 17,
            color: tokens.textSecondary,
            onPressed: locked ? null : () => _remove(item.term),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          const DuoMark(size: 36, pose: DuoPose.waving),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'No terms yet',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  'Add names, products and acronyms, like “Larkspur” or '
                  '“EECE 503P”, so transcripts spell them right.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _field(BuildContext context, String label, String hint) {
    final tokens = AgpThemeTokens.of(context);
    return InputDecoration(
      labelText: label,
      hintText: hint,
      isDense: true,
      filled: true,
      fillColor: tokens.surfaceSubtle,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        borderSide: BorderSide(color: tokens.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        borderSide: BorderSide(color: tokens.borderSubtle),
      ),
    );
  }

  Widget _form(BuildContext context) {
    final adding = _editing == _adding;
    final fields = [
      TextField(
        key: VocabularySettings.termFieldKey,
        controller: _term,
        autofocus: true,
        maxLength: maxVocabularyTermLength,
        buildCounter: _noCounter,
        decoration: _field(context, 'Term', 'Larkspur'),
        onSubmitted: (_) => _save(),
      ),
      TextField(
        key: VocabularySettings.aliasFieldKey,
        controller: _alias,
        maxLength: maxVocabularyTermLength,
        buildCounter: _noCounter,
        decoration: _field(context, 'Sounds like (optional)', 'lark spur'),
        onSubmitted: (_) => _save(),
      ),
    ];
    return Padding(
      padding: settingsGroupPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth < 420
                ? Column(spacing: 8, children: fields)
                : Row(
                    spacing: 8,
                    children: [
                      for (final field in fields) Expanded(child: field),
                    ],
                  ),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: 6),
            Text(
              error,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AgpThemeTokens.of(context).danger),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: _closeForm, child: const Text('Cancel')),
              const SizedBox(width: 6),
              FilledButton(
                key: VocabularySettings.saveKey,
                onPressed: _save,
                child: Text(adding ? 'Add' : 'Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _suggestionPanel(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final suggestions = _suggestions;
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: tokens.textSecondary,
    );
    if (suggestions == null) {
      return Padding(
        padding: settingsGroupPadding,
        child: Row(
          children: [
            const DuoMark(
              size: 32,
              pose: DuoPose.searching,
              semanticLabel: 'Looking through memory',
            ),
            const SizedBox(width: 10),
            Text('Looking through memory and meeting titles…', style: caption),
          ],
        ),
      );
    }
    return Padding(
      padding: settingsGroupPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (suggestions.isEmpty)
            Row(
              children: [
                const DuoMark(size: 32, pose: DuoPose.notFound),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'No new names or terms found in memory or meeting titles.',
                    style: caption,
                  ),
                ),
              ],
            )
          else ...[
            Text('Pick the terms to add.', style: caption),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final term in suggestions)
                  FilterChip(
                    key: VocabularySettings.suggestionKey(term),
                    label: Text(term),
                    visualDensity: VisualDensity.compact,
                    // A checkmark, so selection is not shown by colour alone.
                    showCheckmark: true,
                    selected: _picked.contains(term),
                    onSelected: (on) => setState(
                      () => on ? _picked.add(term) : _picked.remove(term),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => setState(() => _suggesting = false),
                child: Text(suggestions.isEmpty ? 'Close' : 'Cancel'),
              ),
              if (suggestions.isNotEmpty) ...[
                const SizedBox(width: 6),
                FilledButton(
                  key: VocabularySettings.addSelectedKey,
                  onPressed: _picked.isEmpty ? null : _addPicked,
                  child: Text(
                    _picked.length <= 1
                        ? 'Add term'
                        : 'Add ${_picked.length} terms',
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

Widget? _noCounter(
  BuildContext context, {
  required int currentLength,
  required bool isFocused,
  required int? maxLength,
}) => null;
