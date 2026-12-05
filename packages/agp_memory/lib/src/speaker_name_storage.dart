part of 'memory_store.dart';

// Use guarded JSON reads when supplementing the derived index from metadata.
// A damaged original must not break retrieval of healthy passages.
const _speakerLabelSql =
    "CASE WHEN json_valid(v.payload) THEN json_extract(v.payload,'\$.speaker_label') END";
const _inlineSpeakerSql =
    "CASE WHEN json_valid(v.payload) THEN "
    "json_type(v.payload,'\$.start_ms')='integer' "
    "AND json_extract(v.payload,'\$.speaker_label') IS NULL "
    "AND coalesce(json_array_length(v.payload,'\$.word_timings'),0)=0 "
    "ELSE 0 END";

extension SpeakerNameStorage on MemoryStore {
  /// Names are released only for meetings with the same visibility as
  /// [MemoryStore.readMeeting] with withdrawn meetings omitted.
  Future<SpeakerNames> speakerNames(String? meetingId) async {
    if (meetingId == null) return const SpeakerNames.empty();
    final tracks = <String, Map<String, String>>{};
    for (final row in await _rows(
      "SELECT n.track,n.speaker_key,n.display_name FROM meeting_speaker_names n "
      "JOIN meeting_records m ON m.id=n.meeting_id "
      "WHERE m.id=? AND m.payload<>'null' AND n.display_name IS NOT NULL "
      '$_meetingVisibility',
      [meetingId],
    )) {
      final labels = tracks.putIfAbsent(row.read<String>('track'), () => {});
      labels[row.read<String>('speaker_key')] = row.read<String>(
        'display_name',
      );
    }
    return SpeakerNames(tracks);
  }

  Future<Map<String, SpeakerNames>> speakerNamesFor(
    Iterable<String?> meetingIds,
  ) async => {
    for (final id in meetingIds.nonNulls.toSet()) id: await speakerNames(id),
  };

  /// Suggestions come only from names the user entered in other visible
  /// meetings. Prefer the most recently used spelling of each name.
  Future<List<String>> speakerNameSuggestions(
    String meetingId,
    String prefix, {
    int limit = 6,
  }) async {
    final key = SpeakerNames.key(prefix);
    final found = <String, String>{};
    if (limit <= 0) return const [];
    for (final row in await _rows(
      "SELECT n.display_name FROM meeting_speaker_names n "
      "JOIN meeting_records m ON m.id=n.meeting_id "
      "WHERE m.id<>? AND m.payload<>'null' AND n.display_name IS NOT NULL "
      '$_meetingVisibility ORDER BY n.updated_at DESC, m.id, n.speaker_key',
      [meetingId],
    )) {
      final name = row.read<String>('display_name');
      final normalized = SpeakerNames.key(name);
      if (normalized.startsWith(key)) found.putIfAbsent(normalized, () => name);
      if (found.length == limit) break;
    }
    return found.values.toList();
  }

  /// Updates only the name and its keyword index entries. Passing null
  /// restores the original label and removes the name from suggestions.
  Future<void> setSpeakerName(
    String meetingId,
    String track,
    String speakerLabel,
    String? displayName,
  ) => _write(() async {
    final key = SpeakerNames.key(speakerLabel);
    if (track.isEmpty || key.isEmpty) {
      throw ArgumentError('A track and speaker label are required.');
    }
    final name = displayName == null
        ? null
        : SpeakerNames.validate(displayName);
    if (await readMeeting(meetingId, includeWithdrawn: false) == null) {
      _fail('meeting_unavailable', 'This meeting is unavailable.');
    }
    final names = await speakerNames(meetingId);
    if (name == names.forTrack(track).nameFor(key)) return;
    final now = _clock().toUtc().microsecondsSinceEpoch;
    await _sql(
      'INSERT INTO meeting_speaker_names '
      '(meeting_id,track,speaker_key,display_name,revision,created_at,updated_at) VALUES (?,?,?,?,1,?,?) '
      'ON CONFLICT(meeting_id,track,speaker_key) DO UPDATE SET '
      'display_name=excluded.display_name,revision=revision+1,updated_at=excluded.updated_at',
      [meetingId, track, key, name, now, now],
    );
    final updated = await speakerNames(meetingId);
    await _updateSpeakerIndex(meetingId, updated, changedTrack: track);
    await _clearSynthesisProgress(meetingId);
    await _invalidateSynthesisAccount(meetingId, await _advance());
  });

  Future<void> _updateSpeakerIndex(
    String meetingId,
    SpeakerNames names, {
    String? sourceId,
    String? changedTrack,
  }) async {
    if (names.isEmpty && changedTrack == null) return;
    final rows = await _rows(
      'SELECT c.source_id,c.revision,c.chunk_index,c.speakers,c.body,c.speaker_names,'
      '$_speakerLabelSql AS original_label, $_inlineSpeakerSql AS inline_labels '
      'FROM retrieval_chunks c '
      'JOIN source_heads h ON h.id=c.source_id AND h.revision=c.revision '
      'JOIN source_versions v ON v.source_id=c.source_id AND v.revision=c.revision '
      "WHERE h.meeting_id=? AND h.kind='transcript' AND h.state='active' "
      "${sourceId == null ? '' : 'AND h.id=?'}",
      [meetingId, ?sourceId],
    );
    for (final row in rows) {
      final id = row.read<String>('source_id');
      final (track, _) = transcriptTrack(id, meetingId);
      if (changedTrack != null && changedTrack != track) continue;

      final scoped = names.forTrack(track);
      final labels = decodeSpeakers(row.read<String>('speakers'));
      final original = row.readNullable<String>('original_label');
      final matchingLabels = {
        ?original,
        if (track == importedTranscriptTrack &&
            row.readNullable<int>('inline_labels') == 1)
          ...scoped.renamedLabelsIn(row.read<String>('body')),
      };
      final aliases = {
        for (final label in matchingLabels) ?scoped.nameFor(label),
      };
      final filters = {
        ...aliases,
        ...matchingLabels,
        for (final label in matchingLabels) scoped.label(label),
      };
      final updated = aliases.isEmpty
          ? null
          : _encode(filters.map(SpeakerNames.key).toSet().toList());
      if (updated == row.readNullable<String>('speaker_names')) continue;
      final key = [id, row.read<int>('revision'), row.read<int>('chunk_index')];
      await _sql(
        'UPDATE retrieval_chunks SET speaker_names=? WHERE source_id=? AND revision=? AND chunk_index=?',
        [updated, ...key],
      );
      await _sql(
        'UPDATE retrieval_fts SET speakers=? WHERE source_id=? AND revision=? AND chunk_index=?',
        [
          foldArabicForSearch([...labels, ...aliases].join(' ')),
          ...key,
        ],
      );
    }
  }
}
