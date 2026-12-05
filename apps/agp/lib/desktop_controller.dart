import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'agent_integration_tools.dart';
import 'desktop_agent_actions.dart';
import 'desktop_data_reset.dart';
import 'workspace_store_paths.dart' show requireUnlinkedWorkspaceStores;
import 'desktop_embeddings.dart';
import 'desktop_integrations.dart';
import 'desktop_note_suggestions.dart';
import 'desktop_notes.dart';
import 'desktop_mcp.dart';
import 'desktop_mcp_meeting_tools.dart';
import 'desktop_mcp_server.dart';
import 'desktop_notes_timeline.dart';
import 'desktop_personal_memory.dart';
import 'desktop_personal_memory_learner.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_chatgpt.dart';
import 'installed_agents.dart';
import 'desktop_route_consent.dart';
import 'desktop_summary_templates.dart';
import 'desktop_synthesis.dart';
import 'desktop_usage.dart';
import 'desktop_web_search.dart';
import 'export/desktop_report.dart';
import 'subtitle_import.dart';
import 'transcript_limits.dart';
import 'ui/preferences/ui_preferences_store.dart';
import 'ui/preferences/ui_preferences_tool.dart';
import 'workspace_resources.dart';

export 'desktop_provider_profiles.dart' show SessionProvider;

String newId() =>
    'd${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';

typedef _SynthesisAuthorization = ({
  ProviderRoute route,
  LiveProvider provider,
  bool inherited,
  String nonce,
  String proof,
});

class SavedTurn {
  SavedTurn(this.runId, this.question, {this.submissionSequence});
  final int? submissionSequence;

  final String runId, question;
  AnswerPresentation? get presentation =>
      AnswerPresentation.restore(answer?['presentation']);

  List<NoteLink> get noteLinks => decodeNoteLinks(answer?['noteLinks']);
  List<NoteCitation> get noteCitations =>
      _decodeNoteCitations(answer?['noteEvidence']);

  /// Personal memory entries the answer relied on.
  List<PersonalEvidence> get personalEvidence => [
    for (final item
        in answer?['personalEvidence'] as List<Object?>? ?? const [])
      if (item case {'entry': final int id})
        (
          id: id,
          fingerprint: item['fingerprint'] as String?,
          endUtf16: item['end_utf16'] as int?,
        ),
  ];

  /// Web pages the answer cites. Shown as web links, never as meeting
  /// evidence; only `https` links are kept.
  List<WebSource> get webSources => [
    for (final item in answer?['webEvidence'] as List<Object?>? ?? const [])
      if (item case {'url': final String url} when webSearchLink(url) != null)
        WebSource(
          url: webSearchLink(url)!,
          title: item['title'] is String ? item['title'] as String : '',
        ),
  ];

  /// Caveats the host attached to the answer (corrected sources, cut-offs).
  List<String> get limitations => [
    for (final item in answer?['limitations'] as List<Object?>? ?? const [])
      if (item is String) item,
  ];

  String? get meetingNoteText => citationView.text;

  int? citationNumber(Object ref) {
    final index = citationView.sources.indexWhere(
      (source) => switch ((source, ref)) {
        (SourceRef a, SourceRef b) => sameReportPassage(a, b),
        (NoteCitation a, NoteCitation b) =>
          a.meetingId == b.meetingId &&
              a.noteId == b.noteId &&
              a.revision == b.revision,
        _ => source == ref,
      },
    );
    return index < 0 ? null : index + 1;
  }

  /// Generated only for the display copy. A model-written bracket or token
  /// cannot open a source without first passing the saved citation mapping.
  static final _citationToken = newId();

  String? _citationEnvelope;
  ({String? text, String? markdown, String? token, List<Object> sources})?
  _citationProjection;

  /// The same ordered sources and labels drive inline pills and exports.
  ({String? text, String? markdown, String? token, List<Object> sources})
  get citationView {
    if (status != RunStatus.succeeded || encodedAnswer.isEmpty) {
      return (text: null, markdown: null, token: null, sources: const []);
    }
    if (_citationEnvelope == encodedAnswer && _citationProjection != null) {
      return _citationProjection!;
    }
    final saved = answer!;
    final refs = [
      for (final json in saved['evidence'] as List)
        SourceRef.fromJson(json as Map<String, dynamic>),
    ];
    final text = saved['text'] as String;
    final notes = noteCitations;
    final personal = personalEvidence;
    final web = webSources;
    _citationEnvelope = encodedAnswer;
    if (!saved.containsKey('citationOrder') &&
        !saved.containsKey('citationSpans')) {
      // Pre-mapping answers were rendered verbatim by the original widget.
      return _citationProjection = (
        text: text,
        markdown: text,
        token: null,
        sources: List<Object>.unmodifiable([
          ...refs,
          ...notes,
          ...personal,
          ...web,
        ]),
      );
    }

    final sources = <Object>[];
    final order = saved['citationOrder'];
    if (order is List<Object?>) {
      final groups = {
        'S': refs.iterator,
        'N': notes.iterator,
        'P': personal.iterator,
        'W': web.iterator,
      };
      for (final handle in order) {
        if (handle is! String || handle.isEmpty) continue;
        final group = groups[handle[0]];
        if (group != null && group.moveNext()) sources.add(group.current);
      }
    }
    var token = _citationToken;
    while (text.contains('\uE000$token:')) {
      token = newId();
    }
    final display = StringBuffer();
    var offset = 0;
    if (saved['citationSpans'] case final List<Object?> spans
        when order is List<Object?> && order.length == sources.length) {
      for (final span in spans) {
        if (span
            case {
              'start': final int start,
              'end': final int end,
              'numbers': final List<Object?> numbers,
            }
            when start >= offset && end > start && end <= text.length) {
          if (numbers.isEmpty ||
              numbers.any((n) => n is! int || n < 1 || n > sources.length)) {
            continue;
          }
          final buffer = text.substring(start, end);
          final marker = buffer.trimLeft();
          if (marker != '[${numbers.join(', ')}]') continue;
          display
            ..write(text.substring(offset, start))
            ..write(buffer.substring(0, buffer.length - marker.length));
          for (final number in numbers) {
            display.write('\uE000$token:$number\uE001');
          }
          offset = end;
        }
      }
    }
    return _citationProjection = (
      text: text,
      markdown: (display..write(text.substring(offset))).toString(),
      token: token,
      sources: List<Object>.unmodifiable(sources),
    );
  }

  String encodedAnswer = '';
  RunStatus status = RunStatus.queued;
  String reason = '';
  String? _providerRefusalMessage;
  bool bookmarked = false;
  List<StoredReport> reports = const [];
  Map<String, dynamic>? get answer {
    if (status != RunStatus.succeeded || encodedAnswer.isEmpty) return null;
    final decoded = jsonDecode(encodedAnswer) as Map<String, dynamic>;
    final version = decoded['version'];
    if (version != 2 ||
        decoded['text'] is! String ||
        decoded['provider'] is! String ||
        decoded['model'] is! String ||
        decoded['modelCalls'] is! int ||
        decoded['toolCalls'] is! int ||
        decoded['sourceSequence'] is! int ||
        decoded['evidence'] is! List<dynamic>) {
      throw const FormatException('Unsupported desktop answer envelope');
    }
    for (final value in decoded['evidence'] as List<dynamic>) {
      SourceRef.fromJson(value as Map<String, dynamic>);
    }
    for (final value
        in decoded['contextEvidence'] as List<Object?>? ?? const []) {
      SourceRef.fromJson(value as Map<String, dynamic>);
    }
    _decodeNoteCitations(decoded['noteEvidence']);
    return Map.unmodifiable(decoded);
  }

  static List<NoteCitation> _decodeNoteCitations(Object? value) => [
    for (final item in value as List<Object?>? ?? const [])
      NoteCitation.fromJson(item as Map<String, dynamic>),
  ];

  String get failureDescription => switch (reason) {
    'provider_http' || 'provider_protocol_or_transport' => 'The provider request failed. Check network, model ID and account availability.',
    'provider_credential_in_content' => 'The answer was blocked because a message contained the provider credential.',
    'provider_auth' =>
      'The provider rejected the API key. Check it in Settings → AI models.',
    'provider_forbidden' => [
      "The provider refused this request for this key or model. Check the model's access and your account's limits or guardrails in Settings → AI models.",
      ?_providerRefusalMessage,
    ].join(' '),
    'chatgpt_authorization' =>
      'Reconnect ChatGPT and allow Duo to use your plan.',
    'chatgpt_limit' => 'Your ChatGPT plan or app limit was reached. Check ChatGPT Settings → Usage.',
    'agent_bridge_missing' =>
      'The Duo agent helper is missing. Reinstall the desktop bundle.',
    'agent_start' =>
      'Duo could not start the installed agent. Check its installation.',
    'agent_missing' => 'The installed agent was not found. Check Connections.',
    'agent_auth' => 'Sign in through the installed agent, then send again.',
    'agent_limit' => 'The installed agent reached its usage limit.',
    'agent_failed' || 'agent_protocol' => 'The installed agent could not complete this turn. Check its sign-in, selected model, and CLI version.',
    'provider_billing_not_active' => 'Billing is inactive for this provider. Check the provider account before sending again.',
    'provider_rate_limit' =>
      'The provider rate limit was reached. Wait before sending again.',
    'stale_context_retry' =>
      'The conversation changed while answering. Send the question again.',
    'note_changed' => 'A note the answer used was edited while answering. Send the question again.',
    'personal_memory_changed' => 'Something you told me about yourself was edited or forgotten while answering. Send the question again.',
    'evidence_withdrawn' => 'A meeting the answer relied on was deleted or excluded while answering, so the answer was withheld.',
    'deadline' || 'provider_timeout' =>
      'The request timed out. Provider charges may still apply.',
    'context_budget' ||
    'provider_input_budget' ||
    'provider_context_overflow' => 'The question and its evidence did not fit the selected model. Ask a narrower question.',
    'model_budget' || 'tool_budget' || 'provider_request_budget' =>
      'The answer reached its work limit. Ask a narrower question.',
    'provider_status' || 'model_protocol' || 'provider_unsupported_part' => 'The model response did not match the adapter protocol. Check model compatibility.',
    _ => 'The answer stopped ($reason). No automatic retry was made.',
  };
}

List<ContextSourceRef>? _decodeContextRefs(Object? value) {
  if (value == null) return const [];
  if (value is! List<Object?>) return null;
  final refs = <ContextSourceRef>[];
  for (final entry in value) {
    if (entry is! Map<String, Object?> ||
        entry['type'] != 'source' ||
        entry['id'] is! String ||
        entry['revision'] is! int ||
        (entry.containsKey('historical') && entry['historical'] is! bool)) {
      return null;
    }
    refs.add((
      sourceId: entry['id'] as String,
      revision: entry['revision'] as int,
      historical: entry['historical'] == true,
    ));
  }
  return refs;
}

HistoricalAnswer? _decodeContextAnswer(String encoded) {
  final answer = jsonDecode(encoded);
  if (answer case {
    'version': 2,
    'automaticContext': true,
    'text': final String text,
    'evidence': final List<Object?> evidence,
  }) {
    final direct = _decodeContextRefs(evidence);
    final inherited = _decodeContextRefs(answer['contextEvidence']);
    if (direct == null || inherited == null) return null;
    return HistoricalAnswer(text, references: {...direct, ...inherited});
  }
  return null;
}

/// Checks the archived revisions behind prior answers and chat continuations.
final class ArchiveEvidenceReader implements ContextEvidenceReader {
  ArchiveEvidenceReader(this.memory, {this.meetingId});

  final MemoryStore memory;
  final String? meetingId;

  @override
  Future<int> version() => memory.sequence;

  @override
  Future<bool> isEligible(ContextSourceRef ref) async {
    final head = await memory.readSource(ref.sourceId);
    if (head == null ||
        head.state != SourceState.active ||
        (meetingId != null && head.input.meetingId != meetingId)) {
      return false;
    }
    if (head.input.revision == ref.revision) return true;
    if (!ref.historical) return false;
    final original = await memory.readSource(
      ref.sourceId,
      revision: ref.revision,
    );
    return original != null &&
        original.state == SourceState.active &&
        (meetingId == null || original.input.meetingId == meetingId);
  }

  // Desktop investigations obtain fresh passages through the assistant's
  // search and research tools.
  @override
  Future<String?> readExcerpt(ContextSourceRef ref) async => null;
}

String? _askContextFailure(Object error) => switch (error) {
  ChatContextException(:final failure) => switch (failure) {
    ContextFailure.cancelled => 'cancelled',
    ContextFailure.requestTooLarge => 'context_budget',
    ContextFailure.staleChat ||
    ContextFailure.staleEvidence => 'stale_context_retry',
  },
  MemoryException(code: 'evidence_withdrawn') => 'evidence_withdrawn',
  MemoryException(code: 'context_conflict' || 'policy_denied') =>
    'stale_context_retry',
  _ => null,
};

/// Id of the example meeting that "Try an example meeting" adds.
const syntheticMeetingId = 'synthetic-planning';

/// Owns all disk/provider activity. The UI never handles database queries or
/// transport execution. Investigations and synthesis serialize provider work.
class DesktopController extends ChangeNotifier {
  DesktopController._(
    this.directory,
    this.memory,
    this.chat,
    this._lock,
    this._openEmbeddingWorker,
    this._providerProfiles,
    this.personalMemory,
    this.integrations,
    this._uiPreferences,
    this.mcp,
    this.webSearch,
    AgentIntegrations? agentIntegrations,
  ) : _agentIntegrations =
          agentIntegrations ?? DesktopIntegrationsForAgent(integrations) {
    _providerProfiles.plans.onAuthorizationLost = (id) {
      if (_closing) return;
      _connectionCredentials.remove(id);
      _connectionUpdated(id);
      notifyListeners();
    };
  }
  final Directory directory;
  late final usage = DesktopUsage(directory);

  /// Clears provider history in this workspace.
  void clearUsageHistory() => usage.clear();
  final DesktopIntegrations integrations;

  /// What chat's Calendar and Slack tools use: [integrations], or a test
  /// fake passed to [open].
  final AgentIntegrations _agentIntegrations;

  /// The MCP servers the user added; their tools are offered in chat.
  final DesktopMcp mcp;

  /// Read-only meeting tools other apps reach through [mcpServer].
  late final meetingTools = DesktopMeetingTools(this);

  /// Duo as a local MCP server for other apps. Off until the user turns it
  /// on in Settings → Integrations.
  late final mcpServer = DesktopMcpServer(
    directory,
    data: meetingTools,
    keyring: mcp.keyring,
  );

  /// The "Agent actions" setting and the actions chat turns asked for.
  late final agentActions = DesktopAgentActions(directory);

  /// The "Web search" setting and its service key.
  final DesktopWebSearch webSearch;

  /// Summary templates, the default, and which one each meeting used.
  late final summaryTemplates = DesktopSummaryTemplates(directory);
  UiPreferencesStore? _uiPreferences;
  UiPreferencesStore? get uiPreferences => _uiPreferences;

  /// Attaches or replaces the host UI preferences store exposed to the chat
  /// companion tool. Owned and disposed by the caller.
  void attachUiPreferences(UiPreferencesStore? store) {
    _uiPreferences = store;
  }

  final MemoryStore memory;
  final DesktopEmbeddingOpener? _openEmbeddingWorker;
  late final embeddings = DesktopEmbeddings(
    directory,
    memory,
    newId,
    () => !_closing && !providerBusy && _sourceBatches == 0,
    () {
      if (!_closing) notifyListeners();
    },
    openWorker: _openEmbeddingWorker,
  );
  final ChatStore chat;
  final DesktopPersonalMemory personalMemory;
  bool _personalMemoryEnabled = false;
  bool get personalMemoryEnabled => _personalMemoryEnabled;
  Completer<void>? _turnChange;
  Completer<void>? _meetingDeletion;
  Set<String> _deletedMeetings = {};
  final _retentionDeletedMeetings = <String>{};
  Set<String> get deletedMeetings => Set.unmodifiable(_deletedMeetings);
  bool deletedByRetentionThisSession(String? id) =>
      _retentionDeletedMeetings.contains(id);
  bool get deletingMeeting => _meetingDeletion != null;
  String? meetingDeletionError;
  String? personalMemoryError;
  final RandomAccessFile _lock;
  late WriterToken _writer;
  final ProviderProfiles _providerProfiles;
  Completer<void>? _profileChange;
  bool get changingProvider => _profileChange != null;
  List<ProviderProfile> get providerProfiles => _providerProfiles.profiles;
  bool get providerKeyringCleanupPending => _providerProfiles.cleanupPending;
  String? providerKeyringCleanupError;
  String? get providerProfilesError => _providerProfiles.loadError;
  String? _connectedProfileId;
  String? get connectedProfileId => _connectedProfileId;
  final _connectionRestoreErrors = <String, String>{};
  final _connectionNotices = <String, String>{};

  /// Why a remembered connection did not reconnect at startup. The user can
  /// reconnect it from Connections.
  String? connectionRestoreError(String id) => _connectionRestoreErrors[id];

  /// Explains a connection that could not be remembered, such as a key used
  /// only until Duo closes because the system keyring is unavailable.
  String? connectionNotice(String id) => _connectionNotices[id];
  SessionProvider? _configuration;
  SessionProvider? get configuration => _configuration;

  ProviderRoute? _headsUpRoute;
  ProviderCredential? _headsUpCredential;
  SessionProvider? _headsUpSession;

  /// A stable session lets capture fence results from a superseded route.
  SessionProvider? get headsUpProvider {
    if (_closing || changingProvider) return null;
    final route = providerRoute(ProviderRole.headsUp);
    if (route == null) {
      _headsUpRoute = null;
      _headsUpCredential = null;
      _headsUpSession = null;
      return configuration?.provider.foregroundChat == true
          ? null
          : configuration;
    }
    final credential = _connectionCredentials[route.connectionId];
    if (_headsUpRoute != route || !identical(_headsUpCredential, credential)) {
      _headsUpRoute = route;
      _headsUpCredential = credential;
      _headsUpSession = _resolveRoute(route);
    }
    return _headsUpSession;
  }

  final _connectionCredentials = <String, ProviderCredential>{};

  ProviderRoute? providerRoute(ProviderRole role) =>
      _providerProfiles.route(role);
  List<ProviderRoute> configuredRoutes(ProviderRole role) => {
    for (final profile in providerProfiles)
      if (role.supports(profile.provider))
        for (final model in profile.models)
          if (model.capability.supports(role))
            (
              connectionId: profile.id,
              model: model.id,
              upstream: model.upstream,
            ),
  }.toList();

  List<ProviderRoute> readyRoutes(ProviderRole role) =>
      configuredRoutes(role)
          .where((route) => connectionAuthorized(route.connectionId))
          .toList();

  String routeLabel(ProviderRoute route) =>
      '${_providerProfiles.find(route.connectionId).name} · ${route.model}'
      '${route.upstream == null ? "" : " via ${route.upstream}"}';

  Future<void> setConnectionModels(String id, List<ConnectionModel> models) =>
      _changeProviderProfile(() => _providerProfiles.setModels(id, models));

  bool connectionAuthorized(String id) =>
      _connectionCredentials.containsKey(id);
  ProviderCredential? connectionCredential(String id) =>
      _connectionCredentials[id];

  /// Resolves only explicitly authorized sessions. An assigned but
  /// disconnected route stays unavailable until that connection is unlocked.
  SessionProvider? providerForRole(ProviderRole role) {
    if (role == ProviderRole.chat) return configuration;
    if (role == ProviderRole.headsUp) return headsUpProvider;
    final route = providerRoute(role);
    if (route == null && role == ProviderRole.noteSuggestions) {
      // Note suggestions default to the memory model.
      return providerForRole(ProviderRole.memory);
    }
    return route == null
        ? (role.inheritsChat && configuration?.provider.foregroundChat != true
              ? configuration
              : null)
        : _resolveRoute(route);
  }

  final _resolvedRoutes = <ProviderRoute, SessionProvider>{};

  SessionProvider? _resolveRoute(ProviderRoute route) {
    final credential = _connectionCredentials[route.connectionId];
    if (credential == null) return null;
    final prior = _resolvedRoutes[route];
    if (prior != null && identical(prior.credential, credential)) return prior;
    return _resolvedRoutes[route] = SessionProvider.withCredential(
      route.model,
      credential,
      upstream: route.upstream,
    );
  }

  /// Connects a saved connection. Without [key] the key comes from the
  /// system keyring, or none is needed for Ollama. A typed key is always saved
  /// in the keyring first; only when no keyring can store it does it last
  /// until Duo closes, with a notice. The connection then reconnects at every
  /// startup until the user disconnects it.
  bool signingInToChatGpt = false;
  String chatGptSignInStatus = '';
  Future<bool> takeChatGptWelcome() => _providerProfiles.plans.takeWelcome();
  String planModelLabel(String id, String model) =>
      _providerProfiles.plans.modelLabel(id, model);
  Future<void> manageChatGptUsage() =>
      integrations.openUrl(chatGptUsageSettings);
  void cancelChatGptSignIn() => _providerProfiles.plans.cancelSignIn();

  Future<void> connectChatGpt({String? profileId}) =>
      _changeProviderProfile(() async {
        signingInToChatGpt = true;
        chatGptSignInStatus = 'Finish signing in in your browser.';
        notifyListeners();
        try {
          final id = profileId ?? await _providerProfiles.addPlan();
          final account = await _providerProfiles.planAccount(id);
          final signingIn = !account.enabled;
          if (signingIn) {
            try {
              await account.signIn(
                integrations.openUrl,
                onCallback: () {
                  chatGptSignInStatus = 'Verifying your ChatGPT account…';
                  notifyListeners();
                },
              );
            } catch (_) {
              if (profileId == null && !account.registered) {
                final retired = await _providerProfiles.delete(id);
                if (retired) await _cleanProviderKeyring();
              }
              rethrow;
            }
          }
          chatGptSignInStatus = 'Loading your eligible models…';
          notifyListeners();
          final catalog = await account.models();
          if (_closing) return;
          await _providerProfiles.setPlanCatalog(
            id,
            catalog,
            account.email,
            activate: signingIn,
          );
          _connectionCredentials[id] = account.credential();
          _connectionRestoreErrors.remove(id);
          _connectionNotices.remove(id);
          if (!_providerProfiles.find(id).remembersKey) {
            _connectionNotices[id] = 'The system keyring is unavailable. This ChatGPT session lasts until Duo closes.';
          }
          _connectionUpdated(id);
        } finally {
          signingInToChatGpt = false;
        }
      });

  Future<void> useInstalledAgent(LiveProvider provider) =>
      _changeProviderProfile(() async {
        if (!provider.installed ||
            await InstalledAgents.find(provider) == null) {
          throw const ProviderProfileException(
            'Install the selected agent and sign in with its CLI.',
          );
        }
        final previous = providerProfiles
            .where((p) => p.provider == provider)
            .firstOrNull;
        final id =
            previous?.id ??
            (await _providerProfiles.save(
              name: providerName(provider),
              provider: provider,
              model: 'default',
              keyChange: ProfileKeyChange.keep,
              key: '',
            )).id;
        final route = providerRoute(ProviderRole.chat);
        _connectionCredentials[id] = ProviderCredential(provider, '');
        _connectionRestoreErrors.remove(id);
        await _providerProfiles.setAutoConnect(id, true);
        if (route?.connectionId != id) {
          await _providerProfiles.assign(ProviderRole.chat, (
            connectionId: id,
            model: previous?.modelId ?? 'default',
            upstream: null,
          ));
        }
        _connectionUpdated(id);
      });

  Future<void> authorizeConnection(String id, {String? key}) =>
      _changeProviderProfile(() async {
        final remembered = key == null || await _rememberConnectionKey(id, key);
        final credential = await _providerProfiles.authorize(
          id,
          sessionKey: key,
        );
        if (_closing) return;
        _connectionCredentials[id] = credential;
        _connectionRestoreErrors.remove(id);
        if (remembered) _connectionNotices.remove(id);
        _connectionUpdated(id);
        if (remembered) await _providerProfiles.setAutoConnect(id, true);
      });

  /// Saves a typed key in the keyring for an existing connection. Returns
  /// false, with a notice, when the keyring cannot store it.
  Future<bool> _rememberConnectionKey(String id, String key) async {
    final profile = _providerProfiles.find(id);
    if (profile.provider == LiveProvider.local) return true;
    try {
      final saved = await _providerProfiles.save(
        id: id,
        name: profile.name,
        provider: profile.provider,
        model: profile.modelId,
        keyChange: ProfileKeyChange.remember,
        key: key,
      );
      if (saved.retiredKey) await _cleanProviderKeyring();
      return true;
    } on ProviderKeyringException catch (error) {
      if (error.problem == KeyringProblem.writeUnconfirmed) rethrow;
      _connectionNotices[id] = _keyringFallbackNotice(error.problem);
      return false;
    }
  }

  static String _keyringFallbackNotice(KeyringProblem problem) =>
      '${problem == KeyringProblem.locked ? "The system keyring is locked" : "No system keyring is available"}, '
      'so this key works only until Duo closes. '
      '${Platform.isLinux ? "Install or unlock a Secret Service keyring, such as GNOME Keyring or KWallet, " : "Check Windows Credential Manager, "}'
      'then connect again to remember it.';

  /// Disconnecting is remembered: the connection stays off after restart,
  /// and background synthesis enrolled on it is turned off.
  Future<void> disconnectConnection(
    String id,
  ) => _changeProviderProfile(() async {
    if (_savedSynthesisAuthorization?.route.connectionId == id) {
      _clearBackgroundSynthesisAuthorization();
    }
    final profile = _providerProfiles.find(id);
    try {
      if (profile.provider == LiveProvider.chatgpt &&
          !await _providerProfiles.signOutPlan(id)) {
        throw const ProviderProfileException(
          'Signed out locally. Open ChatGPT Settings to confirm disconnection.',
        );
      }
    } finally {
      _connectionCredentials.remove(id);
      _connectionRestoreErrors.remove(id);
      _connectionNotices.remove(id);
      _connectionUpdated(id);
      await _providerProfiles.setAutoConnect(id, false);
    }
  });

  /// Reconnects every connection the user left connected. A locked or
  /// missing key leaves that connection waiting for a manual reconnect.
  Future<void> _restoreConnections() async {
    final restoring = [
      for (final profile in providerProfiles)
        if (profile.autoConnect) profile.id,
    ];
    Future<void> restore(String id) async {
      try {
        _connectionCredentials[id] = await _providerProfiles.authorize(id);
      } on ProviderProfileException catch (error) {
        _connectionRestoreErrors[id] = error.message;
      }
    }

    await Future.wait(restoring.map(restore));
    for (final id in restoring) {
      if (_connectionCredentials.containsKey(id)) _connectionUpdated(id);
    }
  }

  Future<void> assignProviderRole(ProviderRole role, ProviderRoute? route) =>
      _changeProviderProfile(() async {
        if (providerRoute(role) == route) return;
        _resolvedRoutes.removeWhere((key, _) => key == providerRoute(role));
        await _providerProfiles.assign(role, route);
        if (role == ProviderRole.chat) {
          _setConnection(
            route == null ? null : _resolveRoute(route),
            profileId: route?.connectionId,
          );
        } else if (role == ProviderRole.memory) {
          _resetMemoryConsent();
          // A new memory route asks again, as it does within one run.
          _personalMemoryConsent.clear();
          if (providerRoute(ProviderRole.noteSuggestions) == null) {
            _noteSuggestionConsent.clear();
          }
        } else if (role == ProviderRole.noteSuggestions) {
          _noteSuggestions?.connectionChanged();
        }
      });

  void _connectionUpdated(String id, {bool keepDirectChat = false}) {
    _resolvedRoutes.removeWhere((route, _) => route.connectionId == id);
    final route = providerRoute(ProviderRole.chat);
    if (route?.connectionId == id) {
      _setConnection(_resolveRoute(route!), profileId: id);
    } else if (_connectedProfileId == id) {
      final previous = configuration;
      final direct = keepDirectChat && previous != null
          ? _resolveRoute((
              connectionId: id,
              model: previous.modelId,
              upstream: previous.upstream,
            ))
          : null;
      _setConnection(direct, profileId: direct == null ? null : id);
    }
    if (providerRoute(ProviderRole.memory)?.connectionId == id) {
      _resetMemoryConsent();
    }
    if (providerRoute(ProviderRole.noteSuggestions)?.connectionId == id) {
      _noteSuggestions?.connectionChanged();
    }
  }

  void _resetMemoryConsent() {
    _stopBackgroundSynthesis();
    _personalMemoryEnabled = false;
    personalMemoryError = null;
    _backgroundSynthesisError = null;
    _noteSuggestions?.connectionChanged();
    _learner?.connectionChanged();
  }

  ({SessionProvider provider, http.Client? client})? _backgroundConsent;
  _SynthesisAuthorization? _savedSynthesisAuthorization;
  http.Client? _backgroundClient;
  bool _backgroundFailurePaused = false;
  File get _synthesisPreference =>
      File(p.join(directory.path, 'background-synthesis.json'));
  Future<void>? _backgroundDrain;
  CancellationController? _backgroundCancellation;
  Timer? _backgroundLeaseWake;
  bool _backgroundWake = false;
  int _sourceBatches = 0;
  Completer<void>? _sourcesSaved;
  int _backgroundSynthesisRevision = 0;
  String? _backgroundSynthesisError;
  bool get backgroundSynthesisEnabled =>
      _savedSynthesisAuthorization != null || _backgroundConsent != null;
  bool get backgroundSynthesisWaiting =>
      _savedSynthesisAuthorization != null &&
      _backgroundConsent == null &&
      !_backgroundFailurePaused;
  bool get backgroundSynthesisPaused => _backgroundFailurePaused;
  bool get backgroundSynthesisRunning => _backgroundCancellation != null;
  bool get providerBusy => _answering || _holdsAnswers;

  /// Desktop work in progress, or a question from another app being
  /// answered.
  bool get _answering => busy || _otherAppAnswers.isNotEmpty;

  /// Work that stops any new answer, from the desktop or another app.
  bool get _holdsAnswers =>
      changingProvider ||
      _noteSuggestions?.running == true ||
      backgroundSynthesisRunning ||
      _turnChange != null ||
      deletingMeeting;
  int get backgroundSynthesisRevision => _backgroundSynthesisRevision;
  String? get backgroundSynthesisError => _backgroundSynthesisError;
  List<Meeting> meetings = [];
  List<SourceSnapshot> sources = [];

  /// The meeting whose transcript is in [sources]. Null while a newly
  /// selected meeting's sources load, so views can show loading, not empty.
  String? sourcesMeetingId;

  /// Whether the meeting in [sourcesMeetingId] already has a meeting
  /// account (summary), read together with its sources.
  bool sourcesMeetingHasAccount = false;
  List<SavedTurn> turns = [];
  // Provider messages may echo request text. Keep them in this session only.
  final _providerRefusalMessages = <String, String>{};
  List<Object> timeline = [];
  DesktopNotes? _notes;
  DesktopNotes get notes => _notes!;
  DesktopNoteSuggestions? _noteSuggestions;
  DesktopNoteSuggestions get noteSuggestions => _noteSuggestions ??=
      DesktopNoteSuggestions(
        notes,
        memory,
        directory,
        connection: () => providerForRole(ProviderRole.noteSuggestions),
        canStart: () => !_closing && !providerBusy,
        newId: newId,
        beginUsage: usage.begin,
        onConsentChanged: _noteSuggestionConsentChanged,
      )..addListener(() {
        if (_closing) return;
        notifyListeners();
        if (_noteSuggestions?.running != true) {
          _scheduleBackgroundSynthesis();
          embeddings.wake();
        }
      });
  Future<void>? _recordingTimelineWrite;
  bool _recordingTimelinePending = false;
  String? recordingTimelineError;

  void captureTimelineChanged() {
    _recordingTimelinePending = true;
    if (_closing || busy || _recordingTimelineWrite != null) return;
    _recordingTimelineWrite = _syncRecordingTimeline().whenComplete(() {
      _recordingTimelineWrite = null;
      if (_recordingTimelinePending) captureTimelineChanged();
    });
  }

  Future<void> _syncRecordingTimeline({bool project = true}) async {
    _recordingTimelinePending = false;
    try {
      final newCaptures = project
          ? notes
                .pendingEvents()
                .where((event) => event.phase == 'started')
                .map((event) => event.meetingId)
                .toSet()
          : null;
      for (final capture in notes.captures) {
        if ((newCaptures == null || newCaptures.contains(capture.id)) &&
            _isCaptureId(capture.id)) {
          await memory.putMeetingIfAbsent(
            recordingMeeting(capture.id, capture.startedAt),
          );
        }
      }
      await flushRecordingTimeline(notes, chat, _writer, branch);
      recordingTimelineError = null;
      if (project && !_closing && !busy) await refresh();
    } catch (_) {
      recordingTimelineError =
          'Recording activity is saved locally and waiting to sync to chat.';
      if (!_closing) notifyListeners();
    }
  }

  Meeting? selectedMeeting;
  SourceSnapshot? selectedSource;
  bool busy = false;
  String? error;
  CancellationController? _cancellation;
  Completer<void>? _active;

  /// The desktop chat's answer in progress.
  _Answer? _desktopAnswer;

  /// Questions from other apps being answered. Each runs on its own branch
  /// beside the desktop chat and never holds up its Send.
  final _otherAppAnswers = <_Answer>{};
  bool _closing = false;
  Future<void>? _closeFuture;
  @visibleForTesting
  Future<void> Function()? beforeProviderDispatch;
  @visibleForTesting
  Future<void> Function()? beforeAnswerCommit;
  @visibleForTesting
  Future<void> Function()? beforePartialEvidenceCommit;
  @visibleForTesting
  Duration? investigationTimeout;
  @visibleForTesting
  http.Client? defaultAskClient;

  /// Meeting metadata for chat, export and MCP. Deleted meetings and meetings
  /// whose sources are all excluded or deleted are hidden. A recording can
  /// have notes before it has a transcript.
  Future<Meeting?> visibleMeeting(
    String id, {
    bool allowPendingRecording = false,
  }) async {
    if (_deletedMeetings.contains(id)) return null;
    final meeting = await memory.readMeeting(id, includeWithdrawn: false);
    if (_deletedMeetings.contains(id)) return null;
    if (meeting != null || !allowPendingRecording) return meeting;

    // Capture can start before the archive has registered its meeting.
    final capture = notes.captures
        .where((c) => c.id == id && c.open)
        .firstOrNull;
    if (capture == null ||
        await memory.hasMeetingId(id) ||
        _deletedMeetings.contains(id)) {
      return null;
    }
    return recordingMeeting(capture.id, capture.startedAt);
  }

  bool _hasWritesFromTurn(String runId) =>
      notes.hasCorrectionsFromTurn(runId) ||
      personalMemory.hasWritesFromTurn(runId);

  /// Failed, cancelled and interrupted read-only answers can be sent again
  /// in place. Turns that already persisted writes are excluded.
  bool canRetry(String runId) {
    final turn = turns.where((t) => t.runId == runId).firstOrNull;
    return turn != null &&
        !_hasWritesFromTurn(runId) &&
        const {
          RunStatus.failed,
          RunStatus.cancelled,
          RunStatus.interrupted,
        }.contains(turn.status);
  }

  Future<void> retry(
    String runId, {
    http.Client? client,
    String? scopedMeetingId,
    bool useExplicitScope = false,
  }) async {
    if (!canStartAnswer || !canRetry(runId)) return;
    final turn = turns.firstWhere((t) => t.runId == runId);
    await _ask(
      turn.question,
      client: client,
      retryRunId: runId,
      scopedMeetingId: scopedMeetingId,
      useExplicitScope: useExplicitScope,
    );
  }

  static const branch = 'desktop-main';

  static Future<DesktopController> open(
    Directory directory, {
    DesktopEmbeddingOpener? openEmbeddingWorker,
    ProviderKeyring providerKeyring = const DesktopProviderKeyring(),
    DesktopIntegrations? integrations,
    UiPreferencesStore? uiPreferences,
    McpConnector? mcpConnector,
    ChatGptAccounts? chatGptAccounts,
    http.Client? webSearchClient,
    @visibleForTesting AgentIntegrations? agentIntegrations,
  }) async {
    final reset = DesktopDataReset(directory);
    await reset.requireRealWorkspace();
    await directory.create(recursive: true);
    // Protect private transcripts and request metadata from other OS accounts.
    if (Platform.isLinux) {
      final result = await Process.run('chmod', ['700', directory.path]);
      if (result.exitCode != 0) {
        throw StateError('Cannot protect support directory');
      }
    }
    final lockPath = p.join(directory.path, 'desktop.lock');
    if (await FileSystemEntity.type(lockPath, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const UnsafeWorkspacePath(
        'Duo cannot open a workspace with a symbolic-link lock file.',
      );
    }
    final lock = await File(lockPath).open(mode: FileMode.append);
    WorkspaceResources.opened(lockPath);
    try {
      await WorkspaceResources.step(
        'open: workspace lock',
        () => lock.lock(FileLock.exclusive),
      );
    } catch (_) {
      await lock.close();
      WorkspaceResources.closed(lockPath);
      throw StateError('Duo is already open for this support directory.');
    }
    late final DesktopPersonalMemory personalMemory;
    try {
      await WorkspaceResources.step(
        'open: recover reset',
        () => reset.recover(providerKeyring),
      );
      requireUnlinkedWorkspaceStores(directory, const [
        'memory.sqlite',
        'chat.sqlite',
        'meeting-notes.sqlite',
        'personal-memory.sqlite',
        DesktopUsage.fileName,
        'provider-profiles-v1.json',
        'background-synthesis.json',
        personalMemoryConsentFile,
        noteSuggestionConsentFile,
        'embeddings.json',
      ]);
      await WorkspaceResources.step(
        'open: clean orphaned speech',
        reset.cleanOrphanedSpeech,
      );
      personalMemory = DesktopPersonalMemory.open(
        p.join(directory.path, 'personal-memory.sqlite'),
      );
    } catch (_) {
      await lock.unlock();
      await lock.close();
      WorkspaceResources.closed(lockPath);
      rethrow;
    }
    final memoryPath = p.join(directory.path, 'memory.sqlite');
    final chatPath = p.join(directory.path, 'chat.sqlite');
    final trace = WorkspaceResources.traceSlowSteps;
    final memory = MemoryStore.open(
      File(memoryPath),
      setup: trace ? traceArchiveStatements : null,
    );
    WorkspaceResources.opened(memoryPath);
    final chat = ChatStore.open(
      File(chatPath),
      setup: trace ? traceChatStatements : null,
    );
    WorkspaceResources.opened(chatPath);
    final controller = DesktopController._(
      directory,
      memory,
      chat,
      lock,
      openEmbeddingWorker,
      ProviderProfiles(directory, providerKeyring, accounts: chatGptAccounts),
      personalMemory,
      integrations ?? DesktopIntegrations(directory, keyring: providerKeyring),
      uiPreferences,
      DesktopMcp(directory, keyring: providerKeyring, connector: mcpConnector),
      DesktopWebSearch(
        directory,
        keyring: providerKeyring,
        client: webSearchClient,
      ),
      agentIntegrations,
    );
    try {
      final step = WorkspaceResources.step;
      controller._writer = await step(
        'open: chat writer',
        () => controller.chat.acquireWriter(newId()),
      );
      await step(
        'open: recover interrupted turns',
        () => controller.chat.recoverInterrupted(controller._writer),
      );
      // A question from another app that was cut off by a crash or quit
      // keeps nothing.
      await step('open: forget other-app questions', () async {
        for (final id in await controller.chat.branchIds(
          prefix: otherAppBranchPrefix,
        )) {
          await controller._forgetOtherAppBranch(id);
        }
      });
      final events = await step('open: chat events', controller._events);
      if (events.isEmpty) {
        await controller.chat.createConversation(
          controller._writer,
          conversationId: 'desktop',
          branchId: branch,
          title: 'Meeting investigations',
        );
      }
      // Queued work is never retried on startup, including crash-before-start.
      for (final event in events) {
        if (event.data case UserSubmitted(:final runId)) {
          if ((await controller.chat.run(runId)).status == RunStatus.queued) {
            await controller.chat.cancel(controller._writer, runId);
          }
        }
      }
      controller._notes = DesktopNotes.open(directory);
      controller._deletedMeetings = await step(
        'open: memory archive',
        controller.memory.deletedMeetingIds,
      );
      final retainedAudio = await controller.memory.meetingsWithRetainedAudio();
      for (final id in controller._deletedMeetings) {
        controller.notes.deleteMeeting(
          id,
          keepAudio: retainedAudio.contains(id),
          retainNotes: await controller.memory.meetingDeletedByRetention(id),
        );
        await controller.chat.retireMeetingActivity(controller._writer, id);
      }
      controller.notes.recoverInterruptedCaptures();
      await step(
        'open: recording timeline',
        () => controller._syncRecordingTimeline(project: false),
      );
      await step('open: refresh', controller.refresh);
      await step('open: usage ledger', controller.usage.openExistingLedger);
      await step('open: provider profiles', controller._providerProfiles.load);
      await step('open: connections', controller._restoreConnections);
      await step(
        'open: background synthesis',
        controller._restoreBackgroundSynthesis,
      );
      controller._syncSavedConsents();
      await step('open: embeddings', controller.embeddings.restore);
      // Remembered integrations refresh in the background; a refusal shows
      // Reconnect in Settings instead of blocking startup.
      unawaited(controller.integrations.restore());
      // Servers the user added start in the background.
      await step('open: mcp servers', controller.mcp.load);
      // Listens only when the user turned it on; a busy port shows in
      // Settings instead of blocking startup.
      await step('open: mcp server', controller.mcpServer.load);
      return controller;
    } catch (_) {
      await controller.close();
      rethrow;
    }
  }

  Future<List<ChatEvent>> _events({String branchId = branch}) async {
    final events = <ChatEvent>[];
    var cursor = 0;
    while (true) {
      final page = await chat.replay(
        afterSequence: cursor,
        limit: 1000,
        branchId: branchId,
      );
      events.addAll(page);
      if (page.length < 1000) break;
      cursor = page.last.sequence;
    }
    return events;
  }

  int transcriptPassageCount = 0;

  Future<void> refresh({bool notify = true}) async {
    final all = <Meeting>[];
    while (true) {
      final page = await memory.listMeetings(offset: all.length);
      all.addAll(page);
      if (page.length < 100) break;
    }
    meetings = all;
    transcriptPassageCount = await memory.liveMeetingSourceCount();
    final projected = _projectTurns(await _events());
    final reports = await chat.readReports(branch);
    for (final turn in projected.turns) {
      final report = reports[turn.runId];
      if (report == null || turn.status != RunStatus.succeeded) continue;
      turn.reports = List.unmodifiable([
        for (final doc in jsonDecode(report) as List)
          StoredReport.fromJson(doc as Map<String, dynamic>),
      ]);
    }
    timeline = projected.timeline;
    turns = projected.turns;
    if (notify) notifyListeners();
  }

  /// The turns and recording activity a branch's events describe.
  ({List<Object> timeline, List<SavedTurn> turns}) _projectTurns(
    List<ChatEvent> events,
  ) {
    final byRun = <String, SavedTurn>{};
    final items = <Object>[];
    for (final event in events) {
      switch (event.data) {
        case UserSubmitted(:final runId, :final text):
          final turn = SavedTurn(
            runId,
            text,
            submissionSequence: event.sequence,
          );
          byRun[runId] = turn;
          items.add(turn);
        case final MeetingActivity activity
            when activity.kind.isRecording &&
                !_deletedMeetings.contains(activity.meetingId):
          items.add(activity);
        case TextAppended(:final runId, :final text):
          byRun[runId]?.encodedAnswer += text;
        case RunChanged(:final runId, :final status, :final reason):
          byRun[runId]?.status = status;
          byRun[runId]?.reason = reason;
          byRun[runId]?._providerRefusalMessage = reason == 'provider_forbidden'
              ? _providerRefusalMessages[runId]
              : null;
        case TurnBookmarkChanged(:final runId, :final bookmarked):
          byRun[runId]?.bookmarked = bookmarked;
        case TurnDeleted(:final runId):
          items.remove(byRun.remove(runId));
          _providerRefusalMessages.remove(runId);
        default:
          break;
      }
    }
    // Fail closed at load, before UI rendering, on unsupported completed payloads.
    for (final turn in byRun.values) {
      if (turn.status == RunStatus.succeeded && turn.answer == null) {
        throw const FormatException('Completed run has no answer envelope');
      }
    }
    final timeline = [
      for (final item in items)
        if (item is! SavedTurn || byRun.containsKey(item.runId)) item,
    ];
    return (
      timeline: timeline,
      turns: timeline.whereType<SavedTurn>().toList(),
    );
  }

  void configure(SessionProvider? value) {
    if (_closing || _answering || changingProvider) return;
    if (value?.provider.speechOnly == true) {
      throw const ProviderProfileException('Choose a chat model.');
    }
    _setConnection(value);
    _syncBackgroundSynthesis();
    _syncSavedConsents();
    notifyListeners();
  }

  void _setConnection(SessionProvider? value, {String? profileId}) {
    if (providerRoute(ProviderRole.memory) == null) _stopBackgroundSynthesis();
    _configuration = value;
    _noteSuggestions?.connectionChanged();
    _learner?.connectionChanged();
    _personalMemoryEnabled = false;
    personalMemoryError = null;
    _connectedProfileId = profileId;
    _backgroundSynthesisError = null;
  }

  Future<void> connectProviderProfile(String id, {String? sessionKey}) =>
      _changeProviderProfile(() async {
        final credential = await _providerProfiles.authorize(
          id,
          sessionKey: sessionKey,
        );
        final profile = _providerProfiles.find(id);
        if (profile.provider.speechOnly) {
          throw const ProviderProfileException('Choose a chat connection.');
        }
        final saved = providerRoute(ProviderRole.chat);
        final connection = saved?.connectionId == id
            ? SessionProvider.withCredential(
                saved!.model,
                credential,
                upstream: saved.upstream,
              )
            : SessionProvider.withCredential(profile.modelId, credential);
        if (!_closing) {
          _connectionCredentials[id] = credential;
          _connectionRestoreErrors.remove(id);
          _setConnection(connection, profileId: id);
          if (sessionKey == null) {
            await _providerProfiles.setAutoConnect(id, true);
          }
        }
      });

  Future<void> saveProviderProfile({
    String? id,
    required String name,
    required LiveProvider provider,
    required String model,
    required ProfileKeyChange keyChange,
    required String key,
    bool authorizeForSession = false,
    String? baseUrl,
  }) => _changeProviderProfile(() async {
    final compatible = provider == LiveProvider.openaiCompatible;
    final replacesConnectedKey =
        id != null &&
        _connectionCredentials[id]?.provider == provider &&
        keyChange == ProfileKeyChange.remember;
    var credential = !authorizeForSession && !replacesConnectedKey
        ? null
        : compatible
        ? compatibleCredential(
            baseUrl ??
                (id == null ? null : _providerProfiles.find(id).baseUrl) ??
                '',
            key,
          )
        : ProviderCredential(provider, key);
    String? notice;
    ({String id, bool retiredKey}) saved;
    try {
      saved = await _providerProfiles.save(
        id: id,
        name: name,
        provider: provider,
        model: model,
        keyChange: keyChange,
        key: key,
        baseUrl: baseUrl,
      );
    } on ProviderKeyringException catch (error) {
      // Without a usable keyring, keep the connection and its key for this
      // run, and say why it cannot be remembered.
      final previous = id == null ? null : _providerProfiles.find(id);
      if (error.problem == KeyringProblem.writeUnconfirmed ||
          credential == null ||
          previous?.remembersKey == true) {
        rethrow;
      }
      saved = await _providerProfiles.save(
        id: id,
        name: name,
        provider: provider,
        model: model,
        keyChange: ProfileKeyChange.keep,
        key: '',
        baseUrl: baseUrl,
      );
      notice = _keyringFallbackNotice(error.problem);
    }
    // A server edited without a new key reconnects with the saved one.
    if (compatible && credential != null && key.isEmpty) {
      credential = await _providerProfiles.authorize(saved.id);
    }
    if (credential != null && !_closing) {
      _connectionCredentials[saved.id] = provider == LiveProvider.openrouter
          ? credential.withUsageScope(saved.id)
          : credential;
      _connectionRestoreErrors.remove(saved.id);
      if (notice == null) {
        _connectionNotices.remove(saved.id);
      } else {
        _connectionNotices[saved.id] = notice;
      }
    } else if (id != null) {
      _connectionCredentials.remove(id);
    }
    if (id != null || credential != null) {
      _connectionUpdated(saved.id, keepDirectChat: replacesConnectedKey);
    }
    if (credential != null &&
        notice == null &&
        (keyChange == ProfileKeyChange.remember ||
            provider == LiveProvider.local ||
            (compatible && keyChange == ProfileKeyChange.keep))) {
      await _providerProfiles.setAutoConnect(saved.id, true);
    }
    if (saved.retiredKey) await _cleanProviderKeyring();
  });

  Future<void> deleteProviderProfile(String id) =>
      _changeProviderProfile(() async {
        if (ProviderRole.values.any(
          (role) => providerRoute(role)?.connectionId == id,
        )) {
          throw const ProviderProfileException(
            'Remove this connection from its roles before deleting it.',
          );
        }
        final profile = _providerProfiles.find(id);
        bool revokeConfirmed = true;
        if (profile.provider == LiveProvider.chatgpt) {
          try {
            revokeConfirmed = await (await _providerProfiles.planAccount(id))
                .signOut();
          } on ProviderProfileException {
            revokeConfirmed = false;
          }
        }
        final retiredKey = await _providerProfiles.delete(id);
        usage.connectionDeleted(id);
        _connectionCredentials.remove(id);
        _connectionRestoreErrors.remove(id);
        _connectionNotices.remove(id);
        _connectionUpdated(id);
        if (retiredKey) await _cleanProviderKeyring();
        if (!revokeConfirmed) {
          throw const ProviderProfileException(
            'Connection removed. Check ChatGPT Settings to confirm remote disconnection.',
          );
        }
      });

  Future<void> retryProviderKeyringCleanup() =>
      _changeProviderProfile(_cleanProviderKeyring);

  Future<void> _cleanProviderKeyring() async {
    try {
      await _providerProfiles.cleanUp();
      providerKeyringCleanupError = null;
    } on ProviderProfileException catch (error) {
      providerKeyringCleanupError = error.message;
    }
  }

  Future<void> _changeProviderProfile(Future<void> Function() operation) async {
    if (_closing || _answering || changingProvider) {
      throw const ProviderProfileException(
        'Wait for current Duo work to finish.',
      );
    }
    final change = _profileChange = Completer<void>();
    notifyListeners();
    try {
      await operation();
    } finally {
      _profileChange = null;
      change.complete();
      _syncBackgroundSynthesis();
      _syncSavedConsents();
      _scheduleBackgroundSynthesis();
      embeddings.wake();
      if (!_closing) notifyListeners();
    }
  }

  ProviderRoute? get _synthesisRoute =>
      providerRoute(ProviderRole.memory) ?? providerRoute(ProviderRole.chat);

  bool _matchesSynthesisRoute(_SynthesisAuthorization saved) =>
      saved.route == _synthesisRoute &&
      saved.inherited == (providerRoute(ProviderRole.memory) == null) &&
      providerProfiles.any(
        (profile) =>
            profile.id == saved.route.connectionId &&
            profile.provider == saved.provider,
      );

  Future<void> _restoreBackgroundSynthesis() async {
    try {
      if (!await _synthesisPreference.exists() ||
          await _synthesisPreference.length() > 4096) {
        return;
      }
      final data = jsonDecode(await _synthesisPreference.readAsString());
      if (data case {
        'version': 1,
        'connection': final String connection,
        'model': final String model,
        'upstream': final String? upstream,
        'provider': final String provider,
        'inherited': final bool inherited,
        'nonce': final String nonce,
        'proof': final String proof,
      }) {
        final saved = _savedSynthesisAuthorization = (
          route: (connectionId: connection, model: model, upstream: upstream),
          provider: LiveProvider.values.byName(provider),
          inherited: inherited,
          nonce: nonce,
          proof: proof,
        );
        if (!_matchesSynthesisRoute(saved)) {
          _clearBackgroundSynthesisAuthorization();
          return;
        }
        final id = saved.route.connectionId;
        // A connection the user disconnected stays off: its key is not read.
        if (!_connectionCredentials.containsKey(id) &&
            !_providerProfiles.find(id).autoConnect) {
          _syncBackgroundSynthesis();
          return;
        }
        try {
          final credential =
              _connectionCredentials[id] ??
              await _providerProfiles.authorize(id);
          if (!_connectionCredentials.containsKey(id) &&
              credential.backgroundSynthesisProof(nonce) == proof) {
            _connectionCredentials[id] = credential;
            if (providerRoute(ProviderRole.chat)?.connectionId == id) {
              _setConnection(
                _resolveRoute(providerRoute(ProviderRole.chat)!),
                profileId: id,
              );
            }
          }
        } on Exception {
          // A locked or unavailable key leaves this exact route waiting.
        }
        _syncBackgroundSynthesis();
        _scheduleBackgroundSynthesis();
      }
    } on FormatException {
      _backgroundSynthesisError =
          'Saved background permission could not be read.';
    } on ArgumentError {
      _backgroundSynthesisError = 'Saved background permission is invalid.';
    }
  }

  void _syncBackgroundSynthesis() {
    final saved = _savedSynthesisAuthorization;
    if (saved == null || _closing) return;
    if (!_matchesSynthesisRoute(saved)) {
      _clearBackgroundSynthesisAuthorization();
      return;
    }
    if (_backgroundFailurePaused) return;
    final config = _resolveRoute(saved.route);
    if (config == null ||
        (saved.inherited && !identical(config, configuration)) ||
        config.credential.backgroundSynthesisProof(saved.nonce) !=
            saved.proof) {
      _stopBackgroundSynthesis();
      return;
    }
    _backgroundConsent = (provider: config, client: _backgroundClient);
  }

  void _clearBackgroundSynthesisAuthorization() {
    _stopBackgroundSynthesis();
    _savedSynthesisAuthorization = null;
    _backgroundClient = null;
    _backgroundFailurePaused = false;
    if (_synthesisPreference.existsSync()) _synthesisPreference.deleteSync();
  }

  /// Persist consent only for a named, assigned route. Direct test sessions
  /// still support explicit in-session authorization.
  void enableBackgroundSynthesis({http.Client? client}) {
    final config = providerForRole(ProviderRole.memory);
    if (_closing || changingProvider || config == null) {
      throw StateError('Connect a provider first.');
    }
    if (backgroundSynthesisEnabled) return;
    final route = _synthesisRoute;
    if (route != null && identical(_resolveRoute(route), config)) {
      final random = Random.secure();
      final nonce = base64Url.encode(
        List.generate(32, (_) => random.nextInt(256)),
      );
      final inherited = providerRoute(ProviderRole.memory) == null;
      final proof = config.credential.backgroundSynthesisProof(nonce);
      final temporary = File('${_synthesisPreference.path}.tmp');
      temporary.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'connection': route.connectionId,
          'model': route.model,
          'upstream': route.upstream,
          'provider': config.provider.name,
          'inherited': inherited,
          'nonce': nonce,
          'proof': proof,
        }),
        flush: true,
      );
      temporary.renameSync(_synthesisPreference.path);
      _savedSynthesisAuthorization = (
        route: route,
        provider: config.provider,
        inherited: inherited,
        nonce: nonce,
        proof: proof,
      );
    }
    _backgroundClient = client;
    _backgroundConsent = (provider: config, client: client);
    _backgroundSynthesisError = null;
    _scheduleBackgroundSynthesis();
    notifyListeners();
  }

  void pauseBackgroundSynthesis() {
    _clearBackgroundSynthesisAuthorization();
    if (!_closing) notifyListeners();
  }

  void retryBackgroundSynthesis() {
    if (!_backgroundFailurePaused || _closing || changingProvider) return;
    _backgroundFailurePaused = false;
    _backgroundSynthesisError = null;
    _syncBackgroundSynthesis();
    _scheduleBackgroundSynthesis();
    notifyListeners();
  }

  void _pauseAfterSynthesisFailure(String message) {
    if (_savedSynthesisAuthorization == null) {
      _clearBackgroundSynthesisAuthorization();
    } else {
      _backgroundFailurePaused = true;
      _stopBackgroundSynthesis();
    }
    _backgroundSynthesisError = message;
  }

  void _stopBackgroundSynthesis() {
    _backgroundConsent = null;
    _backgroundWake = false;
    _backgroundLeaseWake?.cancel();
    _backgroundLeaseWake = null;
    _backgroundCancellation?.cancel();
  }

  /// Wait for the currently scheduled drain. A later source save can wake it
  /// again while the user still has background synthesis enabled.
  Future<void> waitForBackgroundSynthesis() async {
    await _backgroundDrain;
  }

  void _scheduleBackgroundSynthesis() {
    if (_closing || deletingMeeting || _backgroundConsent == null) return;
    _backgroundWake = true;
    if (_backgroundDrain != null ||
        _answering ||
        changingProvider ||
        _sourceBatches != 0) {
      return;
    }
    _backgroundLeaseWake?.cancel();
    _backgroundLeaseWake = null;
    // Coalesce successive saves and give foreground actions a turn first.
    _backgroundDrain = Future<void>(_drainBackgroundSynthesis).whenComplete(() {
      _backgroundDrain = null;
      if (_backgroundWake) _scheduleBackgroundSynthesis();
    });
  }

  Future<void> _drainBackgroundSynthesis() async {
    while (_backgroundWake &&
        !_closing &&
        !_answering &&
        !changingProvider &&
        !deletingMeeting &&
        _sourceBatches == 0) {
      final consent = _backgroundConsent;
      if (consent == null) return;
      _backgroundWake = false;
      final cancellation = _backgroundCancellation = CancellationController();
      notifyListeners();
      try {
        final outcome = await _runSynthesis(
          consent.provider,
          cancellation.token,
          client: consent.client,
          background: true,
        );
        if (outcome.jobId != null) _backgroundSynthesisRevision++;
        if (cancellation.token.isCancelled) continue;
        final reason = outcome.reason ?? '';
        if (reason == 'executor_failed' ||
            reason == 'execution_timeout' ||
            reason.startsWith('provider_') ||
            reason.startsWith('journal_')) {
          _pauseAfterSynthesisFailure(
            'A synthesis request failed. Check the meeting’s job history and provider settings before retrying.',
          );
        } else if (outcome.status == 'idle') {
          final delay = await memory.timeUntilSynthesisLeaseExpiry();
          if (delay != null && !cancellation.token.isCancelled) {
            _backgroundLeaseWake = Timer(delay, _scheduleBackgroundSynthesis);
          }
        } else {
          _backgroundWake = true;
        }
      } catch (_) {
        if (!cancellation.token.isCancelled) {
          _pauseAfterSynthesisFailure(
            'Background synthesis paused. Check local storage and provider settings.',
          );
        }
      } finally {
        _backgroundCancellation = null;
        embeddings.wake();
        if (!_closing) notifyListeners();
      }
      // Yield between jobs so a foreground action or another save can start.
      if (_backgroundWake) await Future<void>.delayed(Duration.zero);
    }
  }

  /// A capture writes several finalized windows. Wait for any in-flight
  /// synthesis before saving, then wake it once for the whole batch.
  Future<void> withFinalizedSourceBatch(Future<void> Function() save) async {
    if (_closing) throw StateError('Duo is closing.');
    _sourceBatches++;
    try {
      // The drain exits after its current step while a source batch is waiting.
      await _backgroundDrain;
      if (_closing) throw StateError('Duo is closing.');
      await save();
    } finally {
      if (--_sourceBatches == 0) {
        _sourcesSaved?.complete();
        _scheduleBackgroundSynthesis();
        embeddings.wake();
      }
    }
  }

  Future<void> deleteMeeting(
    String id, {
    Future<void> Function()? cleanUp,
    bool byRetention = false,
  }) async {
    if (_closing ||
        deletingMeeting ||
        changingProvider ||
        notes.captures.any((capture) => capture.id == id && capture.open)) {
      throw StateError('Stop recording and wait for workspace changes first.');
    }
    requireUnlinkedWorkspaceStores(directory, const [
      'memory.sqlite',
      'chat.sqlite',
      'meeting-notes.sqlite',
    ]);
    final operation = _meetingDeletion = Completer<void>();
    final drain = _backgroundDrain;
    _backgroundWake = false;
    _backgroundCancellation?.cancel();
    meetingDeletionError = null;
    notifyListeners();
    try {
      // Cancel every answer before any lookup. The lookup reads the archive,
      // so it waits for an answer publication that holds the archive
      // transaction. The cancellation makes that publication roll back
      // instead of commit. Other apps' answers stop the same way as the
      // desktop's.
      final desktopUses = _desktopAnswer?.usesMeeting;
      final otherApps = [
        for (final answer in [..._otherAppAnswers])
          (answer: answer, uses: answer.usesMeeting),
      ];
      final otherAppsStopped = <Future<void>>[];
      final bool cancelAnswer;
      if (!byRetention) {
        cancelAnswer = true;
        final causes = <(Completer<String>, Future<bool> Function(String)?)>[];
        final desktopCause = Completer<String>();
        _cancelFor(desktopCause.future);
        causes.add((desktopCause, desktopUses));
        for (final (:answer, :uses) in otherApps) {
          final cause = Completer<String>();
          _cancelAnswer(answer, cause.future);
          causes.add((cause, uses));
          otherAppsStopped.add(answer.done.future);
        }
        // Decided before the meeting is gone, while the lookup still sees it.
        for (final (cause, uses) in causes) {
          cause.complete(_deletionCause(uses, id));
          await cause.future;
        }
      } else {
        cancelAnswer = await desktopUses?.call(id) ?? false;
        if (cancelAnswer) {
          _cancelFor(Future.value('evidence_withdrawn'));
        } else {
          _desktopAnswer?.allowLateRetentionCitation?.call(id);
        }
        for (final (:answer, :uses) in otherApps) {
          if (await uses?.call(id) ?? false) {
            _cancelAnswer(answer, Future.value('evidence_withdrawn'));
            otherAppsStopped.add(answer.done.future);
          } else {
            answer.allowLateRetentionCitation?.call(id);
          }
        }
      }
      // This is the publication fence. Late transcription, synthesis, and
      // answer publication cannot put the retired archive evidence back.
      if (byRetention) {
        final meeting = meetings
            .where((meeting) => meeting.id == id)
            .firstOrNull;
        final started =
            meeting?.startedAt ??
            notes.captures
                .where((capture) => capture.id == id)
                .firstOrNull
                ?.startedAt;
        final date = started?.toUtc().toIso8601String().split('T').first;
        notes.prepareRetainedNotes(
          id,
          [meeting?.title ?? 'Meeting notes', ?date].join(' · '),
        );
      }
      await memory.deleteMeeting(id, byRetention: byRetention);
      _deletedMeetings.add(id);
      if (byRetention) _retentionDeletedMeetings.add(id);
      notes.deleteMeeting(id, keepAudio: byRetention, retainNotes: byRetention);
      _noteSuggestions?.removeMeeting(id);
      unawaited(summaryTemplates.forgetMeeting(id));
      if (selectedMeeting?.id == id) {
        selectedMeeting = null;
        sources = [];
        sourcesMeetingId = null;
      }
      if (selectedSource?.input.meetingId == id) selectedSource = null;
      _backgroundSynthesisRevision++;
      if (cancelAnswer) await _active?.future;
      await Future.wait(otherAppsStopped);
      await drain;
      await _recordingTimelineWrite;
      await chat.retireMeetingActivity(_writer, id);
      await refresh();
      await cleanUp?.call();
    } catch (_) {
      if (!_deletedMeetings.contains(id)) rethrow;
      meetingDeletionError = 'The meeting is hidden. Some local files still need cleanup. Duo retries on restart.';
    } finally {
      _meetingDeletion = null;
      operation.complete();
      if (!_closing) {
        _scheduleBackgroundSynthesis();
        embeddings.wake();
        notifyListeners();
      }
    }
  }

  void reportMeetingCleanupPending() {
    meetingDeletionError = 'A deleted meeting still has local files pending cleanup. Duo retries on restart.';
    if (!_closing) notifyListeners();
  }

  SpeakerNames _selectedSpeakerNames = const SpeakerNames.empty();

  SpeakerNames selectedSpeakerNames(String meetingId) =>
      sourcesMeetingId == meetingId
      ? _selectedSpeakerNames
      : const SpeakerNames.empty();

  Future<bool> Function()? transcriptNavigationGuard;

  Future<bool> confirmTranscriptNavigation() async =>
      await transcriptNavigationGuard?.call() ?? true;

  Future<bool> selectMeeting(
    Meeting meeting, {
    VoidCallback? onSelection,
  }) async {
    if (_deletedMeetings.contains(meeting.id)) return false;
    final switching = selectedMeeting?.id != meeting.id;
    if (switching && !await confirmTranscriptNavigation()) return false;
    if (_deletedMeetings.contains(meeting.id) || _closing) return false;
    onSelection?.call();
    selectedMeeting = meeting;
    selectedSource = null;
    sources = [];
    sourcesMeetingId = null;
    // Show the newly chosen meeting (loading) at once, not the previous one.
    if (switching) notifyListeners();
    final all = <SourceSnapshot>[];
    while (true) {
      final page = await memory.listSources(
        meetingId: meeting.id,
        offset: all.length,
      );
      all.addAll(page);
      if (page.length < 100) break;
    }
    var hasAccount = false;
    try {
      hasAccount =
          await memory.readPage(SynthesisWorker.accountId(meeting.id)) != null;
    } catch (_) {
      // Only chooses the opening tab; the Summary tab reports read errors.
    }
    final names = await memory.speakerNames(meeting.id);
    if (selectedMeeting?.id != meeting.id) return false;
    sources = all;
    _selectedSpeakerNames = names;
    sourcesMeetingId = meeting.id;
    sourcesMeetingHasAccount = hasAccount;
    selectedSource = sources.firstOrNull;
    notifyListeners();
    return true;
  }

  Future<void> inspectCitation(SourceRef ref) async {
    final head = await memory.readSource(ref.sourceId);
    final exact = await memory.readSource(ref.sourceId, revision: ref.revision);
    if (head?.state != SourceState.active ||
        exact?.state != SourceState.active) {
      throw StateError('Citation source is unavailable.');
    }
    selectedSource = exact;
    notifyListeners();
  }

  /// Reopen a saved interrupted span only while its original and policy remain
  /// current. Recheck the durable turn so stale UI callbacks cannot open it.
  Future<SourcePassage> openPartialEvidence(String runId, SourceRef ref) async {
    StateError unavailable() =>
        StateError('This investigation passage is unavailable.');
    final saved = await chat.readPartialEvidence(
      branchId: branch,
      runId: runId,
    );
    if (saved == null || ref.historical) throw unavailable();
    final match = saved.passages
        .where(
          (candidate) =>
              candidate.sourceId == ref.sourceId &&
              candidate.revision == ref.revision &&
              candidate.startUtf16 == ref.startUtf16 &&
              candidate.endUtf16 == ref.endUtf16,
        )
        .firstOrNull;
    if (match == null) throw unavailable();
    try {
      final observation = await memory.observeRun(() async {
        final passage = await memory.readCitedPassage(ref);
        if (passage == null || passage.generation != match.generation) {
          throw unavailable();
        }
        return passage;
      }, expectedPolicy: saved.policyVersion);
      if (await chat.readPartialEvidence(branchId: branch, runId: runId) ==
          null) {
        throw unavailable();
      }
      await memory.observeRun(
        () async => null,
        expectedSequence: observation.sequence,
        expectedPolicy: saved.policyVersion,
      );
      return observation.value;
    } on MemoryException {
      throw unavailable();
    }
  }

  bool get transcriptMutationBusy => _answering || deletingMeeting;

  Future<void> renameSpeaker(
    String meetingId,
    String track,
    String label,
    String? name,
  ) => withFinalizedSourceBatch(() async {
    if (transcriptMutationBusy) {
      throw ArgumentError('Wait for current workspace work to finish.');
    }
    requireUnlinkedWorkspaceStores(directory, const ['memory.sqlite']);
    await memory.setSpeakerName(meetingId, track, label, name);
    _backgroundSynthesisRevision++;
    if (selectedMeeting?.id == meetingId) {
      final names = await memory.speakerNames(meetingId);
      if (selectedMeeting?.id == meetingId) _selectedSpeakerNames = names;
    }
    if (!_closing) notifyListeners();
  });

  Future<void> changeTranscript(
    SourceInput source, {
    String? text,
    String? reason,
  }) => withFinalizedSourceBatch(() async {
    if (_answering || deletingMeeting) {
      throw ArgumentError('Wait for current workspace work to finish.');
    }
    final head = await memory.readSource(source.sourceId);
    if (head?.state != SourceState.active ||
        head?.input.revision != source.revision) {
      throw ArgumentError(
        'This transcript changed. Reopen the current revision.',
      );
    }
    if (text == null) {
      requireUnlinkedWorkspaceStores(directory, const ['memory.sqlite']);
      await memory.deleteSource(
        source.sourceId,
        operationId: newId(),
        expectedRevision: source.revision,
      );
    } else {
      if (!transcriptFits(text) || text.trim().isEmpty) {
        throw ArgumentError('Enter transcript text within the size limit.');
      }
      if (reason == null || reason.trim().isEmpty) {
        throw ArgumentError('Enter a correction reason.');
      }
      final current = head!.input;
      final revised = SourceInput(
        eventId: newId(),
        sourceId: current.sourceId,
        revision: current.revision + 1,
        kind: current.kind,
        content: text,
        recordedAt: current.recordedAt,
        ingestedAt: DateTime.now().toUtc(),
        finalized: current.finalized,
        meetingId: current.meetingId,
        speakerLabel: current.speakerLabel,
        speakerPersonId: current.speakerPersonId,
        attribution: current.attribution,
        startMs: current.startMs,
        endMs: current.endMs,
        language: current.language,
        configuredLanguages: current.configuredLanguages,
        reason: reason.trim(),
        replaces: [
          SourceRef(sourceId: current.sourceId, revision: current.revision),
        ],
      );
      await memory.ingest(revised);
      await _recordTranscriptActivity(
        revised,
        MeetingActivityKind.transcriptRevised,
      );
    }
    _backgroundSynthesisRevision++;
    if (selectedMeeting case final meeting?) {
      await selectMeeting(meeting);
    } else {
      selectedSource = null;
      notifyListeners();
    }
    if (text != null && selectedMeeting?.id == source.meetingId) {
      await inspectCitation(
        SourceRef(sourceId: source.sourceId, revision: source.revision + 1),
      );
    }
  });

  Future<void> _saveImport(
    Future<void> Function() save, {
    required bool waitForWorkspace,
  }) async {
    const timeout = Duration(seconds: 15);
    final waiting = Stopwatch();
    while (true) {
      var blocked = false;
      await withFinalizedSourceBatch(() async {
        blocked = _answering || deletingMeeting;
        if (!blocked) await save();
      });
      if (!blocked) return;
      if (!waitForWorkspace) break;
      waiting.start();
      final remaining = timeout - waiting.elapsed;
      if (remaining <= Duration.zero) break;
      // Wait outside the source batch. Only retry when the busy check blocked
      // the save before it could write anything.
      try {
        await Future.wait([
          ?_meetingDeletion?.future,
          ?_active?.future,
          for (final answer in _otherAppAnswers) answer.done.future,
        ]).timeout(remaining);
      } on TimeoutException {
        break;
      }
    }
    throw StateError('Wait for current workspace work to finish.');
  }

  Future<void> importTranscript({
    required Meeting meeting,
    required String sourceId,
    required int revision,
    required String text,
    String? reason,
    bool waitForWorkspace = false,
  }) => _saveImport(waitForWorkspace: waitForWorkspace, () async {
    if (!transcriptFits(text)) throw ArgumentError(transcriptAdmissionMessage);
    final head = await memory.readSource(sourceId);
    if (head != null && head.input.meetingId != meeting.id) {
      throw ArgumentError('Source ID belongs to a different meeting.');
    }
    if (revision != (head?.input.revision ?? 0) + 1) {
      throw ArgumentError('Use the next contiguous source revision.');
    }
    if (revision > 1 && (reason == null || reason.trim().isEmpty)) {
      throw ArgumentError('A correction reason is required.');
    }
    final input = SourceInput(
      eventId: newId(),
      sourceId: sourceId,
      revision: revision,
      kind: SourceKind.transcript,
      content: text,
      recordedAt: head?.input.recordedAt ?? meeting.startedAt,
      ingestedAt: DateTime.now().toUtc(),
      finalized: true,
      meetingId: meeting.id,
      speakerLabel: head?.input.speakerLabel,
      speakerPersonId: head?.input.speakerPersonId,
      attribution: head?.input.attribution ?? 'unknown',
      startMs: head?.input.startMs,
      endMs: head?.input.endMs,
      language: head?.input.language,
      configuredLanguages: head?.input.configuredLanguages ?? const [],
      reason: reason,
    );
    await memory.ingestMeetingSource(meeting, input);
    await _recordTranscriptActivity(
      input,
      revision == 1
          ? MeetingActivityKind.transcriptImported
          : MeetingActivityKind.transcriptRevised,
    );
    await refresh();
    await selectMeeting(meeting);
  });

  /// Saves subtitle turns as a new meeting, one timed transcript passage per
  /// turn, with each cue's time kept for citations.
  Future<void> importSubtitles({
    required Meeting meeting,
    required List<SubtitleTurn> turns,
    bool waitForWorkspace = false,
  }) => _saveImport(waitForWorkspace: waitForWorkspace, () async {
    if (turns.isEmpty) throw ArgumentError('The subtitle file has no text.');
    if (await memory.hasMeetingId(meeting.id)) {
      throw ArgumentError('This meeting already exists.');
    }
    final now = DateTime.now().toUtc();
    final inputs = <SourceInput>[];
    for (final (index, turn) in turns.indexed) {
      if (!transcriptFits(turn.text)) {
        throw ArgumentError(transcriptAdmissionMessage);
      }
      // Zero-padded so passages sharing a start time keep file order.
      final sourceId =
          'subtitles/${meeting.id}/${(index + 1).toString().padLeft(6, '0')}';
      inputs.add(
        SourceInput(
          eventId: 'ingest/$sourceId',
          sourceId: sourceId,
          revision: 1,
          kind: SourceKind.transcript,
          content: turn.text,
          recordedAt: meeting.startedAt.add(
            Duration(milliseconds: turn.startMs),
          ),
          ingestedAt: now,
          finalized: true,
          meetingId: meeting.id,
          speakerLabel: turn.speaker,
          attribution: turn.speaker == null ? 'unknown' : 'provider_attributed',
          startMs: turn.startMs,
          endMs: turn.endMs,
          wordTimings: [
            for (final cue in turn.cues)
              (
                startChar: cue.startChar,
                endChar: cue.endChar,
                startMs: cue.startMs,
                endMs: cue.endMs,
              ),
          ],
        ),
      );
    }
    await memory.ingestMeetingSources(meeting, inputs);
    await _recordTranscriptActivity(
      inputs.first,
      MeetingActivityKind.transcriptImported,
    );
    await refresh();
    await selectMeeting(meeting);
  });

  /// Called after a transcription window has a committed archive receipt.
  /// Replaying a window uses the same source event identity and timestamp.
  Future<void> recordSavedTranscriptWindow(
    String sourceId,
    int revision,
  ) async {
    final source = await memory.readSource(sourceId, revision: revision);
    if (source?.state != SourceState.active ||
        _deletedMeetings.contains(source?.input.meetingId)) {
      return;
    }
    await _recordTranscriptActivity(
      source!.input,
      MeetingActivityKind.transcriptSaved,
    );
    _noteSuggestions?.wake();
  }

  Future<void> _recordTranscriptActivity(
    SourceInput input,
    MeetingActivityKind kind,
  ) {
    if (_deletedMeetings.contains(input.meetingId)) return Future.value();
    final eventId = sha256.convert(utf8.encode(input.eventId));
    return chat.recordMeetingActivity(
      _writer,
      branchId: branch,
      activity: MeetingActivity(
        eventId: 'transcript-$eventId',
        meetingId: input.meetingId!,
        kind: kind,
        occurredAt: input.ingestedAt,
        sourceId: input.sourceId,
        revision: input.revision,
      ),
    );
  }

  Future<void> seedSynthetic() => importTranscript(
    meeting: Meeting(
      id: syntheticMeetingId,
      title: 'Synthetic • Observatory planning',
      startedAt: DateTime.utc(2026, 11, 1, 10),
      timezone: 'UTC',
    ),
    sourceId: 'synthetic-planning-transcript',
    revision: 1,
    text:
        'SYNTHETIC EXPLORATION FIXTURE. No real people or meeting.\n\n'
        'Mira: The observatory open evening is Friday, November 20.\n'
        'Jon: I will book the telescope room by Tuesday.\n'
        'Mira: We still need to decide whether to invite the school group. '
        'The invitation is not approved yet.\n'
        'Jon: Keep the budget at 300 dollars. We did not approve buying a new telescope.',
  );

  Future<void> enableEmbeddings({
    Directory? cache,
    Directory? installedModels,
  }) => _changeEmbeddings(
    () => embeddings.enable(cache: cache, installedModels: installedModels),
  );

  Future<void> disableEmbeddings() => _changeEmbeddings(embeddings.disable);

  Future<void> _changeEmbeddings(Future<void> Function() operation) async {
    if (_closing || providerBusy) {
      throw StateError('Wait for current Duo work to finish.');
    }
    busy = true;
    _active = Completer<void>();
    notifyListeners();
    try {
      await operation();
    } finally {
      busy = false;
      _active!.complete();
      _active = null;
      if (_recordingTimelinePending) captureTimelineChanged();
      _scheduleBackgroundSynthesis();
      embeddings.wake();
      if (!_closing) notifyListeners();
    }
  }

  /// Builds or updates this meeting's summary. [templateId] picks the
  /// summary template; by default the meeting keeps the one it last used, or
  /// the default template. Picking another template queues a fresh pass over
  /// an existing summary so the next build uses the new layout.
  Future<SynthesisOutcome> synthesizeMeeting(
    String meetingId, {
    http.Client? client,
    bool windowed = false,
    String? templateId,
  }) async {
    final config = providerForRole(ProviderRole.memory);
    if (_closing ||
        providerBusy ||
        config == null ||
        selectedMeeting?.id != meetingId) {
      throw StateError('Select a meeting and connect a provider first.');
    }
    final cancellation = _cancellation = CancellationController();
    busy = true;
    _active = Completer<void>();
    notifyListeners();
    try {
      final chosen = summaryTemplates.contains(templateId)
          ? templateId!
          : summaryTemplates.templateFor(meetingId).id;
      final previous =
          summaryTemplates.usedFor(meetingId) ?? SummaryTemplate.generalId;
      if (chosen != previous) await memory.requestAccountRebuild(meetingId);
      return await _runSynthesis(
        config,
        cancellation.token,
        meetingId: meetingId,
        client: client,
        windowed: windowed,
        templateId: chosen,
      );
    } finally {
      _cancellation = null;
      busy = false;
      _active?.complete();
      _active = null;
      if (_recordingTimelinePending) captureTimelineChanged();
      _scheduleBackgroundSynthesis();
      embeddings.wake();
      if (!_closing) notifyListeners();
    }
  }

  Future<SynthesisOutcome> _runSynthesis(
    SessionProvider config,
    CancellationToken cancellation, {
    String? meetingId,
    http.Client? client,
    bool windowed = false,
    bool background = false,
    String? templateId,
  }) async {
    await embeddings.quiesce();
    final used = <String, String>{};
    SummaryTemplateChoice choose(String id) {
      final template = id == meetingId && templateId != null
          ? summaryTemplates.byId(templateId)
          : summaryTemplates.templateFor(id);
      final previous =
          summaryTemplates.usedFor(id) ?? SummaryTemplate.generalId;
      used[id] = template.id;
      return (template: template, reusePrevious: previous == template.id);
    }

    final outcome = await runDesktopSynthesis(
      store: memory,
      meetingId: meetingId,
      provider: config.provider,
      modelId: config.modelId,
      credential: config.credential,
      upstream: config.upstream,
      journalPath: (promptVersion) =>
          p.join(directory.path, 'synthesis-$promptVersion-${newId()}.jsonl'),
      cancel: cancellation,
      client: client,
      windowed: windowed,
      beginUsage: usage.begin,
      background: background,
      templateFor: choose,
    );
    if (outcome.status == 'committed') {
      for (final MapEntry(:key, :value) in used.entries) {
        unawaited(summaryTemplates.rememberFor(key, value));
      }
    }
    return outcome;
  }

  void setPersonalMemoryEnabled(bool enabled) {
    if (_closing ||
        _answering ||
        changingProvider ||
        (enabled && configuration == null)) {
      throw StateError('Connect a chat provider first.');
    }
    _personalMemoryEnabled = enabled;
    personalMemoryError = null;
    final route = providerRoute(ProviderRole.chat);
    if (!enabled) {
      _learner?.connectionChanged();
      _personalMemoryConsent.clear();
    } else if (route != null &&
        identical(_resolveRoute(route), configuration)) {
      // A direct connection without a saved route is shared for this run only.
      _personalMemoryConsent.write(
        route,
        configuration!,
        extra: _memoryRouteBinding(),
      );
    }
    notifyListeners();
  }

  static const personalMemoryConsentFile = 'personal-memory-sharing.json';
  static const noteSuggestionConsentFile = 'note-suggestions-consent.json';
  late final _personalMemoryConsent = RouteConsentFile(
    directory,
    personalMemoryConsentFile,
  );
  late final _noteSuggestionConsent = RouteConsentFile(
    directory,
    noteSuggestionConsentFile,
  );
  bool _applyingConsents = false;

  /// Applies saved consents whose route and credential match what is
  /// connected now. A changed route or key clears the saved consent. A
  /// connection that is not connected yet leaves it waiting.
  void _syncSavedConsents() {
    if (_closing) return;
    final chatRoute = providerRoute(ProviderRole.chat);
    final chatConfig = chatRoute == null ? null : _resolveRoute(chatRoute);
    if (_personalMemoryConsent.read() case final saved?) {
      // Sharing also lets the memory model learn from chat, so the consent
      // covers that route and key too.
      final memoryRoute = _synthesisRoute;
      final memory = routeBindingState(
        saved.extra['memory'],
        route: memoryRoute,
        inherited: providerRoute(ProviderRole.memory) == null,
        config: memoryRoute == null ? null : _resolveRoute(memoryRoute),
      );
      final chat = routeConsentState(
        saved,
        route: chatRoute,
        inherited: false,
        config: chatConfig,
      );
      if (chat == RouteConsentState.stale ||
          memory == RouteConsentState.stale) {
        _personalMemoryConsent.clear();
      } else if (chat == RouteConsentState.active &&
          identical(chatConfig, configuration)) {
        _personalMemoryEnabled = true;
      }
    }
    if (_noteSuggestionConsent.read() case final saved?) {
      final route = _noteSuggestionRoute;
      final config = route == null ? null : _resolveRoute(route);
      final current = providerForRole(ProviderRole.noteSuggestions);
      switch (routeConsentState(
        saved,
        route: route,
        inherited: providerRoute(ProviderRole.noteSuggestions) == null,
        config: config,
      )) {
        case RouteConsentState.stale:
          _noteSuggestionConsent.clear();
        case RouteConsentState.active when identical(config, current):
          _applyingConsents = true;
          try {
            if (noteSuggestions.available) {
              if (saved.extra['manual'] == true) noteSuggestions.consent(true);
              if (saved.extra['automatic'] == true) {
                noteSuggestions.automaticConsent(true);
              }
            }
          } finally {
            _applyingConsents = false;
          }
        default:
          break;
      }
    }
  }

  /// Note suggestions use their own model, else the memory model, else chat.
  ProviderRoute? get _noteSuggestionRoute =>
      providerRoute(ProviderRole.noteSuggestions) ?? _synthesisRoute;

  Map<String, Object?> _memoryRouteBinding() {
    final route = _synthesisRoute;
    if (route == null) return const {};
    return {
      'memory': routeBinding(
        route,
        _resolveRoute(route),
        inherited: providerRoute(ProviderRole.memory) == null,
      ),
    };
  }

  void _noteSuggestionConsentChanged() {
    final suggestions = _noteSuggestions;
    if (_applyingConsents || _closing || suggestions == null) return;
    if (!suggestions.enabled && !suggestions.automaticEnabled) {
      _noteSuggestionConsent.clear();
      return;
    }
    final route = _noteSuggestionRoute;
    final config = providerForRole(ProviderRole.noteSuggestions);
    // A direct connection without a saved route is allowed for this run only.
    if (route == null || config == null) return;
    if (!identical(_resolveRoute(route), config)) return;
    _noteSuggestionConsent.write(
      route,
      config,
      inherited: providerRoute(ProviderRole.noteSuggestions) == null,
      extra: {
        'manual': suggestions.enabled,
        'automatic': suggestions.automaticEnabled,
      },
    );
  }

  void editPersonalMemory(int id, String statement, String? topic) {
    personalMemory.edit(id, statement: statement, topic: topic);
    notifyListeners();
  }

  void restorePersonalMemory(int id) {
    personalMemory.restore(id);
    notifyListeners();
  }

  void forgetPersonalMemory(int id) {
    personalMemory.forget(id);
    notifyListeners();
  }

  Future<void> setTurnBookmarked(String runId, bool bookmarked) => _editTurn(
    () => chat.setTurnBookmarked(
      _writer,
      branchId: branch,
      runId: runId,
      bookmarked: bookmarked,
    ),
  );

  Future<void> retireTurnForMaintenance(String runId) => _editTurn(
    () => chat.deleteTurns(_writer, branchId: branch, runIds: [runId]),
  );

  /// Removes saved reports during a workspace reset.
  Future<void> deleteReports() =>
      _editTurn(() => chat.deleteReports(_writer, branch));

  Future<void> _editTurn(Future<void> Function() edit) async {
    // Another app's answer runs on its own branch, so it does not hold up
    // edits to the desktop chat.
    if (_closing || busy || _holdsAnswers) {
      throw StateError('Wait for the current work to finish.');
    }
    final change = _turnChange = Completer<void>();
    notifyListeners();
    try {
      await edit();
      await refresh(notify: false);
    } finally {
      change.complete();
      _turnChange = null;
      if (!_closing) notifyListeners();
    }
  }

  /// Whether the desktop chat can send. A question from another app being
  /// answered never stops it.
  bool get canStartAnswer =>
      !_closing && !busy && !_holdsAnswers && configuration != null;

  /// Whether a question from another app can start: one at a time, and not
  /// while the desktop is busy.
  bool get canStartOtherAppAnswer => canStartAnswer && _otherAppAnswers.isEmpty;

  bool canSend(String question) => canStartAnswer && question.trim().isNotEmpty;

  static List<String> _answerChunks(String encoded) {
    final scalars = encoded.runes.toList();
    return [
      for (var i = 0; i < scalars.length; i += 4000)
        String.fromCharCodes(scalars.sublist(i, min(i + 4000, scalars.length))),
    ];
  }

  Future<void> ask(
    String question, {
    http.Client? client,
    String? activeRecordingId,
    String? scopedMeetingId,
    bool useExplicitScope = false,
  }) => _ask(
    question,
    client: client,
    activeRecordingId: activeRecordingId,
    scopedMeetingId: scopedMeetingId,
    useExplicitScope: useExplicitScope,
  );

  /// Submission ids of questions another app asked through the MCP server.
  /// Kept in the chat journal, so learning skips them after a restart too.
  static const otherAppSubmissionPrefix = 'mcp-submission-';

  /// Each question from another app runs on its own new branch with this
  /// prefix: no desktop chat history goes in, and nothing it says joins the
  /// user's desktop chat.
  static const otherAppBranchPrefix = 'mcp-ask-';

  /// What the model is told when another app's question reaches an action
  /// that needs the user's approval: a write or send, or a web search while
  /// web search is set to Ask first. Such a turn never waits for a card.
  static const otherAppApprovalMessage =
      "This needs approval in the Duo app; it isn't available to other apps.";

  /// Answers a question from another app (the MCP server's `ask` tool) in a
  /// fresh, isolated context, passes the finished turn to [read], then
  /// deletes it. The turn sees none of the user's desktop chat and gets no
  /// personal memory tools; it keeps the read-only meeting tools.
  Future<T> askFromOtherApp<T>(
    String question, {
    String? scopedMeetingId,
    required Future<T> Function(SavedTurn? turn) read,
  }) async {
    final branchId = '$otherAppBranchPrefix${newId()}';
    await chat.createConversation(
      _writer,
      conversationId: branchId,
      branchId: branchId,
      title: 'Question from another app',
    );
    try {
      await _ask(
        question,
        scopedMeetingId: scopedMeetingId,
        useExplicitScope: true,
        fromOtherApp: true,
        askBranch: branchId,
      );
      final turns = _projectTurns(await _events(branchId: branchId)).turns;
      return await read(turns.lastOrNull);
    } finally {
      await _forgetOtherAppBranch(branchId);
    }
  }

  /// Deletes another app's branch and every row of it: the request, the
  /// answer, tool payloads, the run records and the conversation. Nothing of
  /// it is replayed again. Best effort; a branch that is left over, for
  /// example after a crash, is deleted the next time Duo opens.
  Future<void> _forgetOtherAppBranch(String branchId) async {
    try {
      for (final event in await _events(branchId: branchId)) {
        if (event.data case UserSubmitted(:final runId)
            when (await chat.run(runId)).status == RunStatus.queued) {
          await chat.cancel(_writer, runId);
        }
      }
      await chat.deleteBranch(_writer, branchId);
    } on Object {
      // Left for the cleanup at open.
    }
  }

  Future<void> _ask(
    String question, {
    http.Client? client,
    String? activeRecordingId,
    String? retryRunId,
    String? scopedMeetingId,
    bool useExplicitScope = false,
    bool fromOtherApp = false,
    String askBranch = branch,
  }) async {
    // Another app's question changes nothing and teaches Duo nothing about
    // the user.
    final readOnly = fromOtherApp;
    // Another app's question never sees or joins the desktop chat.
    assert(fromOtherApp == (askBranch != branch));
    if (question.trim().isEmpty || question.length > 4000) {
      throw ArgumentError('Enter a question of 1–4,000 characters.');
    }
    final config = configuration;
    if (config == null ||
        !(fromOtherApp ? canStartOtherAppAnswer : canStartAnswer)) {
      throw StateError('Configure a provider first.');
    }
    if (config.credential.containsOpenRouterCredential(question) ||
        _connectionCredentials.values.any(
          (credential) => credential.containsOpenRouterCredential(question),
        )) {
      throw ArgumentError('Remove the provider credential from the question.');
    }
    // Another app's answer is not shown in the desktop chat: it leaves the
    // desktop's busy state, Stop button and error alone.
    final inFlight = _Answer();
    if (fromOtherApp) {
      _otherAppAnswers.add(inFlight);
    } else {
      busy = true;
      _active = inFlight.done;
      error = null;
      _cancellation = inFlight.cancellation;
      _desktopAnswer = inFlight;
    }
    final cancellation = inFlight.cancellation;
    bool isCancelled() => _closing || cancellation.token.isCancelled;
    notifyListeners();
    final attemptId = newId();
    final id = retryRunId ?? attemptId;
    final scopeAtSend = useExplicitScope
        ? scopedMeetingId
        : selectedMeeting?.id;
    inFlight.usesMeeting = (meeting) async =>
        meeting == scopeAtSend || meeting == activeRecordingId;
    final ai = Genkit(isDevEnv: false, promptDir: null);
    RequestJournal? journal, compactionJournal;
    var started = false;
    var published = false;
    try {
      await _recordingTimelineWrite;
      if (retryRunId == null) {
        await chat.submit(
          _writer,
          branchId: askBranch,
          expectedVersion: (await chat.branchHead(askBranch)).version,
          submissionId: fromOtherApp
              ? '$otherAppSubmissionPrefix$id'
              : 'submission-$id',
          runId: id,
          text: question,
        );
        await chat.startRun(_writer, id);
      } else {
        if (_hasWritesFromTurn(id)) return;
        final attempt = (await chat.attempts(id)).lastOrNull;
        if (!await chat.resumeReadOnlyRun(
          _writer,
          id,
          expectedAttempt: attempt?.number ?? 0,
        )) {
          return;
        }
      }
      started = true;
      _providerRefusalMessages.remove(id);
      inFlight.runId = id;
      if (isCancelled()) _cancelAnswer(inFlight);
      if (!fromOtherApp) await refresh();
      await embeddings.quiesce();
      journal = RequestJournal.create(
        p.join(directory.path, 'request-$attemptId.jsonl'),
      );
      final timeout = investigationTimeout;
      final deadline = timeout == null ? null : DateTime.now().add(timeout);
      ChatContext? answerContext;
      final run = await AnswerRun.start(memory, runId: id);
      inFlight.allowLateRetentionCitation = run.allowLateRetentionCitation;
      final activeRecording = activeRecordingId == null
          ? null
          : await visibleMeeting(
              activeRecordingId,
              allowPendingRecording: true,
            );
      // Installed agents keep the selected scope to limit their tools.
      final openMeeting =
          scopeAtSend == null || _deletedMeetings.contains(scopeAtSend)
          ? null
          : scopeAtSend == activeRecording?.id
          ? activeRecording
          : config.provider.installed
          ? meetings.where((meeting) => meeting.id == scopeAtSend).firstOrNull
          : await visibleMeeting(scopeAtSend);
      if (config.provider.installed &&
          scopeAtSend != null &&
          openMeeting == null) {
        throw const AgentFailure('evidence_withdrawn');
      }
      PersonalMemoryTools? personalTools;
      // Revision of every note shown to the model or written by this Send.
      final deliveredNotes = <NoteLink, String>{};
      inFlight.usesMeeting = (meeting) async {
        if (meeting == scopeAtSend ||
            meeting == activeRecordingId ||
            deliveredNotes.keys.any((note) => note.meetingId == meeting)) {
          return true;
        }
        final sources = {
          for (final ref in run.deliveredRevisions) ref.sourceId,
          if (answerContext case final context?)
            for (final ref in context.checkedReferences) ref.sourceId,
        };
        for (final source in sources) {
          if (await memory.sourceMeetingId(source) == meeting) return true;
        }
        return false;
      };
      bool notesUnchanged() => deliveredNotes.entries.every(
        (e) => notes.readNote(e.key)?.revision == e.value,
      );
      Future<void> Function()? checkCompactionDispatch;
      void checkLocalEvidence() {
        if (personalTools?.deliveredUnchanged == false) {
          throw const AgentFailure('personal_memory_changed');
        }
        if (!notesUnchanged()) throw const AgentFailure('note_changed');
      }

      Future<void> checkDispatch() async {
        await beforeProviderDispatch?.call();
        try {
          if (answerContext case final context?) {
            await context.ensureDialogueCurrent(isCancelled: isCancelled);
          } else {
            await checkCompactionDispatch?.call();
          }
          await run.checkpoint(requireCurrent: true);
          checkLocalEvidence();
        } catch (e) {
          final code = _askContextFailure(e);
          if (code != null) throw AgentFailure(code);
          rethrow;
        }
      }

      final effectiveClient = client ?? defaultAskClient;
      final registration = config.provider.installed
          ? null
          : LiveModelRegistration(
              ai: ai,
              provider: config.provider,
              credential: config.credential,
              modelName: config.modelId,
              upstream: config.upstream,
              journal: journal,
              client: effectiveClient,
              limits: const ProviderLimits(maxRequests: null),
              deadline: deadline,
              beforeDispatch: checkDispatch,
              beginUsage: usage.begin,
            );
      final selectedModel =
          registration?.model ??
          modelRef<dynamic>(
            'duo_installed/${config.provider.name}/${config.modelId}',
          );
      final capabilities =
          registration?.capabilities ??
          ModelCapabilities(
            modelName: selectedModel.name,
            locality: ModelLocality.remote,
            toolCalling: true,
            maxContextCharacters: 32000,
            transportCancellation: true,
          );
      final chatContextBytes = registration?.chatContextBytes ?? 10000;
      final hasCompactionOverride =
          providerRoute(ProviderRole.compaction) != null;
      final compactionProvider = hasCompactionOverride
          ? providerForRole(ProviderRole.compaction)
          : null;
      final compactionUsesChatRoute =
          !hasCompactionOverride ||
          (identical(compactionProvider?.credential, config.credential) &&
              compactionProvider?.modelId == config.modelId &&
              compactionProvider?.upstream == config.upstream);
      final compactionRegistration = retryRunId != null
          ? null
          : !hasCompactionOverride
          ? registration
          : compactionProvider == null
          ? null
          : LiveModelRegistration(
              ai: ai,
              provider: compactionProvider.provider,
              credential: compactionProvider.credential,
              modelName: compactionProvider.modelId,
              upstream: compactionProvider.upstream,
              registrationSuffix: 'compaction',
              journal: compactionJournal = RequestJournal.create(
                p.join(directory.path, 'compaction-$attemptId.jsonl'),
              ),
              client: effectiveClient,
              limits: const ProviderLimits(maxRequests: 1),
              deadline: deadline,
              beforeDispatch: checkDispatch,
              beginUsage: usage.begin,
            );
      final historyMeetingId = config.provider.installed ? scopeAtSend : null;
      final context = answerContext =
          await ChatContextAssembler(
            chat,
            decodeAnswer: _decodeContextAnswer,
            evidenceReader: ArchiveEvidenceReader(
              memory,
              meetingId: historyMeetingId,
            ),
          ).assemble(
            writer: _writer,
            branchId: askBranch,
            runId: id,
            isCancelled: isCancelled,
            limits: ContextLimits(
              maxBytes: max(
                // Keep room for provider framing and structured tool replies.
                chatContextBytes - reportToolContextBytes - 384,
                utf8.encode(jsonEncode(question)).length + 512,
              ),
              maxHistoryTurns: 16,
              maxEvidenceChecks: 64,
            ),
            loadContinuation: retryRunId != null || config.provider.installed,
            dialogueOnly: true,
            compaction: compactionRegistration == null
                ? null
                : ChatCompaction(
                    maxInputBytes:
                        registration?.continuationInputBytes ?? 24000,
                    maxSummaryBytes: min(2800, chatContextBytes ~/ 3),
                    persistToBranch: historyMeetingId == null,
                    summarize: (input, ensureCurrent) async {
                      checkCompactionDispatch = ensureCurrent;
                      try {
                        return await compactionRegistration
                            .summarizeChatContinuation(
                              input,
                              cancel: cancellation.token,
                            );
                      } on AgentFailure catch (error) {
                        // A 403 can be specific to the summarization request.
                        if (compactionUsesChatRoute &&
                            error.isProviderAuthorizationFailure &&
                            error.code != 'provider_forbidden') {
                          rethrow;
                        }
                        // A failed summary falls back to plain history.
                        if (error.isProviderAuthorizationFailure ||
                            error.code.startsWith('provider_')) {
                          return null;
                        }
                        rethrow;
                      } finally {
                        checkCompactionDispatch = null;
                      }
                    },
                  ),
          );
      final history = <ChatTurn>[
        if (context.continuation case final summary?)
          ChatTurn.assistant(
            'Summary of our earlier conversation: ${summary.text}',
          ),
        for (final turn in context.history) ...[
          ChatTurn.user(turn.request.text),
          if (turn.assistantText case final text?) ChatTurn.assistant(text),
        ],
      ];
      final semanticScores = await embeddings.semanticScores();
      // Personal memory stays private to the user: another app's question
      // gets neither its search nor its save tools.
      final personal = personalTools = personalMemoryEnabled && !fromOtherApp
          ? PersonalMemoryTools(
              personalMemory,
              canSave: retryRunId == null && !readOnly,
              sourceRunId: id,
            )
          : null;
      Future<bool> noteMeetingVisible(String meetingId) async =>
          await visibleMeeting(
            meetingId,
            allowPendingRecording: meetingId == activeRecording?.id,
          ) !=
          null;
      final writableMeetings = [
        ...meetings,
        if (activeRecording != null &&
            !meetings.any((m) => m.id == activeRecording.id))
          activeRecording,
      ];
      final webAccess = config.provider.installed
          ? null
          : await webSearch.accessFor(ledger: usage);
      final outcome =
          await AssistantAgent(
            ai: ai,
            model: selectedModel,
            capabilities: capabilities,
            taskRunner: !config.provider.installed
                ? null
                : ({
                    required instructions,
                    required conversation,
                    required tools,
                    required cancel,
                  }) => InstalledAgents.run(
                    provider: config.provider,
                    model: config.modelId,
                    instructions: instructions,
                    conversation: conversation,
                    tools: tools,
                    cancel: cancel,
                    beforeDispatch: checkDispatch,
                    beginUsage: usage.begin,
                    deadline: deadline,
                  ),
            semanticScores: semanticScores,
            // Searches also run in the archive's other languages; no call is
            // made while the archive has one language.
            queryTranslator: registration == null
                ? null
                : QueryTranslator(
                    ai: ai,
                    model: ai.defineModel(
                      name: '${registration.model.name}/translation',
                      fn: (request, ctx) => registration.generate(
                        request,
                        cancel: ctx.cancel,
                        feature: UsageFeature.translation,
                      ),
                    ),
                    locality: registration.capabilities.locality,
                  ),
            userNotes: (meetingId) async {
              if (!await noteMeetingVisible(meetingId)) {
                throw FormatException(
                  'No meeting $meetingId. Use an id from the meeting list.',
                );
              }
              return [
                for (final note in notes.list(meetingId))
                  if (note.author == 'user' ||
                      note.userWritten ||
                      note.correctionRunId != null)
                    UserNote(
                      meetingId: note.meetingId,
                      noteId: note.id,
                      revision: note.revision,
                      text: note.text,
                      author: note.author,
                      offsetMs: note.anchorUnavailable
                          ? null
                          : note.milliseconds,
                    ),
              ];
            },
            onUserNotesShown: (shown) {
              for (final note in shown) {
                deliveredNotes.putIfAbsent((
                  meetingId: note.meetingId,
                  noteId: note.noteId,
                ), () => note.revision);
              }
            },
            notesWriter: _NotesWriter(
              notes,
              writableMeetings,
              id,
              visible: noteMeetingVisible,
              withEvidence: (anchor, write) => memory.publishWithCitations(
                [],
                (_) async {
                  await context.ensureDialogueCurrent(isCancelled: isCancelled);
                  if (isCancelled()) throw const AgentFailure('cancelled');
                  checkLocalEvidence();
                  return write();
                },
                delivered: [...run.deliveredRevisions, ?anchor],
                expectedPolicy: run.policyVersion,
              ),
              onWritten: (note) =>
                  deliveredNotes[(
                        meetingId: note.meetingId,
                        noteId: note.noteId,
                      )] =
                      note.revision,
            ),
            personalMemory: personal,
            learnsPersonalMemory:
                personal != null && personalMemoryLearner.active,
            hostTools: config.provider.installed
                ? const []
                : [
                    if (_uiPreferences case final prefs?)
                      UiPreferencesTool(prefs).toHostTool(),
                    ...integrationAgentTools(_agentIntegrations, runId: id),
                    ...mcp.agentTools(),
                  ],
            // Installed agents get no host tools, so no web search either.
            webSearch: config.provider.installed ? null : webAccess,
            approveAction: agentActions.gateFor(id, attempt: attemptId),
            asksBeforeActions: agentActions.mode == AgentActionMode.ask,
            // Another app's turn has no approval card: the card shows only
            // beside a desktop turn, so waiting would hang the other app.
            approvalUnavailable: fromOtherApp ? otherAppApprovalMessage : null,
            onActionFinished: agentActions.finishedFor(id, attempt: attemptId),
            readOnly:
                retryRunId != null || config.provider.installed || readOnly,
            enableReports: true,
          ).answer(
            run: run,
            question: context.current.text,
            history: history,
            activeRecording: activeRecording,
            selectedMeeting: openMeeting,
            budget: RequestBudget(),
            allowedLocalities: {
              ModelLocality.remote,
              ModelLocality.sameMachine,
            },
            cancel: cancellation.token,
            deadline: deadline,
          );
      if (outcome.saved.isNotEmpty || outcome.forgotten.isNotEmpty) {
        notifyListeners();
      }
      final released = outcome.answer;
      if (isCancelled()) {
        _cancelAnswer(inFlight);
        await inFlight.cancelWrite;
        await chat.finish(
          _writer,
          id,
          RunStatus.cancelled,
          reason: await _cancelReason(inFlight),
        );
      } else if (released != null) {
        await memory.publishWithCitations(
          released.publicationSources,
          (report) async {
            final answer = released.withCheckedSources(report);
            final directRefs = {
              for (final ref in answer.sources)
                (
                  sourceId: ref.sourceId,
                  revision: ref.revision,
                  historical: ref.historical,
                ),
            };
            final inheritedRefs =
                {
                  ...context.checkedReferences,
                  for (final ref in run.deliveredRevisions)
                    (
                      sourceId: ref.sourceId,
                      revision: ref.revision,
                      historical: ref.historical,
                    ),
                }..removeWhere(
                  // A direct citation already covers its revision, whichever
                  // way it is marked.
                  (ref) => directRefs.any(
                    (d) =>
                        d.sourceId == ref.sourceId &&
                        d.revision == ref.revision,
                  ),
                );
            // Sourced answers rejoin later context through source revalidation.
            // Notes and personal memory cannot be revalidated the same way, and
            // ChatContext checks at most 64 references per answer, so withhold
            // answers whose dependencies cannot be preserved. Web pages cannot
            // be revalidated either, and keeping their text out of later turns
            // stops a hostile page from steering follow-ups.
            final automaticContext =
                !outcome.usedPrivateEvidence &&
                !outcome.usedWeb &&
                report.retained.isEmpty &&
                directRefs.length + inheritedRefs.length <= 64;
            final encoded = jsonEncode({
              'version': 2,
              'text': answer.text,
              'status': answerStatusName(answer.status),
              'evidence': answer.sources.map((e) => e.toJson()).toList(),
              'citationOrder': answer.citationOrder,
              'citationSpans': [
                for (final span in answer.citationSpans)
                  {
                    'start': span.start,
                    'end': span.end,
                    'numbers': span.numbers,
                  },
              ],
              if (inheritedRefs.isNotEmpty)
                'contextEvidence': [
                  for (final ref in inheritedRefs)
                    SourceRef(
                      sourceId: ref.sourceId,
                      revision: ref.revision,
                      historical: ref.historical,
                    ).toJson(),
                ],
              if (answer.notes.isNotEmpty)
                'noteEvidence': answer.notes.map((n) => n.toJson()).toList(),
              if (answer.personal.isNotEmpty)
                'personalEvidence': [
                  for (final item in answer.personal)
                    {
                      'entry': item.id,
                      'fingerprint': personalFingerprint(item),
                      'end_utf16': ?item.endUtf16,
                    },
                ],
              if (answer.web.isNotEmpty)
                'webEvidence': [for (final w in answer.web) w.toJson()],
              if ([...answer.limitations, ?_actionsNotDone(id, attemptId)]
                  case final limitations when limitations.isNotEmpty)
                'limitations': limitations,
              if (outcome.notesWritten.isNotEmpty)
                'noteLinks': [
                  for (final note in outcome.notesWritten)
                    encodeNoteLink((
                      meetingId: note.meetingId,
                      noteId: note.noteId,
                    )),
                ],
              'presentation': ?answer.presentation?.toJson(),
              'automaticContext': automaticContext,
              'provider': config.provider.name,
              'model': config.modelId,
              'modelCalls': outcome.modelCalls,
              'toolCalls': outcome.toolCalls,
              'encodingCalls': outcome.encodingCalls,
              'recoveredErrors': outcome.recoveredErrors,
              'sourceSequence': await memory.sequence,
            });
            // Under the archive write lock: the earlier answers this one builds
            // on must still be backed by their sources.
            await context.ensureReferencesEligible(isCancelled: isCancelled);
            return chat.completeText(
              _writer,
              id,
              _answerChunks(encoded),
              reportPayload: answer.reports.isEmpty
                  ? null
                  : jsonEncode(
                      answer.reports.map(StoredReport.encode).toList(),
                    ),
              isCancelled: isCancelled,
              basedOn: context,
              beforeCommit: () async {
                await beforeAnswerCommit?.call();
                checkLocalEvidence();
                for (final note in answer.notes) {
                  final current = notes.readNote((
                    meetingId: note.meetingId,
                    noteId: note.noteId,
                  ));
                  if (current?.revision != note.revision) {
                    throw const ChatContextException(
                      ContextFailure.staleEvidence,
                    );
                  }
                }
              },
            );
          },
          delivered: run.deliveredRevisions,
          expectedPolicy: run.policyVersion,
          allowRetentionTombstones: run.lateRetentionMeetings,
        );
        published = true;
        inFlight.runId = null;
      } else {
        await chat.finish(
          _writer,
          id,
          RunStatus.failed,
          reason: outcome.failure ?? 'execution_failed',
        );
        if (outcome.providerRefusalMessage case final message?
            when !fromOtherApp) {
          _providerRefusalMessages[id] = message;
        }
      }
    } catch (e) {
      // Never expose provider bodies, headers, credentials or raw exceptions.
      final cancelled = isCancelled();
      final failure =
          _askContextFailure(e) ?? (e is AgentFailure ? e.code : null);
      if (!cancelled && failure == null && !fromOtherApp) {
        error = 'The answer failed. Check provider settings, network and local disk. No automatic retry was made.';
      }
      if (!started && retryRunId == null) {
        try {
          await chat.cancel(_writer, id);
        } on ChatConflict {
          // No submission was committed.
        }
      }
      if (started && !published) {
        if (cancelled) {
          _cancelAnswer(inFlight);
          await inFlight.cancelWrite;
        }
        await chat.finish(
          _writer,
          id,
          cancelled ? RunStatus.cancelled : RunStatus.failed,
          reason: cancelled
              ? await _cancelReason(inFlight)
              : failure ?? 'host_execution_failed',
        );
      }
    } finally {
      try {
        compactionJournal?.close();
        journal?.close();
        await ai.shutdown();
        await inFlight.cancelWrite;
      } finally {
        inFlight
          ..cancelWrite = null
          ..runId = null
          ..usesMeeting = null
          ..allowLateRetentionCitation = null;
        if (fromOtherApp) {
          _otherAppAnswers.remove(inFlight);
        } else {
          _desktopAnswer = null;
          _cancellation = null;
        }
        try {
          if (!fromOtherApp) await refresh(notify: false);
        } finally {
          if (!fromOtherApp) {
            busy = false;
            _active = null;
          }
          inFlight.done.complete();
          if (_recordingTimelinePending || recordingTimelineError != null) {
            captureTimelineChanged();
          }
          _scheduleBackgroundSynthesis();
          embeddings.wake();
          if (!_closing) notifyListeners();
        }
        if (started && !_closing && !fromOtherApp) {
          await _exchangeCompleted(id, client);
        }
      }
    }
  }

  /// A note listing the agent actions of [runId] that were denied or failed
  /// during [attempt], the attempt whose answer is saved, for example
  /// "Not done: Post a Slack message to #general (denied)." Saved with the
  /// answer, so the answer never reads as if they happened after the
  /// session's action receipts are gone. An earlier attempt's denials are
  /// left out: a retry reuses the run ID, and its answer is the one saved.
  String? _actionsNotDone(String runId, String attempt) {
    final missed = [
      for (final entry in agentActions.forRun(runId, attempt: attempt))
        if (switch (entry.state) {
              AgentActionState.denied => 'denied',
              AgentActionState.failed => 'failed',
              _ => null,
            }
            case final outcome?)
          '${agentActionLabel(entry.action)} ($outcome)',
    ];
    return missed.isEmpty ? null : 'Not done: ${missed.join(', ')}.';
  }

  /// Hands a finished exchange to background personal memory learning.
  Future<void> _exchangeCompleted(String runId, http.Client? client) async {
    final sequence = turns
        .where((turn) => turn.runId == runId)
        .firstOrNull
        ?.submissionSequence;
    if (sequence == null) return;
    try {
      await personalMemoryLearner.exchangeCompleted(
        branch,
        sequence,
        runId: runId,
        client: client ?? defaultAskClient,
      );
    } on Object {
      // Learning is best effort and never fails the answer.
    }
  }

  PersonalMemoryLearner? _learner;

  /// Learns lasting facts about the user from chat in the background.
  PersonalMemoryLearner get personalMemoryLearner => _learner ??=
      PersonalMemoryLearner(
        personalMemory,
        directory,
        connection: () => providerForRole(ProviderRole.memory),
        consented: () => _personalMemoryEnabled,
        readTurns: _learnerTurns,
        runExists: (branchId, runId) async {
          try {
            return (await chat.run(runId)).branchId == branchId;
          } on ChatConflict {
            return false;
          }
        },
        chatIdle: () async {
          while (busy && !_closing) {
            final answer = _active;
            if (answer == null) break;
            await answer.future;
          }
        },
        newId: newId,
        beginUsage: usage.begin,
      )..addListener(() {
        if (!_closing) notifyListeners();
      });

  /// The turns background learning would read, for tests.
  @visibleForTesting
  Future<List<LearnerTurn>> learnerTurnsForTesting() =>
      _learnerTurns(branch, 0);

  /// Raw stored turns after [after], read from the chat journal rather than
  /// the compacted context, with whether each one is finished.
  Future<List<LearnerTurn>> _learnerTurns(String branchId, int after) async {
    final byRun =
        <
          String,
          ({int sequence, String user, StringBuffer reply, RunStatus status})
        >{};
    var cursor = after;
    while (true) {
      final page = await chat.replay(
        afterSequence: cursor,
        limit: 1000,
        branchId: branchId,
      );
      for (final event in page) {
        switch (event.data) {
          case UserSubmitted(:final submissionId)
              when submissionId.startsWith(otherAppSubmissionPrefix):
            // Another app's question is not the user's own words.
            break;
          case UserSubmitted(:final runId, :final text):
            byRun[runId] = (
              sequence: event.sequence,
              user: text,
              reply: StringBuffer(),
              status: RunStatus.queued,
            );
          case TextAppended(:final runId, :final text):
            byRun[runId]?.reply.write(text);
          case RunChanged(:final runId, :final status):
            final turn = byRun[runId];
            if (turn != null) {
              byRun[runId] = (
                sequence: turn.sequence,
                user: turn.user,
                reply: turn.reply,
                status: status,
              );
            }
          case TurnDeleted(:final runId):
            byRun.remove(runId);
          default:
            break;
        }
      }
      if (page.length < 1000) break;
      cursor = page.last.sequence;
    }
    final ordered = byRun.entries.toList()
      ..sort((a, b) => a.value.sequence.compareTo(b.value.sequence));
    final result = <LearnerTurn>[];
    for (final MapEntry(key: runId, value: turn) in ordered) {
      String? reply;
      try {
        final decoded = jsonDecode(turn.reply.toString());
        if (decoded case {'text': final String text}) reply = text;
      } on FormatException {
        reply = null;
      }
      result.add((
        runId: runId,
        sequence: turn.sequence,
        user: turn.user,
        assistant: reply,
        succeeded: turn.status == RunStatus.succeeded,
        terminal: turn.status.isTerminal,
      ));
    }
    return result;
  }

  bool get canStopAnswer => busy && _cancellation != null;

  /// Stops the desktop's current answer or summary. The chat says "Answer
  /// cancelled". Answers to other apps keep running.
  void cancel() => _cancelFor(null);

  /// Cancels the desktop's current work. [cause] is the saved reason, unless
  /// something already cancelled this answer: the first cause is kept.
  void _cancelFor(Future<String>? cause) {
    _cancellation?.cancel();
    if (_desktopAnswer case final answer?) _cancelAnswer(answer, cause);
  }

  /// Cancels [answer]. [cause] is the saved reason, unless something already
  /// cancelled it: the first cause is kept.
  void _cancelAnswer(_Answer answer, [Future<String>? cause]) {
    answer.cancelCause ??= cause ?? Future.value('cancelled');
    answer.cancellation.cancel();
    final id = answer.runId;
    if (id != null) agentActions.cancelRun(id);
    if (id != null && answer.cancelWrite == null) {
      // Record the request as soon as the store is writable. If publication
      // holds the transaction, its SQLite commit filter sees the token first.
      final write = answer.cancelWrite = chat.cancel(_writer, id);
      unawaited(write.catchError((Object _) {}));
    }
  }

  /// The saved reason for [answer]'s cancellation.
  static Future<String> _cancelReason(_Answer answer) async {
    final cause = answer.cancelCause;
    return cause == null ? 'cancelled' : await cause;
  }

  /// Why a manual deletion cancelled the answer: the chat says the meeting
  /// was deleted only if the answer relied on it.
  static Future<String> _deletionCause(
    Future<bool> Function(String)? usesMeeting,
    String meeting,
  ) async {
    try {
      return await usesMeeting?.call(meeting) == true
          ? 'evidence_withdrawn'
          : 'cancelled';
    } catch (_) {
      return 'cancelled';
    }
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closing = true;
    cancelChatGptSignIn();
    final step = WorkspaceResources.step;
    // Other apps stop reaching the workspace before anything else closes.
    await step('close: mcp server', mcpServer.close);
    integrations.dispose();
    webSearch.dispose();
    _stopBackgroundSynthesis();
    cancel();
    final otherApps = [..._otherAppAnswers];
    for (final answer in otherApps) {
      _cancelAnswer(answer);
    }
    agentActions.dispose();
    summaryTemplates.dispose();
    await step('close: note suggestions', () => _noteSuggestions?.close());
    await step('close: personal memory learner', () => _learner?.close());
    final saving = _sourceBatches == 0
        ? null
        : (_sourcesSaved = Completer<void>()).future;
    await step('close: active turn', () => _active?.future);
    await step(
      'close: other apps\' answers',
      () => Future.wait([for (final answer in otherApps) answer.done.future]),
    );
    await step('close: recording timeline', () async {
      await _recordingTimelineWrite;
      if (_notes != null &&
          (_recordingTimelinePending || recordingTimelineError != null)) {
        await _syncRecordingTimeline();
      }
    });
    await step('close: provider change', () => _profileChange?.future);
    await step('close: turn change', () => _turnChange?.future);
    await step('close: meeting deletion', () => _meetingDeletion?.future);
    await step('close: background drain', () => _backgroundDrain);
    await step('close: source batches', () => saving);
    _configuration = null;
    _connectionCredentials.clear();
    _resolvedRoutes.clear();
    // Every handle is released even when an earlier one fails to close, so
    // a reopen never meets a file this controller still holds. The workspace
    // lock goes last: once it is free, another open may start.
    Object? failure;
    StackTrace? failureStack;
    Future<void> release(String name, FutureOr<void> Function() close) async {
      try {
        await step('close: $name', close);
      } catch (error, stack) {
        failure ??= error;
        failureStack ??= stack;
      }
    }

    // Ends every MCP server process this workspace started.
    await release('mcp servers', mcp.close);
    await release('embeddings', embeddings.close);
    await release('usage ledger', usage.dispose);
    await release('notes', () => _notes?.close());
    await release('personal memory', personalMemory.close);
    await release('memory archive', () async {
      await memory.close();
      WorkspaceResources.closed(p.join(directory.path, 'memory.sqlite'));
    });
    await release('chat', () async {
      await chat.close();
      WorkspaceResources.closed(p.join(directory.path, 'chat.sqlite'));
    });
    await release('workspace lock', () async {
      try {
        await _lock.unlock();
      } finally {
        await _lock.close();
        WorkspaceResources.closed(p.join(directory.path, 'desktop.lock'));
      }
    });
    dispose();
    if (failure case final error?) {
      Error.throwWithStackTrace(error, failureStack!);
    }
  }
}

Meeting recordingMeeting(String id, DateTime startedAt) => Meeting(
  id: id,
  title: 'Recording • ${startedAt.toUtc().toIso8601String()}',
  startedAt: startedAt.toUtc(),
  timezone: 'UTC',
);

/// One answer in progress, from the desktop chat or another app, and what
/// stopping it or deleting a meeting needs to reach.
final class _Answer {
  final cancellation = CancellationController();
  final done = Completer<void>();
  String? runId;
  Future<bool> Function(String meetingId)? usesMeeting;
  void Function(String meetingId)? allowLateRetentionCitation;
  Future<void>? cancelWrite;

  /// Why it was cancelled. The first cause wins, so a deletion or retention
  /// expiry after Stop still reads "Answer cancelled".
  Future<String>? cancelCause;
}

/// Lets the assistant record corrections and notes on meetings.
final class _NotesWriter implements MeetingNotesWriter {
  _NotesWriter(
    this.notes,
    this.meetings,
    this.runId, {
    required this.visible,
    required this.withEvidence,
    this.onWritten,
  });

  /// Whether the assistant may see a meeting; a withdrawn one is unknown.
  final Future<bool> Function(String meetingId) visible;
  final Future<UserNote> Function(SourceRef? anchor, UserNote Function() write)
  withEvidence;
  final DesktopNotes notes;
  final List<Meeting> meetings;
  final String runId;
  final void Function(UserNote note)? onWritten;
  var _count = 0;

  UserNote _read(NoteLink link) {
    final note = notes.readNote(link)!;
    final written = UserNote(
      meetingId: note.meetingId,
      noteId: note.id,
      revision: note.revision,
      text: note.text,
      author: note.author,
      offsetMs: note.milliseconds,
    );
    onWritten?.call(written);
    return written;
  }

  Future<void> _requireMeeting(String id) async {
    if (!meetings.any((m) => m.id == id) || !await visible(id)) {
      throw FormatException('No meeting $id. Use an id from the meeting list.');
    }
  }

  @override
  Future<UserNote> add({
    required String meetingId,
    required String text,
    SourceAnchor? anchor,
  }) async {
    await _requireMeeting(meetingId);
    final passage = anchor == null
        ? null
        : SourceRef(
            sourceId: anchor.sourceId,
            revision: anchor.revision,
            startUtf16: anchor.start,
            endUtf16: anchor.end,
          );
    try {
      return await withEvidence(
        passage,
        () => _read(
          notes.applyCorrection(
            runId: '$runId#${_count++}',
            meetingId: meetingId,
            text: text,
            passage: passage,
          ),
        ),
      );
    } on StateError catch (e) {
      throw FormatException(e.message);
    } on ArgumentError catch (e) {
      throw FormatException('${e.message}');
    }
  }

  @override
  Future<UserNote> revise({
    required String meetingId,
    required String noteId,
    required String expectedRevision,
    required String text,
  }) async {
    await _requireMeeting(meetingId);
    final current = notes.readNote((meetingId: meetingId, noteId: noteId));
    return withEvidence(current?.citation, () {
      final current = notes.readNote((meetingId: meetingId, noteId: noteId));
      if (current == null ||
          (current.author != 'user' &&
              !current.userWritten &&
              current.correctionRunId == null)) {
        throw FormatException('No user note $noteId on meeting $meetingId.');
      }
      if (current.revision != expectedRevision) {
        throw const FormatException(
          'The note changed since you read it. Read it again before revising.',
        );
      }
      try {
        return _read(
          notes.applyCorrection(
            runId: '$runId#${_count++}',
            meetingId: meetingId,
            text: text,
            noteId: noteId,
          ),
        );
      } on StateError catch (e) {
        throw FormatException(e.message);
      } on ArgumentError catch (e) {
        throw FormatException('${e.message}');
      }
    });
  }
}

/// `capture-<digits>-<lowercase hex>`.
bool _isCaptureId(String id) {
  if (!id.startsWith('capture-')) return false;
  final parts = id.substring(8).split('-');
  bool all(String s, bool Function(int) ok) =>
      s.isNotEmpty && s.codeUnits.every(ok);
  return parts.length == 2 &&
      all(parts[0], (c) => c >= 0x30 && c <= 0x39) &&
      all(
        parts[1],
        (c) => (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66),
      );
}
