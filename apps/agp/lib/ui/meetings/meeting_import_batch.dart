part of 'meeting_import_sheet.dart';

class _BatchImportEntry {
  _BatchImportEntry(this.file, this.startedAt)
    : title = importTitle(file.name),
      kind = meetingImportKind(file.name);

  final XFile file;
  final MeetingImportKind? kind;
  String title;
  DateTime startedAt;
  HeaderTranscript? header;
  String? text;
  String? error;
  bool imported = false;

  bool get isTimed => header != null || kind == MeetingImportKind.subtitles;

  String get kindLabel => switch (kind) {
    MeetingImportKind.text when header != null => 'Header transcript',
    MeetingImportKind.text when text != null => 'Plain text',
    MeetingImportKind.text => 'TXT transcript',
    MeetingImportKind.subtitles => 'SRT/VTT subtitles',
    MeetingImportKind.media => 'Audio/video',
    null => 'Unsupported file',
  };

  static Future<_BatchImportEntry> read(XFile file, DateTime date) async {
    final entry = _BatchImportEntry(file, date);
    try {
      switch (entry.kind) {
        case MeetingImportKind.text:
          final text = await readTranscript(file.openRead());
          if (parseHeaderTranscript(text) case final header?) {
            entry.header = header;
            entry.title = header.title;
            entry.startedAt = header.startedAt;
          } else {
            entry.text = text;
          }
        case MeetingImportKind.subtitles:
          if (await file.length() > maxSubtitleBytes) {
            entry.error = 'The subtitle file is larger than 8 MiB.';
          }
        case MeetingImportKind.media:
          entry.error = 'Import audio and video one at a time.';
        case null:
          entry.error = 'Duo cannot import this kind of file.';
      }
    } on FormatException catch (e) {
      entry.error = e.message;
    } catch (_) {
      entry.error = 'Could not read the file.';
    }
    return entry;
  }

  Future<String> save(DesktopController controller) async {
    final meeting = Meeting(
      id: newId(),
      title: title,
      startedAt: startedAt,
      timezone: header?.timezone ?? 'UTC',
    );
    if (text case final plainText?) {
      await controller.importTranscript(
        meeting: meeting,
        sourceId: newId(),
        revision: 1,
        text: plainText,
        waitForWorkspace: true,
      );
    } else {
      await controller.importSubtitles(
        meeting: meeting,
        turns: header?.turns ?? await _readSubtitleFile(file),
        waitForWorkspace: true,
      );
    }
    return meeting.id;
  }
}

class _BatchImportDialog extends StatefulWidget {
  const _BatchImportDialog({
    super.key,
    required this.entries,
    required this.controller,
    required this.choosing,
    required this.pickerError,
    required this.chooseFiles,
    required this.headsUpRoute,
    required this.onImported,
  });

  final List<_BatchImportEntry> entries;
  final DesktopController controller;
  final bool choosing;
  final String? pickerError;
  final VoidCallback chooseFiles;
  final String? Function() headsUpRoute;
  final Future<void> Function(String)? onImported;

  @override
  State<_BatchImportDialog> createState() => _BatchImportDialogState();
}

class _BatchImportDialogState extends State<_BatchImportDialog> {
  _BatchImportEntry? _working;
  bool _finished = false;
  String? _approvedHeadsUpRoute;

  Future<void> _import() async {
    final approvedRoute = _approvedHeadsUpRoute;
    for (final entry in widget.entries) {
      if (entry.error != null) continue;
      setState(() => _working = entry);
      String? error;
      String? id;
      try {
        id = await entry.save(widget.controller);
      } on FormatException catch (e) {
        error = e.message;
      } on FileSystemException {
        error = 'Could not read the file.';
      } on ArgumentError catch (e) {
        error = e.message.toString();
      } on MemoryException catch (e) {
        error = 'Import rejected (${e.code}).';
      } on StateError catch (e) {
        error = e.message;
      } catch (_) {
        error = 'Import failed. Check local disk.';
      }
      if (!mounted) return;
      setState(() {
        entry.imported = error == null;
        entry.error = error;
      });
      if (id != null &&
          entry.isTimed &&
          approvedRoute != null &&
          widget.headsUpRoute() == approvedRoute) {
        try {
          await widget.onImported?.call(id);
        } catch (_) {
          // A review failure does not undo the saved meeting.
        }
        if (!mounted) return;
      }
    }
    setState(() {
      _working = null;
      _finished = true;
    });
  }

  Future<void> _edit(_BatchImportEntry entry) async {
    final edited = await showDialog<({String title, DateTime date})>(
      context: context,
      builder: (_) => _BatchMeetingDetails(entry: entry),
    );
    if (!mounted || edited == null) return;
    setState(() {
      entry.title = edited.title;
      entry.startedAt = edited.date;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final entries = widget.entries;
    final imported = entries.where((entry) => entry.imported).length;
    final failed = entries.where((entry) => entry.error != null).length;
    final ready = entries.length - imported - failed;
    final running = _working != null;
    final canEdit = !running && !_finished && !widget.choosing;
    final route = widget.headsUpRoute();
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: tokens.textSecondary,
    );

    return PopScope(
      canPop: !running && !_finished,
      child: AlertDialog(
        title: const Text('Import meetings'),
        scrollable: true,
        content: SizedBox(
          width: 600,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!running && !_finished) ...[
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: canEdit ? widget.chooseFiles : null,
                    icon: const Icon(Icons.upload_file_outlined, size: 16),
                    label: Text(widget.choosing ? 'Reading…' : 'Choose file…'),
                  ),
                ),
                if (widget.pickerError case final error?)
                  Text(error, style: muted?.copyWith(color: tokens.danger)),
                if (route != null &&
                    entries.any(
                      (entry) => entry.error == null && entry.isTimed,
                    ))
                  _ImportHeadsUpConsent(
                    route: route,
                    transcript: 'timed transcripts',
                    value: _approvedHeadsUpRoute == route,
                    onChanged: canEdit
                        ? (value) => setState(
                            () => _approvedHeadsUpRoute = value == true
                                ? route
                                : null,
                          )
                        : null,
                  ),
              ],
              if (running) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    '${imported + failed} of ${entries.length} processed',
                  ),
                ),
                SizedBox(height: tokens.spaceSm),
                LinearProgressIndicator(
                  value: (imported + failed) / entries.length,
                  semanticsLabel: 'Files processed',
                ),
              ],
              if (_finished)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    '$imported imported, $failed failed',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              SizedBox(height: tokens.spaceSm),
              for (final entry in entries) ...[
                Divider(height: 1, color: tokens.borderSubtle),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: tokens.spaceSm,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  entry.file.name,
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(entry.kindLabel, style: muted),
                              ],
                            ),
                            if (entry.error case final error?)
                              Text(
                                error,
                                style: muted?.copyWith(color: tokens.danger),
                              )
                            else
                              Wrap(
                                spacing: tokens.spaceSm,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    entry.title,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                  Text(
                                    [
                                      _importDateLabel(
                                        context,
                                        entry.startedAt,
                                        timed: entry.header != null,
                                        withYear: true,
                                      ),
                                      if (entry.header case final header?)
                                        '${header.turns.length} ${header.turns.length == 1 ? 'turn' : 'turns'}',
                                    ].join(' · '),
                                    style: muted,
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      if (entry.imported)
                        Text(
                          identical(entry, _working)
                              ? 'Checking Heads Up…'
                              : 'Imported',
                          style: muted?.copyWith(color: tokens.success),
                        )
                      else if (identical(entry, _working) &&
                          entry.error == null)
                        Text('Importing…', style: muted)
                      else if (entry.error != null)
                        Text(
                          'Failed',
                          style: muted?.copyWith(color: tokens.danger),
                        )
                      else if (canEdit)
                        IconButton(
                          tooltip: 'Edit details for ${entry.file.name}',
                          onPressed: () => _edit(entry),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_finished)
            FilledButton(
              onPressed: () => Navigator.pop(context, imported > 0),
              child: const Text('Done'),
            )
          else ...[
            TextButton(
              onPressed: running ? null : () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: canEdit && ready > 0 ? _import : null,
              child: Text(
                running
                    ? 'Importing…'
                    : 'Import $ready ${ready == 1 ? 'meeting' : 'meetings'}',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BatchMeetingDetails extends StatefulWidget {
  const _BatchMeetingDetails({required this.entry});

  final _BatchImportEntry entry;

  @override
  State<_BatchMeetingDetails> createState() => _BatchMeetingDetailsState();
}

class _BatchMeetingDetailsState extends State<_BatchMeetingDetails> {
  late final _title = TextEditingController(text: widget.entry.title);
  late var _date = widget.entry.startedAt;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timed = widget.entry.header != null;
    return AlertDialog(
      title: const Text('Edit meeting details'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            autofocus: true,
            controller: _title,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Meeting title'),
          ),
          SizedBox(height: AgpThemeTokens.of(context).spaceMd),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today_outlined, size: 16),
            label: Text(
              'Date: ${_importDateLabel(context, _date, timed: timed)}',
            ),
            onPressed: () async {
              final date = await _pickImportDate(context, _date, useUtc: timed);
              if (mounted && date != null) setState(() => _date = date);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _title.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, (
                  title: _title.text.trim(),
                  date: _date,
                )),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
