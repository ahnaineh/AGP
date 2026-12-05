/// One named part of a [SummaryTemplate], with optional guidance on what
/// belongs in it.
class SummarySection {
  const SummarySection(this.name, [this.guidance = '']);

  static const maxNameLength = 60;
  static const maxGuidanceLength = 200;

  final String name;
  final String guidance;

  Map<String, Object?> toJson() => {
    'name': name,
    if (guidance.isNotEmpty) 'guidance': guidance,
  };

  static SummarySection? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final guidance = raw['guidance'] ?? '';
    if (name is! String || guidance is! String) return null;
    return SummarySection(name, guidance);
  }

  @override
  bool operator ==(Object other) =>
      other is SummarySection &&
      other.name == name &&
      other.guidance == guidance;

  @override
  int get hashCode => Object.hash(name, guidance);
}

/// The shape of a meeting summary: named sections plus optional
/// instructions. The template only arranges the account; it never relaxes
/// the evidence rules of [MeetingSynthesisExecutor].
class SummaryTemplate {
  const SummaryTemplate({
    required this.id,
    required this.name,
    this.sections = const [],
    this.instructions = '',
    this.builtIn = false,
  });

  static const maxNameLength = 60;
  static const maxSections = 12;
  static const maxInstructionsLength = 600;

  /// The id of [general], today's free-form account.
  static const generalId = 'general';

  final String id;
  final String name;
  final List<SummarySection> sections;
  final String instructions;
  final bool builtIn;

  /// Whether this template changes the synthesis prompt at all.
  bool get structured => sections.isNotEmpty || instructions.isNotEmpty;

  /// Section headings for a new note, one per line with room to write.
  String get noteScaffold =>
      sections.isEmpty ? '' : sections.map((s) => '${s.name}:\n').join('\n');

  /// The section a block belongs to, matched on its heading. Headings may be
  /// the section name alone or the name followed by ":" or " — ".
  SummarySection? sectionFor(String heading) {
    final h = heading.trim().toLowerCase();
    for (final section in sections) {
      final name = section.name.trim().toLowerCase();
      if (h == name ||
          h.startsWith('$name:') ||
          h.startsWith('$name —') ||
          h.startsWith('$name -')) {
        return section;
      }
    }
    return null;
  }

  /// Checks the limits shared by Settings and the saved file. Returns a short
  /// message for the first problem, or null.
  static String? validate({
    required String name,
    required List<SummarySection> sections,
    String instructions = '',
  }) {
    final n = name.trim();
    if (n.isEmpty) return 'Give the template a name.';
    if (n.length > maxNameLength) {
      return 'Keep the name under $maxNameLength characters.';
    }
    if (sections.isEmpty) return 'Add at least one section.';
    if (sections.length > maxSections) {
      return 'Use at most $maxSections sections.';
    }
    final seen = <String>{};
    for (final s in sections) {
      final key = s.name.trim().toLowerCase();
      if (key.isEmpty) return 'Every section needs a name.';
      if (key.length > SummarySection.maxNameLength) {
        return 'Keep section names under ${SummarySection.maxNameLength} characters.';
      }
      if (s.guidance.length > SummarySection.maxGuidanceLength) {
        return 'Keep section guidance under ${SummarySection.maxGuidanceLength} characters.';
      }
      if (!seen.add(key)) return 'Section names must be different.';
    }
    if (instructions.length > maxInstructionsLength) {
      return 'Keep instructions under $maxInstructionsLength characters.';
    }
    return null;
  }

  SummaryTemplate copyWith({
    String? id,
    String? name,
    List<SummarySection>? sections,
    String? instructions,
    bool? builtIn,
  }) => SummaryTemplate(
    id: id ?? this.id,
    name: name ?? this.name,
    sections: sections ?? this.sections,
    instructions: instructions ?? this.instructions,
    builtIn: builtIn ?? this.builtIn,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'sections': [for (final s in sections) s.toJson()],
    if (instructions.isNotEmpty) 'instructions': instructions,
  };

  /// A saved custom template, or null if it is malformed or out of limits.
  static SummaryTemplate? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final rawSections = raw['sections'];
    final instructions = raw['instructions'] ?? '';
    if (id is! String ||
        id.isEmpty ||
        id.length > 80 ||
        name is! String ||
        rawSections is! List ||
        instructions is! String) {
      return null;
    }
    final sections = <SummarySection>[];
    for (final entry in rawSections) {
      final section = SummarySection.fromJson(entry);
      if (section == null) return null;
      sections.add(section);
    }
    if (validate(name: name, sections: sections, instructions: instructions) !=
        null) {
      return null;
    }
    return SummaryTemplate(
      id: id,
      name: name.trim(),
      sections: List.unmodifiable(sections),
      instructions: instructions.trim(),
    );
  }

  static const general = SummaryTemplate(
    id: generalId,
    name: 'General',
    builtIn: true,
  );

  static const builtIns = <SummaryTemplate>[
    general,
    SummaryTemplate(
      id: 'one-on-one',
      name: '1:1',
      builtIn: true,
      sections: [
        SummarySection('Updates', 'What each person reported since last time.'),
        SummarySection('Feedback', 'Feedback given or asked for, either way.'),
        SummarySection('Growth & goals', 'Career, skills and longer goals.'),
        SummarySection('Action items', 'Who will do what, and by when.'),
      ],
    ),
    SummaryTemplate(
      id: 'stand-up',
      name: 'Stand-up',
      builtIn: true,
      sections: [
        SummarySection('Done', 'Work finished since the last stand-up.'),
        SummarySection('Doing', 'Work planned or in progress now.'),
        SummarySection('Blockers', 'What is stuck and who can help.'),
      ],
    ),
    SummaryTemplate(
      id: 'client-call',
      name: 'Client call',
      builtIn: true,
      sections: [
        SummarySection('Requests', 'What the client asked for.'),
        SummarySection('Commitments', 'What either side promised to do.'),
        SummarySection('Risks', 'Concerns, objections and open questions.'),
        SummarySection('Next steps', 'Agreed follow-ups, owners and dates.'),
      ],
    ),
    SummaryTemplate(
      id: 'lecture',
      name: 'Lecture/class',
      builtIn: true,
      sections: [
        SummarySection('Key concepts', 'Main ideas and definitions taught.'),
        SummarySection('Examples', 'Worked examples or cases given.'),
        SummarySection('Questions', 'Questions asked and their answers.'),
        SummarySection('Assignments', 'Homework, readings and deadlines.'),
      ],
    ),
    SummaryTemplate(
      id: 'interview',
      name: 'Interview',
      builtIn: true,
      sections: [
        SummarySection('Background', 'The candidate’s experience as stated.'),
        SummarySection('Strengths', 'Strengths shown by their answers.'),
        SummarySection('Concerns', 'Gaps or concerns raised in the room.'),
        SummarySection('Next steps', 'What happens next in the process.'),
      ],
      instructions:
          'Report only what was said. Do not rate or recommend the candidate.',
    ),
    SummaryTemplate(
      id: 'project-review',
      name: 'Project review',
      builtIn: true,
      sections: [
        SummarySection('Progress', 'What shipped or moved forward.'),
        SummarySection('Decisions', 'Decisions made and why.'),
        SummarySection('Risks & issues', 'Risks, issues and dependencies.'),
        SummarySection('Next steps', 'Owners, dates and follow-ups.'),
      ],
    ),
  ];
}
