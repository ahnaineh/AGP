import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Summary templates: the built-ins, the user's own, the default, and which
/// template each meeting's summary used.
///
/// Saved in `summary-templates.json` in the workspace. Built-ins live in code
/// and cannot be changed or deleted.
class DesktopSummaryTemplates extends ChangeNotifier {
  DesktopSummaryTemplates(Directory workspace)
    : _file = File(p.join(workspace.path, fileName)) {
    _load();
  }

  /// A store that is never saved, for tests and previews.
  DesktopSummaryTemplates.inMemory() : _file = null;

  static const fileName = 'summary-templates.json';
  static const maxCustom = 50;
  static const _maxFileBytes = 256 * 1024;
  static const _maxMeetings = 5000;

  final File? _file;
  final _custom = <SummaryTemplate>[];
  final _meetings = <String, String>{};
  String _defaultId = SummaryTemplate.generalId;
  String? loadError;
  String? saveError;
  bool _closed = false;

  /// Built-ins first, then the user's templates in the order they were made.
  List<SummaryTemplate> get all => [...SummaryTemplate.builtIns, ..._custom];
  List<SummaryTemplate> get custom => List.unmodifiable(_custom);
  String get defaultId => _defaultId;
  SummaryTemplate get defaultTemplate => byId(_defaultId);

  /// The template with [id], or [SummaryTemplate.general] when it is unknown
  /// (for example a deleted custom template).
  SummaryTemplate byId(String? id) =>
      all.where((t) => t.id == id).firstOrNull ?? SummaryTemplate.general;

  bool contains(String? id) => all.any((t) => t.id == id);

  /// The id of the template this meeting's summary was last built with, if
  /// that template still exists.
  String? usedFor(String meetingId) {
    final id = _meetings[meetingId];
    return contains(id) ? id : null;
  }

  /// The template a new build of this meeting starts with.
  SummaryTemplate templateFor(String meetingId) =>
      byId(usedFor(meetingId) ?? _defaultId);

  void _load() {
    final file = _file;
    if (file == null) return;
    try {
      if (!file.existsSync()) return;
      if (file.lengthSync() > _maxFileBytes) {
        loadError = 'Saved summary templates were too large to read.';
        return;
      }
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) throw const FormatException();
      final custom = decoded['custom'];
      if (custom is List) {
        for (final raw in custom.take(maxCustom)) {
          final template = SummaryTemplate.fromJson(raw);
          if (template == null ||
              template.id == SummaryTemplate.generalId ||
              contains(template.id)) {
            continue;
          }
          _custom.add(template);
        }
      }
      final meetings = decoded['meetings'];
      if (meetings is Map) {
        for (final MapEntry(:key, :value) in meetings.entries) {
          if (key is String && value is String) _meetings[key] = value;
        }
      }
      final defaultId = decoded['default'];
      if (defaultId is String && contains(defaultId)) _defaultId = defaultId;
    } on Object {
      // Fall back to the built-ins; the file is left for the user to inspect
      // until the next change rewrites it.
      loadError = 'Saved summary templates could not be read.';
    }
  }

  Future<void> _saving = Future.value();

  /// Waits for pending writes, for tests and shutdown.
  Future<void> flush() => _saving;

  Future<void> _save() {
    if (!_closed) notifyListeners();
    final file = _file;
    if (file == null) return _saving;
    final snapshot = jsonEncode({
      'version': 1,
      'default': _defaultId,
      'custom': [for (final t in _custom) t.toJson()],
      'meetings': _meetings,
    });
    return _saving = _saving.catchError((Object _) {}).then((_) async {
      try {
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(snapshot, flush: true);
        await tmp.rename(file.path);
        saveError = null;
      } on FileSystemException {
        saveError = 'Summary templates could not be saved locally.';
        if (!_closed) notifyListeners();
      }
    });
  }

  Future<void> setDefault(String id) {
    if (!contains(id)) throw ArgumentError('Unknown template');
    if (id == _defaultId) return _saving;
    _defaultId = id;
    return _save();
  }

  /// Saves a new template and returns it. Throws [ArgumentError] with a short
  /// message when the fields are out of limits.
  Future<SummaryTemplate> create({
    required String name,
    required List<SummarySection> sections,
    String instructions = '',
  }) async {
    if (_custom.length >= maxCustom) {
      throw ArgumentError('You can keep up to $maxCustom templates.');
    }
    final template = _checked(
      SummaryTemplate(
        id: _newId(),
        name: name,
        sections: sections,
        instructions: instructions,
      ),
    );
    _custom.add(template);
    await _save();
    return template;
  }

  /// Replaces one of the user's templates. Built-ins cannot be edited.
  Future<SummaryTemplate> update(SummaryTemplate template) async {
    final index = _custom.indexWhere((t) => t.id == template.id);
    if (index < 0) throw ArgumentError('Built-in templates cannot be edited.');
    final checked = _checked(template.copyWith(builtIn: false));
    _custom[index] = checked;
    await _save();
    return checked;
  }

  /// Copies any template, built-in or not, as a new template of the user's.
  Future<SummaryTemplate> duplicate(String id) {
    final source = byId(id);
    final base = '${source.name} copy';
    var name = base;
    for (var n = 2; all.any((t) => t.name == name); n++) {
      name = '$base $n';
    }
    return create(
      name: name.length > SummaryTemplate.maxNameLength
          ? name.substring(0, SummaryTemplate.maxNameLength)
          : name,
      sections: source.sections.isEmpty
          ? const [SummarySection('Summary')]
          : source.sections,
      instructions: source.instructions,
    );
  }

  /// Deletes one of the user's templates. A default or meeting that used it
  /// falls back to General.
  Future<void> delete(String id) {
    if (SummaryTemplate.builtIns.any((t) => t.id == id)) {
      throw ArgumentError('Built-in templates cannot be deleted.');
    }
    final before = _custom.length;
    _custom.removeWhere((t) => t.id == id);
    if (_custom.length == before) return _saving;
    if (_defaultId == id) _defaultId = SummaryTemplate.generalId;
    _meetings.removeWhere((_, value) => value == id);
    return _save();
  }

  /// Records the template a meeting's summary was built with.
  Future<void> rememberFor(String meetingId, String templateId) {
    if (_meetings[meetingId] == templateId || !contains(templateId)) {
      return _saving;
    }
    _meetings.remove(meetingId);
    _meetings[meetingId] = templateId;
    while (_meetings.length > _maxMeetings) {
      _meetings.remove(_meetings.keys.first);
    }
    return _save();
  }

  /// Forgets a deleted meeting.
  Future<void> forgetMeeting(String meetingId) =>
      _meetings.remove(meetingId) == null ? _saving : _save();

  SummaryTemplate _checked(SummaryTemplate template) {
    final sections = [
      for (final s in template.sections)
        SummarySection(s.name.trim(), s.guidance.trim()),
    ];
    final instructions = template.instructions.trim();
    final problem = SummaryTemplate.validate(
      name: template.name,
      sections: sections,
      instructions: instructions,
    );
    if (problem != null) throw ArgumentError(problem);
    return template.copyWith(
      name: template.name.trim(),
      sections: List.unmodifiable(sections),
      instructions: instructions,
    );
  }

  static final _random = Random.secure();
  String _newId() {
    String id;
    do {
      id =
          'custom-${List.generate(8, (_) => _random.nextInt(16).toRadixString(16)).join()}';
    } while (contains(id));
    return id;
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
