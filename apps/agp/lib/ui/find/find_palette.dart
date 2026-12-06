import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/agp_theme_tokens.dart';

/// Groups shown in the find palette, in display order.
enum FindGroup {
  actions('Actions'),
  meetings('Meetings'),
  transcripts('In transcripts'),
  chats('Chats'),
  ask('Ask');

  const FindGroup(this.label);
  final String label;
}

/// One row in the find palette.
@immutable
class FindItem {
  const FindItem({
    required this.group,
    required this.title,
    required this.icon,
    required this.onSelected,
    this.subtitle,
    this.detail,
    this.shortcut,
    this.keywords = const [],
    this.enabled = true,
  });

  final FindGroup group;
  final String title;
  final String? subtitle;

  /// Short trailing label, such as a speaker and timestamp.
  final String? detail;

  /// Keyboard shortcut hint shown on the right, such as `Ctrl+,`.
  final String? shortcut;
  final IconData icon;

  /// Extra words that match this item, such as `preferences` for Settings.
  final List<String> keywords;
  final bool enabled;

  /// Runs after the palette has closed.
  final FutureOr<void> Function() onSelected;

  /// Whether every word of [query] appears in this item's text.
  bool matches(String query) {
    final words = _words(query);
    if (words.isEmpty) return true;
    final haystack = [
      title,
      subtitle ?? '',
      ...keywords,
    ].join(' ').toLowerCase();
    return words.every(haystack.contains);
  }

  /// Lower is better: title prefix, then word prefix, then anywhere.
  int rank(String query) {
    final q = query.trim().toLowerCase();
    final t = title.toLowerCase();
    if (q.isEmpty) return 0;
    if (t.startsWith(q)) return 0;
    if (t.contains(' $q')) return 1;
    if (t.contains(q)) return 2;
    return 3;
  }
}

List<String> _words(String query) => query
    .toLowerCase()
    .split(RegExp(r'\s+'))
    .where((word) => word.isNotEmpty)
    .toList();

/// What the palette searches.
@immutable
class FindSources {
  const FindSources({
    this.actions = const [],
    this.meetings = const [],
    this.chats = const [],
    this.transcripts,
    this.ask,
  });

  /// App actions and navigation. All are listed when the query is empty.
  final List<FindItem> actions;

  /// Meetings, newest first. Matched by title.
  final List<FindItem> meetings;

  /// Chat questions, newest first. Matched by question and answer text.
  final List<FindItem> chats;

  /// Looks up words inside meeting transcripts. Runs after a short pause.
  final Future<List<FindItem>> Function(String query)? transcripts;

  /// Builds the "ask Duo" row for a typed query.
  final FindItem Function(String query)? ask;
}

/// Shortcut label for the palette on the current platform.
String findShortcutLabel(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ? '⌘K' : 'Ctrl+K';

/// Cuts [content] around the first match of [query].
String findExcerpt(String content, String query) {
  final cleaned = content.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (query.isEmpty) return cleaned;
  final idx = cleaned.toLowerCase().indexOf(query.toLowerCase());
  if (idx < 0 || cleaned.length <= 160) return cleaned;
  final start = (idx - 48).clamp(0, cleaned.length);
  final end = (idx + query.length + 96).clamp(0, cleaned.length);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < cleaned.length ? '…' : '';
  return '$prefix${cleaned.substring(start, end)}$suffix';
}

/// Opens the find palette. Runs the chosen item after the palette closes.
///
/// A second call while the palette is open does nothing.
Future<void> showFindPalette(
  BuildContext context,
  FindSources sources, {
  String initialQuery = '',
  String hintText = FindPalette.defaultHint,
  int transcriptLimit = FindPalette.groupLimit,
  bool allMeetings = false,
  int minTranscriptQuery = FindPalette.defaultMinTranscriptQuery,
}) async {
  if (_FindPaletteState._open > 0) return;
  final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final chosen = await showGeneralDialog<FindItem>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close find',
    barrierColor: Colors.black.withValues(alpha: 0.28),
    transitionDuration: reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 140),
    pageBuilder: (context, _, _) => FindPalette(
      sources: sources,
      initialQuery: initialQuery,
      hintText: hintText,
      transcriptLimit: transcriptLimit,
      allMeetings: allMeetings,
      minTranscriptQuery: minTranscriptQuery,
    ),
    transitionBuilder: (context, animation, _, child) {
      if (reduceMotion) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, -0.015),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
  if (chosen != null) await chosen.onSelected();
}

/// Command-palette style search over actions, meetings, transcripts and chats.
///
/// Up and Down move the highlight, Enter opens it and Escape closes.
class FindPalette extends StatefulWidget {
  const FindPalette({
    super.key,
    required this.sources,
    this.initialQuery = '',
    this.hintText = defaultHint,
    this.transcriptLimit = groupLimit,
    this.allMeetings = false,
    this.minTranscriptQuery = defaultMinTranscriptQuery,
  });

  /// The search box hint for the full palette.
  static const defaultHint = 'Search or ask';

  /// Rows shown per group, so one group cannot crowd out the others.
  static const groupLimit = 6;

  /// Most transcript matches a transcript-only search shows, as the old
  /// transcript search panel did.
  static const allTranscriptMatches = 100;

  /// Shortest query the full palette sends to transcript search, so one
  /// typed letter does not search every transcript.
  static const defaultMinTranscriptQuery = 2;

  final FindSources sources;
  final String initialQuery;

  /// Names what this palette searches, for scoped opens such as
  /// "Search transcripts…".
  final String hintText;

  /// Transcript rows shown. The full palette keeps [groupLimit]; a
  /// transcript-only search shows every match up to
  /// [allTranscriptMatches].
  final int transcriptLimit;

  /// Lists every matching meeting, before and after typing, instead of a
  /// few per group. For the meeting-only "Find a meeting…" search.
  final bool allMeetings;

  /// Shortest trimmed query that runs transcript search. The full palette
  /// keeps [defaultMinTranscriptQuery]; a transcript-only search passes 1,
  /// so a single letter or CJK character still finds matches.
  final int minTranscriptQuery;

  /// Debounce before transcript search runs.
  static const transcriptDelay = Duration(milliseconds: 180);

  @override
  State<FindPalette> createState() => _FindPaletteState();
}

class _FindPaletteState extends State<FindPalette> {
  /// Palettes currently mounted; a second Ctrl+K does not stack another.
  static int _open = 0;

  static const _emptyQueryLimit = 5;
  static const _groupLimit = FindPalette.groupLimit;

  late final TextEditingController _query = TextEditingController(
    text: widget.initialQuery,
  );
  final FocusNode _focus = FocusNode(debugLabel: 'find-palette');
  final ScrollController _scroll = ScrollController();
  final GlobalKey _selectedKey = GlobalKey();

  Timer? _debounce;
  int _generation = 0;
  List<FindItem> _transcriptHits = const [];
  String _transcriptQuery = '';
  bool _searching = false;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _open++;
    if (widget.initialQuery.trim().isNotEmpty) _scheduleTranscripts();
  }

  @override
  void dispose() {
    _open--;
    _debounce?.cancel();
    _query.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed(String _) {
    setState(() => _index = 0);
    // The selection resets to the first row, so show it.
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _scheduleTranscripts();
  }

  void _scheduleTranscripts() {
    _debounce?.cancel();
    final search = widget.sources.transcripts;
    final text = _query.text.trim();
    final generation = ++_generation;
    if (search == null || text.length < widget.minTranscriptQuery) {
      setState(() {
        _transcriptHits = const [];
        _transcriptQuery = '';
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(FindPalette.transcriptDelay, () async {
      List<FindItem> hits;
      try {
        hits = await search(text);
      } catch (_) {
        hits = const [];
      }
      if (!mounted || generation != _generation) return;
      // Transcript rows insert above chats and Ask, so keep the highlighted
      // item selected by identity rather than by position.
      final before = _results();
      final selected = _index < before.length ? before[_index] : null;
      setState(() {
        _transcriptHits = hits;
        _transcriptQuery = text;
        _searching = false;
        if (selected != null) {
          final after = _results().indexWhere(
            (item) =>
                identical(item, selected) ||
                (item.group == selected.group &&
                    item.title == selected.title &&
                    item.subtitle == selected.subtitle),
          );
          if (after >= 0) _index = after;
        }
      });
      // Rows were inserted above the selection; keep it on screen.
      if (selected != null && _index > 0) {
        _revealSelected(1, _results().length, retry: true);
      }
    });
  }

  List<FindItem> _results() {
    final query = _query.text.trim();
    final sources = widget.sources;
    List<FindItem> pick(List<FindItem> items, int limit) {
      final matched = items.where((item) => item.matches(query)).toList();
      if (query.isNotEmpty) {
        // Stable sort keeps newest-first order inside each rank.
        mergeSort(matched, compare: (a, b) => a.rank(query) - b.rank(query));
      }
      return matched.take(limit).toList();
    }

    final meetingLimit = widget.allMeetings ? sources.meetings.length : null;
    if (query.isEmpty) {
      return [
        ...sources.actions,
        ...pick(sources.meetings, meetingLimit ?? _emptyQueryLimit),
        ...pick(sources.chats, _emptyQueryLimit),
      ];
    }
    return [
      ...pick(sources.actions, _groupLimit),
      ...pick(sources.meetings, meetingLimit ?? _groupLimit),
      if (_transcriptQuery == query)
        ..._transcriptHits.take(widget.transcriptLimit),
      ...pick(sources.chats, _groupLimit),
      if (sources.ask case final ask?) ask(query),
    ];
  }

  void _move(int delta, int count) {
    if (count == 0) return;
    setState(() => _index = (_index + delta) % count);
    _revealSelected(delta, count, retry: true);
  }

  void _revealSelected(int delta, int count, {required bool retry}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final context = _selectedKey.currentContext;
      if (context != null) {
        Scrollable.ensureVisible(
          context,
          alignmentPolicy: delta > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
        return;
      }
      // The row is outside the built range, e.g. after wrapping around.
      // Jump to the nearer end so it gets built, then reveal it.
      if (!retry || !_scroll.hasClients) return;
      final position = _scroll.position;
      _scroll.jumpTo(
        _index < count / 2
            ? position.minScrollExtent
            : position.maxScrollExtent,
      );
      _revealSelected(delta, count, retry: false);
    });
  }

  void _chooseAt(List<FindItem> results) {
    if (_index < results.length) _choose(results[_index]);
  }

  void _choose(FindItem item) {
    if (!item.enabled) return;
    Navigator.of(context).pop(item);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final results = _results();
    final count = results.length;
    if (_index >= count) _index = count == 0 ? 0 : count - 1;
    final size = MediaQuery.sizeOf(context);
    final width = (size.width - 32).clamp(280.0, 600.0);
    final query = _query.text.trim();

    final rows = <Widget>[];
    FindGroup? group;
    for (var i = 0; i < results.length; i++) {
      final item = results[i];
      if (item.group != group) {
        group = item.group;
        if (group != FindGroup.ask) {
          rows.add(_GroupHeader(label: group.label));
        }
      }
      rows.add(
        _FindRow(
          key: i == _index ? _selectedKey : null,
          item: item,
          selected: i == _index,
          onHover: () {
            if (_index != i) setState(() => _index = i);
          },
          onTap: () => _choose(item),
        ),
      );
    }

    final status = _searching && query.length >= 2
        ? 'Searching transcripts…'
        : count == 0
        ? 'No matches for “$query”.'
        : null;

    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.only(top: (size.height * 0.12).clamp(16.0, 96.0)),
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: 'Find',
          child: Material(
            color: tokens.surfaceElevated,
            elevation: 12,
            shadowColor: Colors.black.withValues(alpha: 0.22),
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.radiusLg),
              side: BorderSide(color: tokens.borderStrong),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: width,
                minWidth: width,
                maxHeight: (size.height * 0.7).clamp(220.0, 560.0),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                          _move(1, count),
                      const SingleActivator(LogicalKeyboardKey.enter): () =>
                          _chooseAt(results),
                      const SingleActivator(
                        LogicalKeyboardKey.numpadEnter,
                      ): () =>
                          _chooseAt(results),
                      const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                          _move(-1, count),
                      const SingleActivator(LogicalKeyboardKey.tab): () =>
                          _move(1, count),
                      const SingleActivator(
                        LogicalKeyboardKey.tab,
                        shift: true,
                      ): () =>
                          _move(-1, count),
                      const SingleActivator(
                        LogicalKeyboardKey.keyK,
                        control: true,
                      ): () => Navigator.of(context)
                          .pop(),
                      const SingleActivator(
                        LogicalKeyboardKey.keyK,
                        meta: true,
                      ): () => Navigator.of(context)
                          .pop(),
                    },
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        tokens.spaceMd,
                        tokens.spaceSm,
                        tokens.spaceSm,
                        tokens.spaceSm,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.search_rounded,
                            size: 19,
                            color: tokens.textMuted,
                          ),
                          SizedBox(width: tokens.spaceSm),
                          Expanded(
                            child: TextField(
                              controller: _query,
                              focusNode: _focus,
                              autofocus: true,
                              onChanged: _changed,
                              onSubmitted: (_) => _chooseAt(results),
                              textInputAction: TextInputAction.go,
                              style: theme.textTheme.bodyLarge,
                              decoration: InputDecoration(
                                isDense: true,
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                hintText: widget.hintText,
                                hintStyle: theme.textTheme.bodyLarge?.copyWith(
                                  color: tokens.textMuted,
                                ),
                              ),
                            ),
                          ),
                          _KeyHint(label: 'Esc'),
                        ],
                      ),
                    ),
                  ),
                  Divider(height: 1, color: tokens.borderSubtle),
                  Flexible(
                    child: rows.isEmpty
                        ? const SizedBox.shrink()
                        : ListView(
                            controller: _scroll,
                            shrinkWrap: true,
                            padding: EdgeInsets.symmetric(
                              vertical: tokens.spaceXs,
                            ),
                            children: rows,
                          ),
                  ),
                  if (status != null)
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: tokens.spaceMd,
                        vertical: tokens.spaceSm,
                      ),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          status,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                      ),
                    ),
                  Divider(height: 1, color: tokens.borderSubtle),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: tokens.spaceMd,
                      vertical: tokens.spaceXs + 2,
                    ),
                    child: DefaultTextStyle.merge(
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                      child: Row(
                        children: [
                          _KeyHint(label: '↑↓'),
                          const SizedBox(width: 6),
                          const Text('Move'),
                          SizedBox(width: tokens.spaceMd),
                          _KeyHint(label: 'Enter'),
                          const SizedBox(width: 6),
                          const Text('Open'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        tokens.spaceMd,
        tokens.spaceSm,
        tokens.spaceMd,
        tokens.spaceXs,
      ),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: tokens.textMuted,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
        ),
      ),
    );
  }
}

class _FindRow extends StatelessWidget {
  const _FindRow({
    super.key,
    required this.item,
    required this.selected,
    required this.onHover,
    required this.onTap,
  });

  final FindItem item;
  final bool selected;
  final VoidCallback onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final foreground = item.enabled ? tokens.textPrimary : tokens.textMuted;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: tokens.spaceXs + 2),
      child: Semantics(
        button: true,
        selected: selected,
        enabled: item.enabled,
        child: MouseRegion(
          onHover: (_) => onHover(),
          child: Material(
            color: selected ? tokens.surfaceSelected : Colors.transparent,
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            child: InkWell(
              canRequestFocus: false,
              onTap: item.enabled ? onTap : null,
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              hoverColor: Colors.transparent,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: tokens.spaceSm,
                  vertical: tokens.spaceXs + 2,
                ),
                child: Row(
                  children: [
                    Icon(
                      item.icon,
                      size: 17,
                      color: selected ? tokens.accent : tokens.textSecondary,
                    ),
                    SizedBox(width: tokens.spaceSm + 2),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: foreground,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (item.subtitle case final subtitle?)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (item.detail case final detail?) ...[
                      SizedBox(width: tokens.spaceSm),
                      Text(
                        detail,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.accent,
                        ),
                      ),
                    ],
                    if (item.shortcut case final shortcut?) ...[
                      SizedBox(width: tokens.spaceSm),
                      _KeyHint(label: shortcut),
                    ],
                    if (selected) ...[
                      SizedBox(width: tokens.spaceSm),
                      Icon(
                        Icons.keyboard_return_rounded,
                        size: 14,
                        color: tokens.textMuted,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyHint extends StatelessWidget {
  const _KeyHint({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: tokens.surfaceSubtle,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: tokens.borderSubtle),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: tokens.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
