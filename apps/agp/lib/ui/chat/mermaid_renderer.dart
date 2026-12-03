import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';

// ---------------------------------------------------------------------------
// 1. Mermaid Diagram AST & Pure-Dart Parser
// ---------------------------------------------------------------------------

/// High-level Mermaid diagram family recognized by [parseMermaidDiagram].
enum MermaidDiagramKind { flowchart, sequence, state, unsupported }

/// Layout orientation for flowcharts and state diagrams.
enum MermaidDirection { td, bt, lr, rl }

/// Visual node shape in a Mermaid flowchart.
enum MermaidNodeShape {
  rect,
  rounded,
  stadium,
  diamond,
  circle,
  subroutine,
  cylinder,
}

/// Visual edge stroke style in a Mermaid flowchart.
enum MermaidEdgeStyle { solid, dashed, thick, invisible }

/// Note attachment position in a Mermaid sequence diagram.
enum MermaidNotePosition { over, leftOf, rightOf }

/// Base AST type returned by [parseMermaidDiagram].
sealed class MermaidDiagram {
  const MermaidDiagram({this.title});

  final String? title;

  MermaidDiagramKind get kind;
}

/// A parsed node in a Mermaid flowchart.
@immutable
class MermaidFlowNode {
  const MermaidFlowNode({
    required this.id,
    required this.label,
    this.shape = MermaidNodeShape.rect,
    this.subgraphId,
  });

  final String id;
  final String label;
  final MermaidNodeShape shape;
  final String? subgraphId;
}

/// A parsed edge in a Mermaid flowchart.
@immutable
class MermaidFlowEdge {
  const MermaidFlowEdge({
    required this.from,
    required this.to,
    this.label,
    this.style = MermaidEdgeStyle.solid,
    this.hasArrow = true,
    this.bidirectional = false,
  });

  final String from;
  final String to;
  final String? label;
  final MermaidEdgeStyle style;
  final bool hasArrow;
  final bool bidirectional;
}

/// A parsed `subgraph ... end` group in a Mermaid flowchart.
@immutable
class MermaidSubgraph {
  const MermaidSubgraph({
    required this.id,
    required this.title,
    required this.nodeIds,
  });

  final String id;
  final String title;
  final List<String> nodeIds;
}

/// Parsed Mermaid flowchart (`flowchart TD/LR/...` or `graph TD/LR/...`).
final class MermaidFlowchartDiagram extends MermaidDiagram {
  const MermaidFlowchartDiagram({
    required this.direction,
    required this.nodes,
    required this.edges,
    this.subgraphs = const <MermaidSubgraph>[],
    super.title,
  });

  final MermaidDirection direction;
  final List<MermaidFlowNode> nodes;
  final List<MermaidFlowEdge> edges;
  final List<MermaidSubgraph> subgraphs;

  @override
  MermaidDiagramKind get kind => MermaidDiagramKind.flowchart;
}

/// A participant or actor in a Mermaid sequence diagram.
@immutable
class MermaidParticipant {
  const MermaidParticipant({
    required this.id,
    required this.label,
    this.isActor = false,
  });

  final String id;
  final String label;
  final bool isActor;
}

/// An event row inside a Mermaid sequence diagram.
sealed class MermaidSequenceItem {
  const MermaidSequenceItem();
}

/// A message arrow between two participants (or a self-call).
final class MermaidSequenceMessage extends MermaidSequenceItem {
  const MermaidSequenceMessage({
    required this.from,
    required this.to,
    required this.label,
    this.dashed = false,
    this.hasArrow = true,
  });

  final String from;
  final String to;
  final String label;
  final bool dashed;
  final bool hasArrow;

  bool get isSelf => from == to;
}

/// A `Note over / left of / right of` callout in a sequence diagram.
final class MermaidSequenceNote extends MermaidSequenceItem {
  const MermaidSequenceNote({
    required this.position,
    required this.participants,
    required this.text,
  });

  final MermaidNotePosition position;
  final List<String> participants;
  final String text;
}

/// Parsed Mermaid sequence diagram (`sequenceDiagram`).
final class MermaidSequenceDiagram extends MermaidDiagram {
  const MermaidSequenceDiagram({
    required this.participants,
    required this.items,
    super.title,
  });

  final List<MermaidParticipant> participants;
  final List<MermaidSequenceItem> items;

  @override
  MermaidDiagramKind get kind => MermaidDiagramKind.sequence;
}

/// A state node inside a Mermaid state diagram.
@immutable
class MermaidStateNode {
  const MermaidStateNode({
    required this.id,
    required this.label,
    this.isStart = false,
    this.isEnd = false,
    this.descriptions = const <String>[],
  });

  final String id;
  final String label;
  final bool isStart;
  final bool isEnd;
  final List<String> descriptions;
}

/// A transition edge in a Mermaid state diagram.
@immutable
class MermaidStateTransition {
  const MermaidStateTransition({
    required this.from,
    required this.to,
    this.label,
  });

  final String from;
  final String to;
  final String? label;
}

/// Parsed Mermaid state diagram (`stateDiagram-v2` or `stateDiagram`).
final class MermaidStateDiagram extends MermaidDiagram {
  const MermaidStateDiagram({
    required this.direction,
    required this.states,
    required this.transitions,
    super.title,
  });

  final MermaidDirection direction;
  final List<MermaidStateNode> states;
  final List<MermaidStateTransition> transitions;

  @override
  MermaidDiagramKind get kind => MermaidDiagramKind.state;
}

/// Fallback AST node when a Mermaid diagram type or syntax is unsupported.
final class MermaidUnsupportedDiagram extends MermaidDiagram {
  const MermaidUnsupportedDiagram({
    required this.rawSource,
    required this.reason,
    this.detectedHeader,
    super.title,
  });

  final String rawSource;
  final String reason;
  final String? detectedHeader;

  @override
  MermaidDiagramKind get kind => MermaidDiagramKind.unsupported;
}

/// Extracts an optional `title` from YAML frontmatter (`---\ntitle: ...\n---`)
/// or a leading `accTitle:` directive in [rawSource].
String? extractMermaidTitle(String rawSource) {
  final normalized = rawSource.replaceAll('\r\n', '\n').trim();
  if (normalized.startsWith('---')) {
    final end = normalized.indexOf('\n---', 3);
    if (end != -1) {
      final frontmatter = normalized.substring(3, end);
      final match = RegExp(
        r'^\s*title\s*:\s*(.+)$',
        multiLine: true,
        caseSensitive: false,
      ).firstMatch(frontmatter);
      if (match != null) {
        final t = _unquote(match.group(1)!.trim());
        if (t.isNotEmpty) return t;
      }
    }
  }
  final accMatch = RegExp(
    r'^\s*accTitle\s*:\s*(.+)$',
    multiLine: true,
    caseSensitive: false,
  ).firstMatch(normalized);
  if (accMatch != null) {
    final t = _unquote(accMatch.group(1)!.trim());
    if (t.isNotEmpty) return t;
  }
  return null;
}

/// Parses raw Mermaid text into a typed [MermaidDiagram].
///
/// Supports:
/// - Flowcharts (`flowchart TD/TB/LR/RL/BT`, `graph TD/TB/LR/RL/BT`)
/// - Sequence diagrams (`sequenceDiagram`)
/// - State diagrams (`stateDiagram-v2`, `stateDiagram`)
///
/// Unsupported diagram families or empty sources return
/// [MermaidUnsupportedDiagram] instead of throwing.
MermaidDiagram parseMermaidDiagram(String rawSource) {
  final title = extractMermaidTitle(rawSource);
  final lines = _preprocessLines(rawSource);
  if (lines.isEmpty) {
    return MermaidUnsupportedDiagram(
      rawSource: rawSource.trim(),
      reason: 'Empty Mermaid diagram source.',
      title: title,
    );
  }

  final header = lines.first;
  final body = lines.sublist(1);

  try {
    final flowMatch = RegExp(
      r'^(?:flowchart|graph)(?:\s+(TD|TB|BT|LR|RL))?\s*$',
      caseSensitive: false,
    ).firstMatch(header);
    if (flowMatch != null) {
      final dir = _parseDirection(flowMatch.group(1));
      return _parseFlowchart(body, dir, rawSource, title);
    }

    if (RegExp(r'^sequenceDiagram\b', caseSensitive: false).hasMatch(header)) {
      return _parseSequenceDiagram(body, rawSource, title);
    }

    if (RegExp(
      r'^stateDiagram(?:-v2)?\b',
      caseSensitive: false,
    ).hasMatch(header)) {
      return _parseStateDiagram(body, rawSource, title);
    }
  } on _MermaidRenderLimit {
    return MermaidUnsupportedDiagram(
      rawSource: rawSource.trim(),
      reason: 'Too large to render.',
      title: title,
    );
  }

  final detectedHeader = header.split(RegExp(r'\s+')).first;
  return MermaidUnsupportedDiagram(
    rawSource: rawSource.trim(),
    detectedHeader: detectedHeader,
    reason:
        'Diagram type "$detectedHeader" is not yet rendered natively. '
        'Supported types: flowchart/graph, sequenceDiagram, and stateDiagram.',
    title: title,
  );
}

const _maxMermaidNodes = 500;
const _maxMermaidEdges = 2000;

class _MermaidRenderLimit implements Exception {
  const _MermaidRenderLimit();
}

List<String> _preprocessLines(String rawSource) {
  var text = rawSource.replaceAll('\r\n', '\n').trim();
  // Strip optional YAML frontmatter block.
  if (text.startsWith('---')) {
    final end = text.indexOf('\n---', 3);
    if (end != -1) {
      text = text.substring(end + 4).trim();
    }
  }
  // Strip optional %%{init: ...}%% directives.
  text = text.replaceAll(RegExp(r'%%\{[\s\S]*?\}%%'), '');

  final out = <String>[];
  for (final rawLine in text.split('\n')) {
    final stripped = _stripComment(rawLine).trim();
    if (stripped.isEmpty) continue;
    // Skip accessibility directives after title extraction.
    if (RegExp(
      r'^acc(?:Title|Descr)\b',
      caseSensitive: false,
    ).hasMatch(stripped)) {
      continue;
    }
    // Split semicolon-separated statements outside quotes/brackets.
    for (final stmt in _splitStatements(stripped)) {
      final s = stmt.trim();
      if (s.isNotEmpty) out.add(s);
    }
  }
  return out;
}

String _stripComment(String line) {
  var inDouble = false;
  var inSingle = false;
  for (var i = 0; i < line.length - 1; i++) {
    final c = line[i];
    if (c == '"' && !inSingle) {
      inDouble = !inDouble;
    } else if (c == "'" && !inDouble) {
      inSingle = !inSingle;
    } else if (!inDouble && !inSingle && c == '%' && line[i + 1] == '%') {
      return line.substring(0, i);
    }
  }
  return line;
}

List<String> _splitStatements(String line) {
  final parts = <String>[];
  final buf = StringBuffer();
  var inDouble = false;
  var inSingle = false;
  var parenDepth = 0;
  var bracketDepth = 0;
  var braceDepth = 0;

  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"' && !inSingle) {
      inDouble = !inDouble;
    } else if (c == "'" && !inDouble) {
      inSingle = !inSingle;
    } else if (!inDouble && !inSingle) {
      if (c == '(') parenDepth++;
      if (c == ')' && parenDepth > 0) parenDepth--;
      if (c == '[') bracketDepth++;
      if (c == ']' && bracketDepth > 0) bracketDepth--;
      if (c == '{') braceDepth++;
      if (c == '}' && braceDepth > 0) braceDepth--;
      if (c == ';' && parenDepth == 0 && bracketDepth == 0 && braceDepth == 0) {
        parts.add(buf.toString());
        buf.clear();
        continue;
      }
    }
    buf.write(c);
  }
  if (buf.isNotEmpty) parts.add(buf.toString());
  return parts;
}

MermaidDirection _parseDirection(String? raw) =>
    switch (raw?.trim().toUpperCase()) {
      'LR' => MermaidDirection.lr,
      'RL' => MermaidDirection.rl,
      'BT' => MermaidDirection.bt,
      _ => MermaidDirection.td,
    };

String _unquote(String raw) {
  var s = raw.trim();
  if (s.length >= 2 &&
      ((s.startsWith('"') && s.endsWith('"')) ||
          (s.startsWith("'") && s.endsWith("'")))) {
    s = s.substring(1, s.length - 1);
  }
  return _cleanMermaidLabel(s);
}

String _cleanMermaidLabel(String raw) {
  var s = raw.trim();
  s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(r'\n', '\n');
  s = s
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ');
  return s.trim();
}

// ---------------------------------------------------------------------------
// Flowchart parser
// ---------------------------------------------------------------------------

class _MutableFlowNode {
  _MutableFlowNode({
    required this.id,
    required this.label,
    this.shape = MermaidNodeShape.rect,
    this.hasExplicitShape = false,
    this.subgraphId,
  });

  final String id;
  String label;
  MermaidNodeShape shape;
  bool hasExplicitShape;
  String? subgraphId;
}

class _MutableSubgraph {
  _MutableSubgraph({required this.id, required this.title});

  final String id;
  final String title;
  final List<String> nodeIds = <String>[];
}

class _ParsedNodeToken {
  const _ParsedNodeToken({
    required this.id,
    required this.label,
    required this.shape,
    required this.hasExplicitShape,
    required this.endIndex,
  });

  final String id;
  final String label;
  final MermaidNodeShape shape;
  final bool hasExplicitShape;
  final int endIndex;
}

class _ParsedEdgeOp {
  const _ParsedEdgeOp({
    required this.style,
    required this.hasArrow,
    required this.bidirectional,
    required this.label,
    required this.endIndex,
  });

  final MermaidEdgeStyle style;
  final bool hasArrow;
  final bool bidirectional;
  final String? label;
  final int endIndex;
}

MermaidDiagram _parseFlowchart(
  List<String> lines,
  MermaidDirection initialDir,
  String rawSource,
  String? title,
) {
  var direction = initialDir;
  final nodesById = <String, _MutableFlowNode>{};
  final nodeOrder = <String>[];
  final edges = <MermaidFlowEdge>[];
  final subgraphs = <_MutableSubgraph>[];
  final subgraphStack = <_MutableSubgraph>[];
  var autoSubgraphIdx = 0;

  void registerNode(_ParsedNodeToken tok) {
    final currentSub = subgraphStack.isEmpty ? null : subgraphStack.last;
    final existing = nodesById[tok.id];
    if (existing == null) {
      if (nodesById.length == _maxMermaidNodes) {
        throw const _MermaidRenderLimit();
      }
      nodesById[tok.id] = _MutableFlowNode(
        id: tok.id,
        label: tok.label,
        shape: tok.shape,
        hasExplicitShape: tok.hasExplicitShape,
        subgraphId: currentSub?.id,
      );
      nodeOrder.add(tok.id);
    } else {
      if (tok.hasExplicitShape) {
        existing.label = tok.label;
        existing.shape = tok.shape;
        existing.hasExplicitShape = true;
      }
      existing.subgraphId ??= currentSub?.id;
    }
    if (currentSub != null && !currentSub.nodeIds.contains(tok.id)) {
      currentSub.nodeIds.add(tok.id);
    }
  }

  for (final line in lines) {
    // Subgraph start
    final subMatch = RegExp(
      r'^subgraph\b\s*(.*)$',
      caseSensitive: false,
    ).firstMatch(line);
    if (subMatch != null) {
      final rest = subMatch.group(1)!.trim();
      String id;
      String subTitle;
      final idTitleMatch = RegExp(r'^([A-Za-z0-9_.-]+)\s*\[(.+)\]$')
          .firstMatch(rest);
      if (idTitleMatch != null) {
        id = idTitleMatch.group(1)!;
        subTitle = _unquote(idTitleMatch.group(2)!);
      } else if (rest.isEmpty) {
        autoSubgraphIdx++;
        id = 'sg_$autoSubgraphIdx';
        subTitle = 'Group $autoSubgraphIdx';
      } else {
        autoSubgraphIdx++;
        subTitle = _unquote(rest);
        id = RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(rest)
            ? rest
            : 'sg_$autoSubgraphIdx';
      }
      final sg = _MutableSubgraph(id: id, title: subTitle);
      subgraphs.add(sg);
      subgraphStack.add(sg);
      continue;
    }

    if (line.toLowerCase() == 'end') {
      if (subgraphStack.isNotEmpty) {
        subgraphStack.removeLast();
      }
      continue;
    }

    // Direction override inside top-level chart
    final dirMatch = RegExp(
      r'^direction\s+(TD|TB|BT|LR|RL)$',
      caseSensitive: false,
    ).firstMatch(line);
    if (dirMatch != null) {
      if (subgraphStack.isEmpty) {
        direction = _parseDirection(dirMatch.group(1));
      }
      continue;
    }

    // Ignore styling/interaction directives cleanly.
    if (RegExp(
      r'^(?:style|classDef|class|click|linkStyle)\b',
      caseSensitive: false,
    ).hasMatch(line)) {
      continue;
    }

    // Parse chained node / edge expressions, supporting `&` multi-node groups.
    final parsed = _parseFlowLine(line, registerNode, edges);
    if (!parsed) {
      // Unrecognized directive line — ignore gracefully rather than failing.
      continue;
    }
  }

  if (nodeOrder.isEmpty) {
    return MermaidUnsupportedDiagram(
      rawSource: rawSource.trim(),
      detectedHeader: 'flowchart',
      reason: 'No flowchart nodes were recognized in this diagram.',
      title: title,
    );
  }

  return MermaidFlowchartDiagram(
    direction: direction,
    title: title,
    nodes: [
      for (final id in nodeOrder)
        MermaidFlowNode(
          id: id,
          label: nodesById[id]!.label,
          shape: nodesById[id]!.shape,
          subgraphId: nodesById[id]!.subgraphId,
        ),
    ],
    edges: edges,
    subgraphs: [
      for (final sg in subgraphs)
        if (sg.nodeIds.isNotEmpty)
          MermaidSubgraph(
            id: sg.id,
            title: sg.title,
            nodeIds: List<String>.unmodifiable(sg.nodeIds),
          ),
    ],
  );
}

bool _parseFlowLine(
  String line,
  void Function(_ParsedNodeToken token) registerNode,
  List<MermaidFlowEdge> edges,
) {
  var pos = 0;
  final len = line.length;

  void skipSpaces() {
    while (pos < len && line[pos].trim().isEmpty) {
      pos++;
    }
  }

  List<_ParsedNodeToken>? readNodeGroup() {
    final group = <_ParsedNodeToken>[];
    while (true) {
      skipSpaces();
      final tok = _readNodeToken(line, pos);
      if (tok == null) {
        return group.isEmpty ? null : group;
      }
      group.add(tok);
      registerNode(tok);
      pos = tok.endIndex;
      skipSpaces();
      if (pos < len && line[pos] == '&') {
        pos++;
        continue;
      }
      break;
    }
    return group;
  }

  var prevGroup = readNodeGroup();
  if (prevGroup == null) return false;

  while (true) {
    skipSpaces();
    if (pos >= len) break;
    final op = _readEdgeOperator(line, pos);
    if (op == null) break;
    pos = op.endIndex;
    final nextGroup = readNodeGroup();
    if (nextGroup == null) break;
    if (prevGroup!.length >
        (_maxMermaidEdges - edges.length) ~/ nextGroup.length) {
      throw const _MermaidRenderLimit();
    }
    for (final src in prevGroup) {
      for (final dst in nextGroup) {
        edges.add(
          MermaidFlowEdge(
            from: src.id,
            to: dst.id,
            label: op.label,
            style: op.style,
            hasArrow: op.hasArrow,
            bidirectional: op.bidirectional,
          ),
        );
      }
    }
    prevGroup = nextGroup;
  }

  return true;
}

_ParsedNodeToken? _readNodeToken(String line, int start) {
  final len = line.length;
  var pos = start;
  while (pos < len && line[pos].trim().isEmpty) {
    pos++;
  }
  if (pos >= len) return null;

  // Read node ID: alphanumeric, underscore, hyphen (not followed by edge op), dot.
  final idBuf = StringBuffer();
  while (pos < len) {
    final ch = line[pos];
    if (_isNodeIdChar(ch)) {
      // Stop before edge sequences like `-->`, `---`, `-.->`, `==>`, `~~~`.
      if (ch == '-' &&
          pos + 1 < len &&
          (line[pos + 1] == '-' ||
              line[pos + 1] == '>' ||
              line[pos + 1] == '.')) {
        break;
      }
      idBuf.write(ch);
      pos++;
    } else {
      break;
    }
  }
  final id = idBuf.toString().trim();
  if (id.isEmpty) return null;

  // Optional shape + label immediately following ID.
  if (pos < len) {
    final shapeSpec = _tryReadNodeShape(line, pos);
    if (shapeSpec != null) {
      // Skip optional :::className shorthand after node shape.
      var endPos = shapeSpec.endIndex;
      if (endPos + 3 <= len && line.startsWith(':::', endPos)) {
        endPos += 3;
        while (endPos < len && _isNodeIdChar(line[endPos])) {
          endPos++;
        }
      }
      return _ParsedNodeToken(
        id: id,
        label: shapeSpec.label.isEmpty ? id : shapeSpec.label,
        shape: shapeSpec.shape,
        hasExplicitShape: true,
        endIndex: endPos,
      );
    }
  }

  // Skip optional :::className shorthand on bare ID.
  if (pos + 3 <= len && line.startsWith(':::', pos)) {
    pos += 3;
    while (pos < len && _isNodeIdChar(line[pos])) {
      pos++;
    }
  }

  return _ParsedNodeToken(
    id: id,
    label: id,
    shape: MermaidNodeShape.rect,
    hasExplicitShape: false,
    endIndex: pos,
  );
}

bool _isNodeIdChar(String ch) {
  final code = ch.codeUnitAt(0);
  return (code >= 48 && code <= 57) || // 0-9
      (code >= 65 && code <= 90) || // A-Z
      (code >= 97 && code <= 122) || // a-z
      ch == '_' ||
      ch == '-' ||
      ch == '.';
}

class _ShapeMatch {
  const _ShapeMatch(this.shape, this.label, this.endIndex);

  final MermaidNodeShape shape;
  final String label;
  final int endIndex;
}

_ShapeMatch? _tryReadNodeShape(String line, int pos) {
  // Ordered longest delimiter first to avoid prefix collisions.
  const delimiters = <(String, String, MermaidNodeShape)>[
    ('(((', ')))', MermaidNodeShape.circle),
    ('([', '])', MermaidNodeShape.stadium),
    ('[(', ')]', MermaidNodeShape.cylinder),
    ('[[', ']]', MermaidNodeShape.subroutine),
    ('((', '))', MermaidNodeShape.circle),
    ('{{', '}}', MermaidNodeShape.diamond),
    ('[', ']', MermaidNodeShape.rect),
    ('(', ')', MermaidNodeShape.rounded),
    ('{', '}', MermaidNodeShape.diamond),
  ];

  for (final (open, close, shape) in delimiters) {
    if (!line.startsWith(open, pos)) continue;
    final closeIdx = _findMatchingClose(line, pos + open.length, open, close);
    if (closeIdx != -1) {
      final rawLabel = line.substring(pos + open.length, closeIdx);
      return _ShapeMatch(shape, _unquote(rawLabel), closeIdx + close.length);
    }
  }
  return null;
}

int _findMatchingClose(String s, int start, String open, String close) {
  var inDouble = false;
  var inSingle = false;
  var depth = 0;
  final openChar = open.length == 1 ? open : null;
  final closeChar = close.length == 1 ? close : null;

  for (var i = start; i <= s.length - close.length; i++) {
    final c = s[i];
    if (c == '"' && !inSingle) {
      inDouble = !inDouble;
      continue;
    }
    if (c == "'" && !inDouble) {
      inSingle = !inSingle;
      continue;
    }
    if (inDouble || inSingle) continue;

    if (openChar != null && closeChar != null) {
      if (c == openChar) {
        depth++;
      } else if (c == closeChar) {
        if (depth == 0) return i;
        depth--;
      }
    } else if (s.startsWith(close, i)) {
      return i;
    }
  }
  return -1;
}

_ParsedEdgeOp? _readEdgeOperator(String line, int start) {
  final rest = line.substring(start);

  // 1. Inline label forms: `-- text -->`, `-. text .->`, `== text ==>`, `-- text ---`
  final inlinePatterns = <(RegExp, MermaidEdgeStyle, bool)>[
    (RegExp(r'^--\s+([^->=]+?)\s+-->'), MermaidEdgeStyle.solid, true),
    (RegExp(r'^--\s+([^->=]+?)\s+---'), MermaidEdgeStyle.solid, false),
    (RegExp(r'^-\.\s*([^.]+?)\s*\.->'), MermaidEdgeStyle.dashed, true),
    (RegExp(r'^-\.\s*([^.]+?)\s*\.-'), MermaidEdgeStyle.dashed, false),
    (RegExp(r'^==\s+([^=]+?)\s+==>'), MermaidEdgeStyle.thick, true),
    (RegExp(r'^==\s+([^=]+?)\s+==='), MermaidEdgeStyle.thick, false),
  ];
  for (final (re, style, hasArrow) in inlinePatterns) {
    final m = re.firstMatch(rest);
    if (m != null) {
      final label = _unquote(m.group(1)!);
      return _ParsedEdgeOp(
        style: style,
        hasArrow: hasArrow,
        bidirectional: false,
        label: label.isEmpty ? null : label,
        endIndex: start + m.end,
      );
    }
  }

  // 2. Standard arrows optionally followed by `|label|`
  final opMatch = RegExp(
    r'^(<-->|<-+\.+->|<==+>|-\.+->|-\.+-|==+>|===+|--+[>ox]?|->|~~~)\s*(?:\|([^|]*)\|)?',
  ).firstMatch(rest);
  if (opMatch == null) return null;

  final op = opMatch.group(1)!;
  final rawLabel = opMatch.group(2);
  final label = rawLabel == null ? null : _unquote(rawLabel);

  final bidirectional = op.startsWith('<') && op.endsWith('>');
  final MermaidEdgeStyle style;
  final bool hasArrow;
  if (op.contains('~')) {
    style = MermaidEdgeStyle.invisible;
    hasArrow = false;
  } else if (op.contains('=')) {
    style = MermaidEdgeStyle.thick;
    hasArrow = op.endsWith('>');
  } else if (op.contains('.')) {
    style = MermaidEdgeStyle.dashed;
    hasArrow = op.endsWith('>');
  } else {
    style = MermaidEdgeStyle.solid;
    hasArrow = op.endsWith('>') || op.endsWith('o') || op.endsWith('x');
  }

  return _ParsedEdgeOp(
    style: style,
    hasArrow: hasArrow,
    bidirectional: bidirectional,
    label: (label != null && label.isNotEmpty) ? label : null,
    endIndex: start + opMatch.end,
  );
}

// ---------------------------------------------------------------------------
// Sequence diagram parser
// ---------------------------------------------------------------------------

MermaidDiagram _parseSequenceDiagram(
  List<String> lines,
  String rawSource,
  String? title,
) {
  final participants = <MermaidParticipant>[];
  final participantIndex = <String, int>{};
  final items = <MermaidSequenceItem>[];
  var messageCount = 0;

  void ensureParticipant(String id, {String? label, bool isActor = false}) {
    final cleanId = id.trim();
    if (cleanId.isEmpty) return;
    final existingIdx = participantIndex[cleanId];
    if (existingIdx == null) {
      if (participants.length == _maxMermaidNodes) {
        throw const _MermaidRenderLimit();
      }
      participantIndex[cleanId] = participants.length;
      participants.add(
        MermaidParticipant(
          id: cleanId,
          label: _cleanMermaidLabel(label ?? cleanId),
          isActor: isActor,
        ),
      );
    } else if (label != null || isActor) {
      final cur = participants[existingIdx];
      participants[existingIdx] = MermaidParticipant(
        id: cur.id,
        label: label != null ? _cleanMermaidLabel(label) : cur.label,
        isActor: cur.isActor || isActor,
      );
    }
  }

  final declRe = RegExp(
    r'^(participant|actor)\s+(.+?)(?:\s+as\s+(.+))?$',
    caseSensitive: false,
  );
  final noteRe = RegExp(
    r'^note\s+(over|left\s+of|right\s+of)\s+([^:]+)\s*:\s*(.*)$',
    caseSensitive: false,
  );
  final msgRe = RegExp(
    r'^(.+?)\s*(-->>|->>|-->|->|--x|-x|--\)|-\))([+-]?)\s*(.+?)\s*:\s*(.*)$',
  );

  for (final line in lines) {
    final decl = declRe.firstMatch(line);
    if (decl != null) {
      final isActor = decl.group(1)!.toLowerCase() == 'actor';
      final id = decl.group(2)!.trim();
      final alias = decl.group(3)?.trim();
      ensureParticipant(id, label: alias ?? id, isActor: isActor);
      continue;
    }

    final note = noteRe.firstMatch(line);
    if (note != null) {
      final posRaw = note
          .group(1)!
          .toLowerCase()
          .replaceAll(RegExp(r'\s+'), ' ');
      final position = switch (posRaw) {
        'left of' => MermaidNotePosition.leftOf,
        'right of' => MermaidNotePosition.rightOf,
        _ => MermaidNotePosition.over,
      };
      final targets = note
          .group(2)!
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      for (final t in targets) {
        ensureParticipant(t);
      }
      final text = _cleanMermaidLabel(note.group(3)!);
      if (targets.isNotEmpty && text.isNotEmpty) {
        items.add(
          MermaidSequenceNote(
            position: position,
            participants: targets,
            text: text,
          ),
        );
      }
      continue;
    }

    final msg = msgRe.firstMatch(line);
    if (msg != null) {
      if (++messageCount > _maxMermaidEdges) {
        throw const _MermaidRenderLimit();
      }
      final from = msg.group(1)!.trim();
      final arrow = msg.group(2)!;
      final to = msg.group(4)!.trim();
      final label = _cleanMermaidLabel(msg.group(5)!);
      ensureParticipant(from);
      ensureParticipant(to);
      items.add(
        MermaidSequenceMessage(
          from: from,
          to: to,
          label: label,
          dashed: arrow.startsWith('--'),
          hasArrow:
              arrow.contains('>') || arrow.contains(')') || arrow.contains('x'),
        ),
      );
      continue;
    }

    // Control keywords (autonumber, activate, deactivate, loop, alt, else, opt,
    // par, and, critical, break, rect, end, title) are ignored gracefully so
    // nested messages still render cleanly.
  }

  if (participants.isEmpty) {
    return MermaidUnsupportedDiagram(
      rawSource: rawSource.trim(),
      detectedHeader: 'sequenceDiagram',
      reason:
          'No participants or messages were found in this sequence diagram.',
      title: title,
    );
  }

  return MermaidSequenceDiagram(
    participants: participants,
    items: items,
    title: title,
  );
}

// ---------------------------------------------------------------------------
// State diagram parser
// ---------------------------------------------------------------------------

class _MutableState {
  _MutableState({
    required this.id,
    required this.label,
    this.isStart = false,
    this.isEnd = false,
  });

  final String id;
  String label;
  final bool isStart;
  final bool isEnd;
  final List<String> descriptions = <String>[];
}

MermaidDiagram _parseStateDiagram(
  List<String> lines,
  String rawSource,
  String? title,
) {
  var direction = MermaidDirection.td;
  final statesById = <String, _MutableState>{};
  final stateOrder = <String>[];
  final transitions = <MermaidStateTransition>[];

  void addState(_MutableState state) {
    if (statesById.length == _maxMermaidNodes) {
      throw const _MermaidRenderLimit();
    }
    statesById[state.id] = state;
    stateOrder.add(state.id);
  }

  String ensureState(String raw, {required bool asSource}) {
    final trimmed = raw.trim();
    if (trimmed == '[*]') {
      final id = asSource ? '__start__' : '__end__';
      if (!statesById.containsKey(id)) {
        addState(
          _MutableState(
            id: id,
            label: asSource ? 'Start' : 'End',
            isStart: asSource,
            isEnd: !asSource,
          ),
        );
      }
      return id;
    }
    if (!statesById.containsKey(trimmed)) {
      addState(_MutableState(id: trimmed, label: trimmed));
    }
    return trimmed;
  }

  final transRe = RegExp(r'^(.+?)\s*-->\s*(.+?)(?:\s*:\s*(.*))?$');
  final aliasRe = RegExp(
    r'^state\s+"([^"]+)"\s+as\s+([A-Za-z0-9_.-]+)$',
    caseSensitive: false,
  );
  final descRe = RegExp(r'^([A-Za-z0-9_.-]+)\s*:\s*(.+)$');
  final dirRe = RegExp(r'^direction\s+(TD|TB|BT|LR|RL)$', caseSensitive: false);

  for (final line in lines) {
    final dirMatch = dirRe.firstMatch(line);
    if (dirMatch != null) {
      direction = _parseDirection(dirMatch.group(1));
      continue;
    }

    if (RegExp(
      r'^(?:note|end\s+note|classDef|class)\b',
      caseSensitive: false,
    ).hasMatch(line)) {
      continue;
    }

    final alias = aliasRe.firstMatch(line);
    if (alias != null) {
      final label = _cleanMermaidLabel(alias.group(1)!);
      final id = alias.group(2)!;
      if (!statesById.containsKey(id)) {
        addState(_MutableState(id: id, label: label));
      } else {
        statesById[id]!.label = label;
      }
      continue;
    }

    final trans = transRe.firstMatch(line);
    if (trans != null) {
      if (transitions.length == _maxMermaidEdges) {
        throw const _MermaidRenderLimit();
      }
      final fromId = ensureState(trans.group(1)!, asSource: true);
      final toId = ensureState(trans.group(2)!, asSource: false);
      final rawLabel = trans.group(3)?.trim();
      final label = (rawLabel != null && rawLabel.isNotEmpty)
          ? _cleanMermaidLabel(rawLabel)
          : null;
      transitions.add(
        MermaidStateTransition(from: fromId, to: toId, label: label),
      );
      continue;
    }

    final desc = descRe.firstMatch(line);
    if (desc != null) {
      final id = ensureState(desc.group(1)!, asSource: true);
      statesById[id]!.descriptions.add(_cleanMermaidLabel(desc.group(2)!));
      continue;
    }
  }

  if (stateOrder.isEmpty) {
    return MermaidUnsupportedDiagram(
      rawSource: rawSource.trim(),
      detectedHeader: 'stateDiagram',
      reason: 'No states or transitions were recognized in this state diagram.',
      title: title,
    );
  }

  return MermaidStateDiagram(
    direction: direction,
    title: title,
    states: [
      for (final id in stateOrder)
        MermaidStateNode(
          id: id,
          label: statesById[id]!.label,
          isStart: statesById[id]!.isStart,
          isEnd: statesById[id]!.isEnd,
          descriptions: List<String>.unmodifiable(statesById[id]!.descriptions),
        ),
    ],
    transitions: transitions,
  );
}

// ---------------------------------------------------------------------------
// 2. Layered Layout Engine (Sugiyama-lite for Flowcharts & State Diagrams)
// ---------------------------------------------------------------------------

class _LaidOutNode {
  _LaidOutNode({
    required this.id,
    required this.label,
    required this.shape,
    required this.rect,
    this.isStartDot = false,
    this.isEndDot = false,
    this.descriptions = const <String>[],
  });

  final String id;
  final String label;
  final MermaidNodeShape shape;
  final Rect rect;
  final bool isStartDot;
  final bool isEndDot;
  final List<String> descriptions;
}

class _LaidOutSubgraph {
  const _LaidOutSubgraph({required this.title, required this.rect});

  final String title;
  final Rect rect;
}

class _LayeredGraphLayout {
  const _LayeredGraphLayout({
    required this.size,
    required this.nodes,
    required this.edges,
    required this.subgraphs,
    required this.direction,
  });

  final Size size;
  final Map<String, _LaidOutNode> nodes;
  final List<MermaidFlowEdge> edges;
  final List<_LaidOutSubgraph> subgraphs;
  final MermaidDirection direction;
}

class _GraphNodeSpec {
  const _GraphNodeSpec({
    required this.id,
    required this.label,
    required this.shape,
    this.isStartDot = false,
    this.isEndDot = false,
    this.descriptions = const <String>[],
  });

  final String id;
  final String label;
  final MermaidNodeShape shape;
  final bool isStartDot;
  final bool isEndDot;
  final List<String> descriptions;
}

_LayeredGraphLayout _layoutLayeredGraph({
  required List<_GraphNodeSpec> specs,
  required List<MermaidFlowEdge> edges,
  required List<MermaidSubgraph> subgraphs,
  required MermaidDirection direction,
  required double fontScale,
}) {
  final ids = [for (final s in specs) s.id];
  final specMap = {for (final s in specs) s.id: s};
  final outgoing = <String, List<String>>{for (final id in ids) id: <String>[]};
  final incoming = <String, List<String>>{for (final id in ids) id: <String>[]};

  for (final e in edges) {
    if (!specMap.containsKey(e.from) || !specMap.containsKey(e.to)) continue;
    if (e.from == e.to) continue;
    outgoing[e.from]!.add(e.to);
    incoming[e.to]!.add(e.from);
  }

  // 1. Cycle-safe DAG edge extraction via DFS.
  final color = <String, int>{
    for (final id in ids) id: 0,
  }; // 0=white,1=gray,2=black
  final dagOut = <String, List<String>>{for (final id in ids) id: <String>[]};
  final dagIn = <String, List<String>>{for (final id in ids) id: <String>[]};

  void dfs(String root) {
    color[root] = 1;
    final stack = [(id: root, successors: outgoing[root]!.iterator)];
    while (stack.isNotEmpty) {
      final (id: u, :successors) = stack.last;
      if (!successors.moveNext()) {
        color[u] = 2;
        stack.removeLast();
        continue;
      }
      final v = successors.current;
      if (color[v] == 1) {
        // Back-edge: exclude from rank calculation so graph remains acyclic.
        continue;
      }
      dagOut[u]!.add(v);
      dagIn[v]!.add(u);
      if (color[v] == 0) {
        color[v] = 1;
        stack.add((id: v, successors: outgoing[v]!.iterator));
      }
    }
  }

  // Start DFS from roots (in-degree 0) first for natural top-to-bottom ranks.
  for (final id in ids) {
    if (incoming[id]!.isEmpty && color[id] == 0) dfs(id);
  }
  for (final id in ids) {
    if (color[id] == 0) dfs(id);
  }

  // 2. Longest-path topological rank assignment.
  final inDeg = <String, int>{for (final id in ids) id: dagIn[id]!.length};
  final queue = <String>[
    for (final id in ids)
      if (inDeg[id] == 0) id,
  ];
  final rank = <String, int>{for (final id in ids) id: 0};
  var head = 0;
  while (head < queue.length) {
    final u = queue[head++];
    for (final v in dagOut[u]!) {
      final candidate = rank[u]! + 1;
      if (candidate > rank[v]!) {
        rank[v] = candidate;
      }
      inDeg[v] = inDeg[v]! - 1;
      if (inDeg[v] == 0) {
        queue.add(v);
      }
    }
  }

  // Push explicit end state dot to bottom rank if needed.
  var maxRank = 0;
  for (final r in rank.values) {
    if (r > maxRank) maxRank = r;
  }
  for (final s in specs) {
    if (s.isEndDot && rank[s.id]! < maxRank) {
      rank[s.id] = maxRank;
    }
  }

  // Group into layers.
  final layers = List<List<String>>.generate(maxRank + 1, (_) => <String>[]);
  for (final id in ids) {
    layers[rank[id]!].add(id);
  }

  // 3. Barycenter sweep (2 passes) to reduce edge crossings.
  for (var pass = 0; pass < 2; pass++) {
    for (var l = 1; l < layers.length; l++) {
      final prevPos = <String, int>{
        for (var i = 0; i < layers[l - 1].length; i++) layers[l - 1][i]: i,
      };
      layers[l].sort((a, b) {
        double bary(String id) {
          final parents = dagIn[id]!.where(prevPos.containsKey).toList();
          if (parents.isEmpty) return 1e6;
          var sum = 0.0;
          for (final p in parents) {
            sum += prevPos[p]!;
          }
          return sum / parents.length;
        }

        return bary(a).compareTo(bary(b));
      });
    }
  }

  // Reverse layer order for BT / RL directions.
  final reversed =
      direction == MermaidDirection.bt || direction == MermaidDirection.rl;
  final orderedLayers = reversed ? layers.reversed.toList() : layers;
  final horizontal =
      direction == MermaidDirection.lr || direction == MermaidDirection.rl;

  // 4. Measure each node's preferred bounding box.
  final sizes = <String, Size>{};
  for (final spec in specs) {
    sizes[spec.id] = _measureGraphNode(spec, fontScale);
  }

  const padding = 28.0;
  final hasSubgraphs = subgraphs.isNotEmpty;
  final layerGap = horizontal ? 72.0 : 58.0;
  final siblingGap = horizontal ? 30.0 : 32.0;

  // Compute primary thickness and cross span per layer.
  final layerDepths = <double>[];
  final layerBreadths = <double>[];
  for (final layer in orderedLayers) {
    var maxDepth = 0.0;
    var totalBreadth = 0.0;
    for (var i = 0; i < layer.length; i++) {
      final sz = sizes[layer[i]]!;
      final d = horizontal ? sz.width : sz.height;
      final b = horizontal ? sz.height : sz.width;
      if (d > maxDepth) maxDepth = d;
      totalBreadth += b;
      if (i > 0) totalBreadth += siblingGap;
    }
    layerDepths.add(maxDepth);
    layerBreadths.add(totalBreadth);
  }

  final maxBreadth = layerBreadths.isEmpty
      ? 120.0
      : layerBreadths.reduce(math.max);
  final extraSubgraphMargin = hasSubgraphs ? 26.0 : 0.0;

  final laidOutNodes = <String, _LaidOutNode>{};
  var cursorPrimary = padding + extraSubgraphMargin;
  for (var l = 0; l < orderedLayers.length; l++) {
    final layer = orderedLayers[l];
    final depth = layerDepths[l];
    final breadth = layerBreadths[l];
    var cursorCross =
        padding + extraSubgraphMargin + (maxBreadth - breadth) / 2.0;

    for (final id in layer) {
      final spec = specMap[id]!;
      final sz = sizes[id]!;
      final Rect rect;
      if (horizontal) {
        final x = cursorPrimary + (depth - sz.width) / 2.0;
        final y = cursorCross;
        rect = Rect.fromLTWH(x, y, sz.width, sz.height);
        cursorCross += sz.height + siblingGap;
      } else {
        final x = cursorCross;
        final y = cursorPrimary + (depth - sz.height) / 2.0;
        rect = Rect.fromLTWH(x, y, sz.width, sz.height);
        cursorCross += sz.width + siblingGap;
      }
      laidOutNodes[id] = _LaidOutNode(
        id: spec.id,
        label: spec.label,
        shape: spec.shape,
        rect: rect,
        isStartDot: spec.isStartDot,
        isEndDot: spec.isEndDot,
        descriptions: spec.descriptions,
      );
    }
    cursorPrimary += depth + layerGap;
  }

  // 5. Compute subgraph bounding containers.
  final laidOutSubgraphs = <_LaidOutSubgraph>[];
  for (final sg in subgraphs) {
    Rect? bounds;
    for (final id in sg.nodeIds) {
      final n = laidOutNodes[id];
      if (n == null) continue;
      bounds = bounds == null ? n.rect : bounds.expandToInclude(n.rect);
    }
    if (bounds != null) {
      laidOutSubgraphs.add(
        _LaidOutSubgraph(
          title: sg.title,
          rect: Rect.fromLTRB(
            bounds.left - 18,
            bounds.top - 32,
            bounds.right + 18,
            bounds.bottom + 16,
          ),
        ),
      );
    }
  }

  // 6. Normalize canvas bounds so everything fits with clean outer margins.
  Rect totalBounds = Rect.zero;
  var initialized = false;
  for (final n in laidOutNodes.values) {
    totalBounds = initialized ? totalBounds.expandToInclude(n.rect) : n.rect;
    initialized = true;
  }
  for (final sg in laidOutSubgraphs) {
    totalBounds = initialized ? totalBounds.expandToInclude(sg.rect) : sg.rect;
    initialized = true;
  }

  // Reserve modest extra horizontal space if there are back-edges / self-loops.
  var hasBackOrSelfEdge = false;
  for (final e in edges) {
    if (e.from == e.to) {
      hasBackOrSelfEdge = true;
      break;
    }
    final rf = rank[e.from];
    final rt = rank[e.to];
    if (rf != null && rt != null && rf >= rt) {
      hasBackOrSelfEdge = true;
      break;
    }
  }
  final extraRight = hasBackOrSelfEdge ? 42.0 : 0.0;

  final shiftX = padding - totalBounds.left;
  final shiftY = padding - totalBounds.top;
  final shiftedNodes = <String, _LaidOutNode>{
    for (final entry in laidOutNodes.entries)
      entry.key: _LaidOutNode(
        id: entry.value.id,
        label: entry.value.label,
        shape: entry.value.shape,
        rect: entry.value.rect.shift(Offset(shiftX, shiftY)),
        isStartDot: entry.value.isStartDot,
        isEndDot: entry.value.isEndDot,
        descriptions: entry.value.descriptions,
      ),
  };
  final shiftedSubgraphs = <_LaidOutSubgraph>[
    for (final sg in laidOutSubgraphs)
      _LaidOutSubgraph(
        title: sg.title,
        rect: sg.rect.shift(Offset(shiftX, shiftY)),
      ),
  ];

  final width = math.max(160.0, totalBounds.width + padding * 2 + extraRight);
  final height = math.max(110.0, totalBounds.height + padding * 2);

  return _LayeredGraphLayout(
    size: Size(width, height),
    nodes: shiftedNodes,
    edges: edges,
    subgraphs: shiftedSubgraphs,
    direction: direction,
  );
}

Size _measureGraphNode(_GraphNodeSpec spec, double fontScale) {
  if (spec.isStartDot || spec.isEndDot) {
    return const Size(26, 26);
  }
  final tp = TextPainter(
    text: TextSpan(
      text: spec.label,
      style: TextStyle(
        fontSize: 13 * fontScale,
        fontWeight: FontWeight.w600,
        height: 1.3,
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: 168);

  var contentW = tp.width;
  var contentH = tp.height;

  if (spec.descriptions.isNotEmpty) {
    final descTp = TextPainter(
      text: TextSpan(
        text: spec.descriptions.join('\n'),
        style: TextStyle(
          fontSize: 11.5 * fontScale,
          fontWeight: FontWeight.w400,
          height: 1.32,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 176);
    contentW = math.max(contentW, descTp.width);
    contentH += 10 + descTp.height;
  }

  return switch (spec.shape) {
    MermaidNodeShape.diamond => Size(
      math.max(104, contentW * 1.55 + 34),
      math.max(64, contentH * 1.55 + 28),
    ),
    MermaidNodeShape.circle => () {
      final d = math.max(58.0, math.max(contentW, contentH) + 28);
      return Size(d, d);
    }(),
    MermaidNodeShape.stadium => Size(
      math.max(96, contentW + 38),
      math.max(40, contentH + 20),
    ),
    MermaidNodeShape.cylinder => Size(
      math.max(96, contentW + 32),
      math.max(48, contentH + 28),
    ),
    MermaidNodeShape.subroutine => Size(
      math.max(100, contentW + 40),
      math.max(40, contentH + 20),
    ),
    MermaidNodeShape.rect || MermaidNodeShape.rounded => Size(
      math.max(90, contentW + 30),
      math.max(40, contentH + 20),
    ),
  };
}

// ---------------------------------------------------------------------------
// 3. Flowchart & State Diagram CustomPainter
// ---------------------------------------------------------------------------

class _AgpMermaidLayeredPainter extends CustomPainter {
  _AgpMermaidLayeredPainter(this._layout, {required this.tokens});

  final _LayeredGraphLayout _layout;
  final AgpThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final scaleX = _layout.size.width > 0
        ? size.width / _layout.size.width
        : 1.0;
    final scaleY = _layout.size.height > 0
        ? size.height / _layout.size.height
        : 1.0;
    final scale = math.min(scaleX, scaleY);
    final dx = (size.width - _layout.size.width * scale) / 2.0;
    final dy = (size.height - _layout.size.height * scale) / 2.0;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    // 1. Subgraph background containers
    for (final sg in _layout.subgraphs) {
      _paintSubgraph(canvas, sg);
    }

    // 2. Edges and edge labels
    for (final edge in _layout.edges) {
      if (edge.style == MermaidEdgeStyle.invisible) continue;
      final from = _layout.nodes[edge.from];
      final to = _layout.nodes[edge.to];
      if (from == null || to == null) continue;
      _paintEdge(canvas, from, to, edge);
    }

    // 3. Nodes
    for (final node in _layout.nodes.values) {
      _paintNode(canvas, node);
    }

    canvas.restore();
  }

  void _paintSubgraph(Canvas canvas, _LaidOutSubgraph sg) {
    final rrect = RRect.fromRectAndRadius(
      sg.rect,
      Radius.circular(tokens.radiusMd),
    );
    final fillPaint = Paint()
      ..color = tokens.surfaceSubtle.withValues(
        alpha: tokens.isDark ? 0.55 : 0.65,
      )
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, fillPaint);

    final borderPaint = Paint()
      ..color = tokens.borderStrong.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    _drawDashedPath(canvas, Path()..addRRect(rrect), borderPaint, 5, 4);

    final tp = TextPainter(
      text: TextSpan(
        text: sg.title,
        style: TextStyle(
          color: tokens.textSecondary,
          fontSize: 11.5 * tokens.fontScale,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(40, sg.rect.width - 20));
    tp.paint(canvas, Offset(sg.rect.left + 10, sg.rect.top + 8));
  }

  void _paintEdge(
    Canvas canvas,
    _LaidOutNode from,
    _LaidOutNode to,
    MermaidFlowEdge edge,
  ) {
    final strokeWidth = edge.style == MermaidEdgeStyle.thick ? 2.5 : 1.5;
    final edgeColor = edge.style == MermaidEdgeStyle.thick
        ? tokens.accent
        : tokens.textSecondary.withValues(alpha: 0.85);
    final paint = Paint()
      ..color = edgeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final Path path;
    final Offset tipPoint;
    final Offset tipTangentFrom;
    final Offset startPoint;
    final Offset startTangentTo;
    final Offset labelAnchor;

    if (from.id == to.id) {
      // Self-loop on the right side of the node.
      final r = from.rect;
      startPoint = Offset(r.right, r.center.dy - r.height * 0.2);
      tipPoint = Offset(r.right, r.center.dy + r.height * 0.2);
      final c1 = Offset(r.right + 38, r.top - 10);
      final c2 = Offset(r.right + 38, r.bottom + 10);
      path = Path()
        ..moveTo(startPoint.dx, startPoint.dy)
        ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, tipPoint.dx, tipPoint.dy);
      tipTangentFrom = c2;
      startTangentTo = c1;
      labelAnchor = Offset(r.right + 34, r.center.dy);
    } else {
      final horizontal =
          _layout.direction == MermaidDirection.lr ||
          _layout.direction == MermaidDirection.rl;
      final isBackEdge = horizontal
          ? (_layout.direction == MermaidDirection.lr
                ? from.rect.center.dx >= to.rect.center.dx
                : from.rect.center.dx <= to.rect.center.dx)
          : (_layout.direction == MermaidDirection.td
                ? from.rect.center.dy >= to.rect.center.dy
                : from.rect.center.dy <= to.rect.center.dy);

      if (isBackEdge) {
        // Route back-edges in a smooth outside arc so they don't cut through boxes.
        if (horizontal) {
          startPoint = Offset(from.rect.center.dx, from.rect.top);
          tipPoint = Offset(to.rect.center.dx, to.rect.top);
          final arcY = math.min(from.rect.top, to.rect.top) - 34;
          final c1 = Offset(from.rect.center.dx, arcY);
          final c2 = Offset(to.rect.center.dx, arcY);
          path = Path()
            ..moveTo(startPoint.dx, startPoint.dy)
            ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, tipPoint.dx, tipPoint.dy);
          tipTangentFrom = c2;
          startTangentTo = c1;
          labelAnchor = Offset((c1.dx + c2.dx) / 2, arcY + 4);
        } else {
          startPoint = Offset(from.rect.right, from.rect.center.dy);
          tipPoint = Offset(to.rect.right, to.rect.center.dy);
          final arcX = math.max(from.rect.right, to.rect.right) + 34;
          final c1 = Offset(arcX, from.rect.center.dy);
          final c2 = Offset(arcX, to.rect.center.dy);
          path = Path()
            ..moveTo(startPoint.dx, startPoint.dy)
            ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, tipPoint.dx, tipPoint.dy);
          tipTangentFrom = c2;
          startTangentTo = c1;
          labelAnchor = Offset(arcX - 4, (c1.dy + c2.dy) / 2);
        }
      } else {
        startPoint = _boundaryPoint(from, to.rect.center);
        tipPoint = _boundaryPoint(to, from.rect.center);
        final Offset c1;
        final Offset c2;
        if (horizontal) {
          final midX = (startPoint.dx + tipPoint.dx) / 2.0;
          c1 = Offset(midX, startPoint.dy);
          c2 = Offset(midX, tipPoint.dy);
        } else {
          final midY = (startPoint.dy + tipPoint.dy) / 2.0;
          c1 = Offset(startPoint.dx, midY);
          c2 = Offset(tipPoint.dx, midY);
        }
        path = Path()
          ..moveTo(startPoint.dx, startPoint.dy)
          ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, tipPoint.dx, tipPoint.dy);
        tipTangentFrom = (c2 - tipPoint).distance > 1 ? c2 : startPoint;
        startTangentTo = (c1 - startPoint).distance > 1 ? c1 : tipPoint;
        // Exact Bezier midpoint at t = 0.5
        labelAnchor = Offset(
          0.125 * startPoint.dx +
              0.375 * c1.dx +
              0.375 * c2.dx +
              0.125 * tipPoint.dx,
          0.125 * startPoint.dy +
              0.375 * c1.dy +
              0.375 * c2.dy +
              0.125 * tipPoint.dy,
        );
      }
    }

    if (edge.style == MermaidEdgeStyle.dashed) {
      _drawDashedPath(canvas, path, paint, 6, 4);
    } else {
      canvas.drawPath(path, paint);
    }

    if (edge.hasArrow) {
      _drawArrowhead(canvas, tipTangentFrom, tipPoint, edgeColor);
    }
    if (edge.bidirectional) {
      _drawArrowhead(canvas, startTangentTo, startPoint, edgeColor);
    }

    if (edge.label case final label? when label.isNotEmpty) {
      _paintLabelPill(canvas, labelAnchor, label);
    }
  }

  void _paintNode(Canvas canvas, _LaidOutNode node) {
    if (node.isStartDot) {
      final center = node.rect.center;
      canvas.drawCircle(center, 9.5, Paint()..color = tokens.accent);
      return;
    }
    if (node.isEndDot) {
      final center = node.rect.center;
      canvas.drawCircle(
        center,
        11,
        Paint()
          ..color = tokens.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
      canvas.drawCircle(center, 6.0, Paint()..color = tokens.accent);
      return;
    }

    final isDiamond = node.shape == MermaidNodeShape.diamond;
    final fillColor = isDiamond ? tokens.accentSoft : tokens.surface;
    final borderColor = isDiamond
        ? tokens.accent
        : tokens.accent.withValues(alpha: tokens.isDark ? 0.6 : 0.45);

    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = isDiamond ? 1.6 : 1.35;

    final rect = node.rect;
    final shapePath = _buildNodeShapePath(rect, node.shape);

    if (!tokens.isDark) {
      canvas.drawShadow(
        shapePath,
        Colors.black.withValues(alpha: 0.14),
        3,
        false,
      );
    }
    canvas.drawPath(shapePath, fillPaint);
    canvas.drawPath(shapePath, strokePaint);

    // Extra detail strokes for subroutine / cylinder shapes.
    if (node.shape == MermaidNodeShape.subroutine) {
      canvas.drawLine(
        Offset(rect.left + 8, rect.top),
        Offset(rect.left + 8, rect.bottom),
        strokePaint,
      );
      canvas.drawLine(
        Offset(rect.right - 8, rect.top),
        Offset(rect.right - 8, rect.bottom),
        strokePaint,
      );
    } else if (node.shape == MermaidNodeShape.cylinder) {
      final cap = Rect.fromLTWH(rect.left, rect.top, rect.width, 12);
      canvas.drawOval(cap, fillPaint);
      canvas.drawOval(cap, strokePaint);
    }

    // Node label (+ optional state descriptions)
    final maxTextW = math.max(
      32.0,
      isDiamond ? rect.width * 0.64 : rect.width - 20,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: node.label,
        style: TextStyle(
          color: tokens.textPrimary,
          fontSize: 13 * tokens.fontScale,
          fontWeight: FontWeight.w600,
          height: 1.28,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxTextW);

    if (node.descriptions.isEmpty) {
      tp.paint(
        canvas,
        Offset(
          rect.center.dx - tp.width / 2,
          rect.center.dy -
              tp.height / 2 +
              (node.shape == MermaidNodeShape.cylinder ? 4 : 0),
        ),
      );
    } else {
      final descTp = TextPainter(
        text: TextSpan(
          text: node.descriptions.join('\n'),
          style: TextStyle(
            color: tokens.textSecondary,
            fontSize: 11.2 * tokens.fontScale,
            height: 1.3,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: maxTextW);
      final totalH = tp.height + 10 + descTp.height;
      final topY = rect.center.dy - totalH / 2;
      tp.paint(canvas, Offset(rect.center.dx - tp.width / 2, topY));
      final dividerY = topY + tp.height + 5;
      canvas.drawLine(
        Offset(rect.left + 8, dividerY),
        Offset(rect.right - 8, dividerY),
        Paint()
          ..color = tokens.borderSubtle
          ..strokeWidth = 1.0,
      );
      descTp.paint(
        canvas,
        Offset(rect.center.dx - descTp.width / 2, dividerY + 5),
      );
    }
  }

  Path _buildNodeShapePath(Rect rect, MermaidNodeShape shape) {
    final path = Path();
    switch (shape) {
      case MermaidNodeShape.rect:
      case MermaidNodeShape.subroutine:
        path.addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)));
      case MermaidNodeShape.rounded:
        path.addRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(tokens.radiusMd + 2)),
        );
      case MermaidNodeShape.stadium:
        path.addRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
        );
      case MermaidNodeShape.circle:
        path.addOval(rect);
      case MermaidNodeShape.diamond:
        path
          ..moveTo(rect.center.dx, rect.top)
          ..lineTo(rect.right, rect.center.dy)
          ..lineTo(rect.center.dx, rect.bottom)
          ..lineTo(rect.left, rect.center.dy)
          ..close();
      case MermaidNodeShape.cylinder:
        const capH = 12.0;
        path
          ..moveTo(rect.left, rect.top + capH / 2)
          ..lineTo(rect.left, rect.bottom - capH / 2)
          ..arcTo(
            Rect.fromLTWH(rect.left, rect.bottom - capH, rect.width, capH),
            math.pi,
            -math.pi,
            false,
          )
          ..lineTo(rect.right, rect.top + capH / 2)
          ..arcTo(
            Rect.fromLTWH(rect.left, rect.top, rect.width, capH),
            0,
            -math.pi,
            false,
          )
          ..close();
    }
    return path;
  }

  Offset _boundaryPoint(_LaidOutNode node, Offset target) {
    final c = node.rect.center;
    final dx = target.dx - c.dx;
    final dy = target.dy - c.dy;
    if (dx.abs() < 1e-4 && dy.abs() < 1e-4) return c;

    if (node.isStartDot || node.isEndDot) {
      final r = node.isEndDot ? 12.5 : 10.5;
      final dist = math.sqrt(dx * dx + dy * dy);
      return Offset(c.dx + dx / dist * r, c.dy + dy / dist * r);
    }

    if (node.shape == MermaidNodeShape.circle) {
      final rx = node.rect.width / 2;
      final ry = node.rect.height / 2;
      final angle = math.atan2(dy, dx);
      return Offset(c.dx + math.cos(angle) * rx, c.dy + math.sin(angle) * ry);
    }

    final hw = node.rect.width / 2;
    final hh = node.rect.height / 2;
    if (node.shape == MermaidNodeShape.diamond) {
      final denom = (dx.abs() / hw) + (dy.abs() / hh);
      final t = denom > 0 ? 1.0 / denom : 0.0;
      return Offset(c.dx + dx * t, c.dy + dy * t);
    }

    // Rectangle intersection
    final tx = dx.abs() > 1e-4 ? hw / dx.abs() : double.infinity;
    final ty = dy.abs() > 1e-4 ? hh / dy.abs() : double.infinity;
    final t = math.min(tx, ty);
    return Offset(c.dx + dx * t, c.dy + dy * t);
  }

  void _paintLabelPill(Canvas canvas, Offset center, String label) {
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: tokens.textSecondary,
          fontSize: 11.2 * tokens.fontScale,
          fontWeight: FontWeight.w500,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 150);

    final pillRect = Rect.fromCenter(
      center: center,
      width: tp.width + 14,
      height: tp.height + 6,
    );
    final rrect = RRect.fromRectAndRadius(pillRect, const Radius.circular(6));
    canvas.drawRRect(rrect, Paint()..color = tokens.surfaceElevated);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = tokens.borderSubtle
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _AgpMermaidLayeredPainter oldDelegate) =>
      oldDelegate._layout != _layout || oldDelegate.tokens != tokens;
}

// ---------------------------------------------------------------------------
// 4. Sequence Diagram Layout & CustomPainter
// ---------------------------------------------------------------------------

class _SequenceLayout {
  const _SequenceLayout({
    required this.size,
    required this.participants,
    required this.columnCenters,
    required this.boxWidths,
    required this.headerHeight,
    required this.topY,
    required this.bottomY,
    required this.rowYs,
    required this.items,
  });

  final Size size;
  final List<MermaidParticipant> participants;
  final Map<String, double> columnCenters;
  final Map<String, double> boxWidths;
  final double headerHeight;
  final double topY;
  final double bottomY;
  final List<double> rowYs;
  final List<MermaidSequenceItem> items;
}

_SequenceLayout _layoutSequenceDiagram(
  MermaidSequenceDiagram diagram,
  double fontScale,
) {
  final participants = diagram.participants;
  final indexOf = <String, int>{
    for (var i = 0; i < participants.length; i++) participants[i].id: i,
  };

  final boxWidths = <String, double>{};
  var headerHeight = 42.0;
  for (final p in participants) {
    final tp = TextPainter(
      text: TextSpan(
        text: p.label,
        style: TextStyle(fontSize: 13 * fontScale, fontWeight: FontWeight.w600),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 160);
    boxWidths[p.id] = math.max(108.0, tp.width + 28);
    headerHeight = math.max(headerHeight, tp.height + (p.isActor ? 34 : 20));
  }

  // Ensure adjacent column spacing accommodates message labels between them.
  final gapAfter = List<double>.filled(participants.length, 38.0);
  for (final item in diagram.items) {
    if (item is MermaidSequenceMessage &&
        !item.isSelf &&
        item.label.isNotEmpty) {
      final a = indexOf[item.from];
      final b = indexOf[item.to];
      if (a != null && b != null && (a - b).abs() == 1) {
        final leftIdx = math.min(a, b);
        final tp = TextPainter(
          text: TextSpan(
            text: item.label,
            style: TextStyle(fontSize: 11.5 * fontScale),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: 200);
        final leftW = boxWidths[participants[leftIdx].id]!;
        final rightW = boxWidths[participants[leftIdx + 1].id]!;
        final needed = tp.width + 32 - (leftW + rightW) / 2;
        if (needed > gapAfter[leftIdx]) {
          gapAfter[leftIdx] = needed;
        }
      }
    }
  }

  const paddingX = 28.0;
  const paddingY = 24.0;
  final columnCenters = <String, double>{};
  var cursorX = paddingX;
  for (var i = 0; i < participants.length; i++) {
    final p = participants[i];
    final w = boxWidths[p.id]!;
    columnCenters[p.id] = cursorX + w / 2;
    cursorX += w + (i < participants.length - 1 ? gapAfter[i] : 0);
  }

  // Check if any self-message or rightOf note on last participant needs extra width.
  var extraRight = 0.0;
  var extraLeft = 0.0;
  for (final item in diagram.items) {
    if (item is MermaidSequenceMessage && item.isSelf) {
      if (item.from == participants.last.id) {
        extraRight = math.max(extraRight, 90);
      }
    } else if (item is MermaidSequenceNote) {
      if (item.position == MermaidNotePosition.rightOf &&
          item.participants.first == participants.last.id) {
        extraRight = math.max(extraRight, 110);
      } else if (item.position == MermaidNotePosition.leftOf &&
          item.participants.first == participants.first.id) {
        extraLeft = math.max(extraLeft, 110);
      }
    }
  }

  if (extraLeft > 0) {
    for (final key in columnCenters.keys.toList()) {
      columnCenters[key] = columnCenters[key]! + extraLeft;
    }
    cursorX += extraLeft;
  }

  final topY = paddingY;
  var cursorY = topY + headerHeight + 34;
  final rowYs = <double>[];
  for (final item in diagram.items) {
    rowYs.add(cursorY);
    if (item is MermaidSequenceMessage) {
      cursorY += item.isSelf ? 58 : 48;
    } else if (item is MermaidSequenceNote) {
      cursorY += 54;
    }
  }
  if (diagram.items.isEmpty) {
    cursorY += 40;
  }

  final bottomY = cursorY + 12;
  final totalWidth = math.max(220.0, cursorX + paddingX + extraRight);
  final totalHeight = bottomY + headerHeight + paddingY;

  return _SequenceLayout(
    size: Size(totalWidth, totalHeight),
    participants: participants,
    columnCenters: columnCenters,
    boxWidths: boxWidths,
    headerHeight: headerHeight,
    topY: topY,
    bottomY: bottomY,
    rowYs: rowYs,
    items: diagram.items,
  );
}

class _AgpMermaidSequencePainter extends CustomPainter {
  _AgpMermaidSequencePainter(this._layout, {required this.tokens});

  final _SequenceLayout _layout;
  final AgpThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final scaleX = _layout.size.width > 0
        ? size.width / _layout.size.width
        : 1.0;
    final scaleY = _layout.size.height > 0
        ? size.height / _layout.size.height
        : 1.0;
    final scale = math.min(scaleX, scaleY);
    final dx = (size.width - _layout.size.width * scale) / 2.0;
    final dy = (size.height - _layout.size.height * scale) / 2.0;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    // 1. Dashed vertical lifelines
    final lifelinePaint = Paint()
      ..color = tokens.borderStrong.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    for (final p in _layout.participants) {
      final cx = _layout.columnCenters[p.id]!;
      final linePath = Path()
        ..moveTo(cx, _layout.topY + _layout.headerHeight)
        ..lineTo(cx, _layout.bottomY);
      _drawDashedPath(canvas, linePath, lifelinePaint, 5, 4);
    }

    // 2. Top & bottom participant boxes
    for (final p in _layout.participants) {
      final cx = _layout.columnCenters[p.id]!;
      final w = _layout.boxWidths[p.id]!;
      _paintParticipantBox(
        canvas,
        p,
        Rect.fromLTWH(cx - w / 2, _layout.topY, w, _layout.headerHeight),
      );
      _paintParticipantBox(
        canvas,
        p,
        Rect.fromLTWH(cx - w / 2, _layout.bottomY, w, _layout.headerHeight),
      );
    }

    // 3. Messages & Notes
    for (var i = 0; i < _layout.items.length; i++) {
      final item = _layout.items[i];
      final y = _layout.rowYs[i];
      if (item is MermaidSequenceMessage) {
        _paintMessage(canvas, item, y);
      } else if (item is MermaidSequenceNote) {
        _paintNote(canvas, item, y);
      }
    }

    canvas.restore();
  }

  void _paintParticipantBox(Canvas canvas, MermaidParticipant p, Rect rect) {
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(tokens.radiusSm + 2),
    );
    if (!tokens.isDark) {
      canvas.drawShadow(
        Path()..addRRect(rrect),
        Colors.black.withValues(alpha: 0.12),
        2.5,
        false,
      );
    }
    canvas.drawRRect(rrect, Paint()..color = tokens.surface);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = tokens.accent.withValues(alpha: tokens.isDark ? 0.65 : 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35,
    );

    // Subtle accent top bar for editorial clarity
    canvas.drawLine(
      Offset(rect.left + 8, rect.top + 1.5),
      Offset(rect.right - 8, rect.top + 1.5),
      Paint()
        ..color = tokens.accent
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    var textCenterY = rect.center.dy;
    if (p.isActor) {
      _paintMiniActorIcon(canvas, Offset(rect.center.dx, rect.top + 13));
      textCenterY = rect.bottom - 14;
    }

    final tp = TextPainter(
      text: TextSpan(
        text: p.label,
        style: TextStyle(
          color: tokens.textPrimary,
          fontSize: 12.8 * tokens.fontScale,
          fontWeight: FontWeight.w600,
        ),
      ),
      textAlign: TextAlign.center,
      maxLines: 2,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: rect.width - 14);
    tp.paint(
      canvas,
      Offset(rect.center.dx - tp.width / 2, textCenterY - tp.height / 2),
    );
  }

  void _paintMiniActorIcon(Canvas canvas, Offset center) {
    final paint = Paint()
      ..color = tokens.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(Offset(center.dx, center.dy - 4), 3.0, paint);
    canvas.drawLine(
      Offset(center.dx, center.dy - 1),
      Offset(center.dx, center.dy + 5),
      paint,
    );
    canvas.drawLine(
      Offset(center.dx - 4.5, center.dy + 1),
      Offset(center.dx + 4.5, center.dy + 1),
      paint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy + 5),
      Offset(center.dx - 3.5, center.dy + 9),
      paint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy + 5),
      Offset(center.dx + 3.5, center.dy + 9),
      paint,
    );
  }

  void _paintMessage(Canvas canvas, MermaidSequenceMessage msg, double y) {
    final fromX = _layout.columnCenters[msg.from];
    final toX = _layout.columnCenters[msg.to];
    if (fromX == null || toX == null) return;

    final color = msg.dashed
        ? tokens.textSecondary
        : tokens.textPrimary.withValues(alpha: 0.88);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.45
      ..strokeCap = StrokeCap.round;

    if (msg.isSelf) {
      final path = Path()
        ..moveTo(fromX, y)
        ..lineTo(fromX + 34, y)
        ..lineTo(fromX + 34, y + 24)
        ..lineTo(fromX + 2, y + 24);
      if (msg.dashed) {
        _drawDashedPath(canvas, path, paint, 5, 4);
      } else {
        canvas.drawPath(path, paint);
      }
      if (msg.hasArrow) {
        _drawArrowhead(
          canvas,
          Offset(fromX + 20, y + 24),
          Offset(fromX + 1, y + 24),
          color,
        );
      }
      if (msg.label.isNotEmpty) {
        _paintMessageLabel(
          canvas,
          Offset(fromX + 42, y + 12),
          msg.label,
          leftAligned: true,
        );
      }
      return;
    }

    final linePath = Path()
      ..moveTo(fromX, y)
      ..lineTo(toX, y);
    if (msg.dashed) {
      _drawDashedPath(canvas, linePath, paint, 6, 4);
    } else {
      canvas.drawPath(linePath, paint);
    }
    if (msg.hasArrow) {
      _drawArrowhead(canvas, Offset(fromX, y), Offset(toX, y), color);
    }
    if (msg.label.isNotEmpty) {
      _paintMessageLabel(canvas, Offset((fromX + toX) / 2, y - 14), msg.label);
    }
  }

  void _paintMessageLabel(
    Canvas canvas,
    Offset anchor,
    String label, {
    bool leftAligned = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: tokens.textPrimary,
          fontSize: 11.5 * tokens.fontScale,
          fontWeight: FontWeight.w500,
        ),
      ),
      textAlign: leftAligned ? TextAlign.left : TextAlign.center,
      maxLines: 2,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 190);

    final rect = leftAligned
        ? Rect.fromLTWH(
            anchor.dx,
            anchor.dy - tp.height / 2 - 2,
            tp.width + 10,
            tp.height + 4,
          )
        : Rect.fromCenter(
            center: anchor,
            width: tp.width + 12,
            height: tp.height + 4,
          );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(5)),
      Paint()..color = tokens.surfaceElevated.withValues(alpha: 0.92),
    );
    tp.paint(
      canvas,
      Offset(rect.left + (rect.width - tp.width) / 2, rect.top + 2),
    );
  }

  void _paintNote(Canvas canvas, MermaidSequenceNote note, double y) {
    final xs = <double>[
      for (final p in note.participants) ?_layout.columnCenters[p],
    ];
    if (xs.isEmpty) return;

    final tp = TextPainter(
      text: TextSpan(
        text: note.text,
        style: TextStyle(
          color: tokens.textPrimary,
          fontSize: 11.5 * tokens.fontScale,
          height: 1.28,
        ),
      ),
      textAlign: TextAlign.center,
      maxLines: 2,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 180);

    final cardW = math.max(96.0, tp.width + 20);
    final cardH = math.max(28.0, tp.height + 12);

    final double centerX;
    switch (note.position) {
      case MermaidNotePosition.over:
        final minX = xs.reduce(math.min);
        final maxX = xs.reduce(math.max);
        centerX = (minX + maxX) / 2;
      case MermaidNotePosition.leftOf:
        centerX = xs.first - cardW / 2 - 14;
      case MermaidNotePosition.rightOf:
        centerX = xs.first + cardW / 2 + 14;
    }

    final spanW = note.position == MermaidNotePosition.over && xs.length > 1
        ? math.max(cardW, (xs.reduce(math.max) - xs.reduce(math.min)) + 48)
        : cardW;

    final rect = Rect.fromCenter(
      center: Offset(centerX, y + 6),
      width: spanW,
      height: cardH,
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(rrect, Paint()..color = tokens.accentSoft);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = tokens.accent.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
    tp.paint(
      canvas,
      Offset(rect.center.dx - tp.width / 2, rect.center.dy - tp.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _AgpMermaidSequencePainter oldDelegate) =>
      oldDelegate._layout != _layout || oldDelegate.tokens != tokens;
}

// ---------------------------------------------------------------------------
// Shared Vector Primitives
// ---------------------------------------------------------------------------

void _drawArrowhead(Canvas canvas, Offset from, Offset to, Color color) {
  final angle = math.atan2(to.dy - from.dy, to.dx - from.dx);
  const arrowLen = 9.0;
  const halfAngle = 0.42;
  final p1 = Offset(
    to.dx - arrowLen * math.cos(angle - halfAngle),
    to.dy - arrowLen * math.sin(angle - halfAngle),
  );
  final p2 = Offset(
    to.dx - arrowLen * math.cos(angle + halfAngle),
    to.dy - arrowLen * math.sin(angle + halfAngle),
  );
  final head = Path()
    ..moveTo(to.dx, to.dy)
    ..lineTo(p1.dx, p1.dy)
    ..lineTo(p2.dx, p2.dy)
    ..close();
  canvas.drawPath(head, Paint()..color = color);
}

void _drawDashedPath(
  Canvas canvas,
  Path path,
  Paint paint,
  double dashLen,
  double gapLen,
) {
  for (final metric in path.computeMetrics()) {
    var dist = 0.0;
    while (dist < metric.length) {
      final end = math.min(dist + dashLen, metric.length);
      canvas.drawPath(metric.extractPath(dist, end), paint);
      dist += dashLen + gapLen;
    }
  }
}

// ---------------------------------------------------------------------------
// 5. Public Flutter Widget: AgpMermaidCanvas
// ---------------------------------------------------------------------------

/// Native pure-Dart Flutter Mermaid diagram renderer using [AgpThemeTokens].
///
/// Renders flowcharts, sequence diagrams, and state diagrams crisply via
/// [CustomPainter], scales cleanly to responsive viewports (360px..1280px)
/// with zero `RenderFlex` overflows, and displays a clean structured fallback
/// for unsupported Mermaid syntax.
class AgpMermaidCanvas extends StatelessWidget {
  const AgpMermaidCanvas({
    super.key,
    required this.source,
    this.expanded = false,
  });

  final String source;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final diagram = parseMermaidDiagram(source);

    return switch (diagram) {
      MermaidFlowchartDiagram() => _buildLayeredView(
        context,
        tokens,
        _layoutLayeredGraph(
          specs: [
            for (final n in diagram.nodes)
              _GraphNodeSpec(id: n.id, label: n.label, shape: n.shape),
          ],
          edges: diagram.edges,
          subgraphs: diagram.subgraphs,
          direction: diagram.direction,
          fontScale: tokens.fontScale,
        ),
      ),
      MermaidStateDiagram() => _buildLayeredView(
        context,
        tokens,
        _layoutLayeredGraph(
          specs: [
            for (final s in diagram.states)
              _GraphNodeSpec(
                id: s.id,
                label: s.label,
                shape: MermaidNodeShape.rounded,
                isStartDot: s.isStart,
                isEndDot: s.isEnd,
                descriptions: s.descriptions,
              ),
          ],
          edges: [
            for (final t in diagram.transitions)
              MermaidFlowEdge(from: t.from, to: t.to, label: t.label),
          ],
          subgraphs: const <MermaidSubgraph>[],
          direction: diagram.direction,
          fontScale: tokens.fontScale,
        ),
      ),
      MermaidSequenceDiagram() => _buildSequenceView(
        context,
        tokens,
        _layoutSequenceDiagram(diagram, tokens.fontScale),
      ),
      MermaidUnsupportedDiagram() => _MermaidFallbackView(diagram: diagram),
    };
  }

  Widget _buildLayeredView(
    BuildContext context,
    AgpThemeTokens tokens,
    _LayeredGraphLayout layout,
  ) {
    return _ResponsiveDiagramFrame(
      intrinsicSize: layout.size,
      expanded: expanded,
      painter: _AgpMermaidLayeredPainter(layout, tokens: tokens),
    );
  }

  Widget _buildSequenceView(
    BuildContext context,
    AgpThemeTokens tokens,
    _SequenceLayout layout,
  ) {
    return _ResponsiveDiagramFrame(
      intrinsicSize: layout.size,
      expanded: expanded,
      painter: _AgpMermaidSequencePainter(layout, tokens: tokens),
    );
  }
}

class _ResponsiveDiagramFrame extends StatelessWidget {
  const _ResponsiveDiagramFrame({
    required this.intrinsicSize,
    required this.expanded,
    required this.painter,
  });

  final Size intrinsicSize;
  final bool expanded;
  final CustomPainter painter;

  @override
  Widget build(BuildContext context) {
    final maxInlineHeight = expanded ? 680.0 : 440.0;
    const minReadableScale = 0.62;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth.isFinite
            ? math.max(120.0, constraints.maxWidth)
            : intrinsicSize.width;
        final fitScaleW = availW / intrinsicSize.width;
        final fitScaleH = maxInlineHeight / intrinsicSize.height;

        if (expanded) {
          final scale = math.min(1.15, math.min(fitScaleW, fitScaleH));
          final renderW = math.max(
            intrinsicSize.width * math.max(scale, 0.7),
            120.0,
          );
          final renderH = math.max(
            intrinsicSize.height * math.max(scale, 0.7),
            80.0,
          );
          return Center(
            child: SizedBox(
              width: renderW,
              height: renderH,
              child: CustomPaint(
                size: Size(renderW, renderH),
                painter: painter,
              ),
            ),
          );
        }

        // Inline view: fit cleanly inside available width when readable;
        // otherwise keep readable scale with horizontal scroll so 360px
        // viewports never clip or overflow.
        final desiredScale = math.min(1.0, math.min(fitScaleW, fitScaleH));
        if (desiredScale >= minReadableScale) {
          final renderW = intrinsicSize.width * desiredScale;
          final renderH = intrinsicSize.height * desiredScale;
          return Center(
            child: SizedBox(
              width: math.min(renderW, availW),
              height: renderH,
              child: CustomPaint(
                size: Size(renderW, renderH),
                painter: painter,
              ),
            ),
          );
        }

        final readableScale = math.min(
          1.0,
          math.max(minReadableScale, fitScaleH),
        );
        final renderW = intrinsicSize.width * readableScale;
        final renderH = math.min(
          maxInlineHeight,
          intrinsicSize.height * readableScale,
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: math.max(renderW, availW),
            height: renderH,
            child: Center(
              child: SizedBox(
                width: renderW,
                height: renderH,
                child: CustomPaint(
                  size: Size(renderW, renderH),
                  painter: painter,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MermaidFallbackView extends StatelessWidget {
  const _MermaidFallbackView({required this.diagram});

  final MermaidUnsupportedDiagram diagram;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spaceMd,
            vertical: tokens.spaceSm,
          ),
          decoration: BoxDecoration(
            color: tokens.infoSoft,
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            border: Border.all(color: tokens.info.withValues(alpha: 0.35)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.account_tree_outlined,
                  size: 16,
                  color: tokens.info,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  diagram.reason,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textPrimary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (diagram.rawSource.isNotEmpty) ...[
          SizedBox(height: tokens.spaceSm),
          Container(
            padding: EdgeInsets.all(tokens.spaceMd),
            decoration: BoxDecoration(
              color: tokens.codeBg,
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              border: Border.all(color: tokens.codeBorder),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                diagram.rawSource,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontFamilyFallback: const [
                    'JetBrains Mono',
                    'Fira Code',
                    'Consolas',
                    'monospace',
                  ],
                  fontSize: 12.2 * tokens.fontScale,
                  height: 1.45,
                  color: tokens.codeText,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
