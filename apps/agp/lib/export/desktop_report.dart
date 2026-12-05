import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';

import '../desktop_personal_memory.dart';

typedef ReportEvidence = ({
  SourceRef? source,
  NoteCitation? note,
  int? personalId,
  String? fingerprint,
  int? endUtf16,
});

final class StoredReport {
  const StoredReport(this.draft, this.createdAt, this.evidence);

  factory StoredReport.fromJson(Map<String, dynamic> json) {
    final draft = ReportDraft.parse(json['document'], checked: true);
    // Older reports could mix model-written numbers with host labels in prose.
    final verified = json['verifiedMarkers'] == true;
    final checked = verified && json['verifiedCitationGroups'] == true
        ? draft
        : draft.mapText((value) {
            final text = mapProseCitationMarkers(
              value,
              (marker) =>
                  verified && int.tryParse(marker) != null ? '[$marker]' : null,
            );
            return text.trim().isEmpty ? '(unverified)' : text;
          }, (quote) => quote.source);
    return StoredReport(checked, DateTime.parse(json['createdAt'] as String), [
      for (final value in json['evidence'] as List)
        switch (value) {
          {'source': final Map<String, dynamic> source} => (
            source: SourceRef.fromJson(source),
            note: null,
            personalId: null,
            fingerprint: null,
            endUtf16: null,
          ),
          {'note': final Map<String, dynamic> note} => (
            source: null,
            note: NoteCitation.fromJson(note),
            personalId: null,
            fingerprint: null,
            endUtf16: null,
          ),
          final Map<Object?, Object?> item &&
              {
                'personal': final int id,
                'fingerprint': final String fingerprint,
              } =>
            (
              source: null,
              note: null,
              personalId: id,
              fingerprint: fingerprint,
              endUtf16: item['end_utf16'] as int?,
            ),
          _ => throw const FormatException('Invalid report evidence.'),
        },
    ]);
  }

  final ReportDraft draft;
  final DateTime createdAt;
  final List<ReportEvidence> evidence;

  static Map<String, Object?> encode(AssistantReport report) => {
    'document': report.draft.toJson(),
    'verifiedMarkers': true,
    'verifiedCitationGroups': true,
    'createdAt': report.createdAt.toIso8601String(),
    'evidence': [
      for (final ref in report.evidence)
        {
          if (ref.transcript case final source?) 'source': source.toJson(),
          if (ref.note case final note?) 'note': note.toJson(),
          if (ref.personal case final personal?) ...{
            'personal': personal.id,
            'fingerprint': personalFingerprint(personal),
            'end_utf16': ?personal.endUtf16,
          },
        },
    ],
  };
}
