import 'package:flutter/material.dart';

import 'desktop_note_suggestions.dart';
import 'desktop_notes.dart';
import 'ui/duo/duo_loader.dart';
import 'ui/settings/settings_kit.dart';

Future<void> showNoteSuggestion(
  BuildContext context,
  DesktopNoteSuggestions suggestions,
  NoteLink link,
) => showDialog<void>(
  context: context,
  builder: (_) => _ReviewNote(suggestions, link),
);

class AutomaticNoteSuggestionConsent extends StatelessWidget {
  const AutomaticNoteSuggestionConsent({super.key, required this.service});

  final DesktopNoteSuggestions service;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: service,
    builder: (context, _) => SettingsSwitchRow(
      label: 'Suggest note wording on save',
      helper: service.available
          ? 'Sends the saved note and nearby transcript to ${service.destination}.'
          : 'Connect a provider to turn this on.',
      info: service.available
          ? 'Send eligible saved notes and up to three nearby finalized transcript excerpts to ${service.destination}. Remembered after restart; changing the model route turns it off.'
          : null,
      value: service.automaticEnabled,
      onChanged: service.available ? service.automaticConsent : null,
    ),
  );
}

class _ReviewNote extends StatefulWidget {
  const _ReviewNote(this.service, this.link);

  final DesktopNoteSuggestions service;
  final NoteLink link;

  @override
  State<_ReviewNote> createState() => _ReviewNoteState();
}

class _ReviewNoteState extends State<_ReviewNote> {
  final _editor = TextEditingController();
  NoteSuggestion? _proposal;
  String? _status;
  bool _editing = false;
  bool _saving = false;

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    setState(() {
      _status = null;
      _proposal = null;
      _editing = false;
    });
    try {
      final proposal = await widget.service.request(widget.link);
      if (!mounted) return;
      setState(() {
        _proposal = proposal;
        _editor.text = proposal?.wording ?? '';
        if (proposal == null) {
          _status = 'No eligible nearby transcript yet. Try again after transcription finishes.';
        }
      });
    } catch (error) {
      if (mounted) setState(() => _status = _message(error));
    }
  }

  Future<void> _accept(NoteSuggestion proposal) async {
    setState(() => _saving = true);
    try {
      await widget.service.accept(
        proposal,
        edited: _editing ? _editor.text : null,
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _status = _message(error);
      });
    }
  }

  String _message(Object error) => switch (error) {
    StateError(:final message) => message,
    ArgumentError(:final message) => message.toString(),
    _ => 'Could not review the wording. Your note is saved.',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.service,
    builder: (context, _) {
      final service = widget.service;
      final note = service.notes.readNote(widget.link);
      final proposal = _proposal ?? service.ready(widget.link);
      final current = proposal != null && service.isCurrent(proposal);
      final typography = Theme.of(context).textTheme;
      return AlertDialog(
        title: const Text('Review note wording'),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Saved note', style: typography.titleSmall),
                const SizedBox(height: 4),
                SelectableText(note?.text ?? 'The note is unavailable.'),
                const Divider(height: 28),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow note suggestions'),
                  subtitle: Text(
                    service.available
                        ? 'When you ask for a suggestion, send this note and up to three nearby finalized transcript excerpts to ${service.destination}. Remembered after restart until you turn it off here or change the model route.'
                        : 'Connect a provider to enable note suggestions.',
                  ),
                  value: service.enabled,
                  onChanged: !service.available || _saving
                      ? null
                      : (enabled) {
                          service.consent(enabled);
                          setState(() {
                            _proposal = null;
                            _status = null;
                            _editing = false;
                          });
                        },
                ),
                if (service.running) ...[
                  const SizedBox(height: 12),
                  const DuoLoader.inline(),
                ],
                if (_status case final status?) ...[
                  const SizedBox(height: 12),
                  Text(status),
                ],
                if (service.waiting(widget.link) && proposal == null)
                  const Text('Suggestion pending. Your note is saved.'),
                if (proposal != null && current) ...[
                  const Divider(height: 28),
                  if (_editing)
                    TextField(
                      controller: _editor,
                      autofocus: true,
                      minLines: 2,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        labelText: 'Edit suggestion',
                      ),
                    )
                  else ...[
                    Text('Suggested wording', style: typography.titleSmall),
                    const SizedBox(height: 4),
                    SelectableText(proposal.wording),
                  ],
                  if (proposal.context.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text('Transcript context', style: typography.titleSmall),
                    const Text(
                      'Saved as a separate transcript reference if you accept.',
                    ),
                    for (final part in proposal.context)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: SelectableText(part.text),
                      ),
                  ],
                  for (final interpretation in proposal.interpretations) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Possible interpretation',
                      style: typography.titleSmall,
                    ),
                    SelectableText(interpretation.text),
                    for (final source in interpretation.sources)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: SelectableText(source.text),
                      ),
                  ],
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving
                ? null
                : () {
                    service.dismiss(widget.link);
                    Navigator.pop(context);
                  },
            child: const Text('Keep original'),
          ),
          if (proposal != null && current) ...[
            if (!_editing)
              TextButton(
                onPressed: _saving
                    ? null
                    : () => setState(() {
                        _editor.text = proposal.wording;
                        _editing = true;
                      }),
                child: const Text('Edit'),
              ),
            FilledButton(
              onPressed: _saving ? null : () => _accept(proposal),
              child: Text(_editing ? 'Accept edit' : 'Accept'),
            ),
          ] else
            FilledButton(
              onPressed: !service.enabled || service.running || note == null
                  ? null
                  : _request,
              child: const Text('Suggest wording'),
            ),
        ],
      );
    },
  );
}
