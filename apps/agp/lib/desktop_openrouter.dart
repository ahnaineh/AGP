import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp_agent/agp_agent.dart';
import 'package:http/http.dart' as http;

import 'desktop_provider_profiles.dart';
import 'desktop_speech_provider.dart';
import 'desktop_transcription_vocabulary.dart';

typedef OpenRouterKeyLimit = ({double? limit, double? remaining});

typedef RouterModel = ({String id, String name});
typedef RouterUpstream = ({String slug, String name});

/// Catalog requests carry account credentials and model identifiers only.
class OpenRouterCatalog {
  const OpenRouterCatalog(this.credential, {this.client});

  final ProviderCredential credential;
  final http.Client? client;

  Future<OpenRouterKeyLimit> keyLimit() async {
    final response = await _get('/api/v1/key');
    final data = response['data'];
    if (data is! Map) throw const FormatException('Missing key data');
    double? amount(Object? value) =>
        value is num && value.isFinite ? value.toDouble() : null;
    return (
      limit: amount(data['limit']),
      remaining: amount(data['limit_remaining']),
    );
  }

  Future<List<RouterModel>> models(ProviderRole role) async {
    final speech = role == ProviderRole.transcription;
    final data = await _get(
      '/api/v1/models',
      query: {'output_modalities': speech ? 'transcription' : 'text'},
    );
    final choices = <String, RouterModel>{};
    for (final row in data['data'] as List) {
      if (row case {'id': String id, 'name': String name}
          when validProviderModel(LiveProvider.openrouter, id) &&
              !id.startsWith('openrouter/')) {
        final parameters = row['supported_parameters'] as List? ?? const [];
        if (!_requiresTools(role) ||
            parameters.contains('tools') ||
            parameters.isEmpty) {
          choices[id] = (id: id, name: name);
        }
      }
    }
    return choices.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<List<RouterUpstream>> upstreams(
    ProviderRole role,
    String model,
  ) async {
    if (!validProviderModel(LiveProvider.openrouter, model)) {
      throw const ProviderProfileException('Choose a valid OpenRouter model.');
    }
    // Rate variants use the base model's endpoint metadata.
    final data = await _get(
      '/api/v1/models/${model.split(':').first}/endpoints',
    );
    final choices = <String, RouterUpstream>{};
    for (final row in data['data']['endpoints'] as List) {
      if (row case {'tag': String slug, 'name': String name}
          when validOpenRouterPin(slug)) {
        final parameters = row['supported_parameters'] as List? ?? const [];
        if (_requiresTools(role) && !parameters.contains('tools')) continue;
        if (role == ProviderRole.transcription &&
            row['supports_diarization'] != true) {
          continue;
        }
        choices[slug] = (slug: slug, name: name);
      }
    }
    return choices.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  bool _requiresTools(ProviderRole role) => role == ProviderRole.chat;

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, String>? query,
  }) async {
    try {
      return await _routerJson(
        http.Request('GET', Uri.https('openrouter.ai', path, query)),
        credential,
        client: client,
      );
    } on SpeechFailure catch (error) {
      throw ProviderProfileException(error.message);
    }
  }
}

/// Manual batch entry used by saved-recording transcription after confirmation.
Future<List<SpeechWord>> transcribeOpenRouter(
  SessionProvider route,
  File wav, {
  http.Client? client,
  void Function()? beforeDispatch,
  BeginProviderUsage? beginUsage,
  double? audioSeconds,
  List<VocabularyTerm> vocabulary = const [],
}) async {
  if (route.provider != LiveProvider.openrouter || route.upstream == null) {
    throw const SpeechFailure('Choose an OpenRouter transcription route.');
  }
  final size = await wav.length();
  if (size < 44 || size > 24 * 1024 * 1024) {
    throw const SpeechFailure(
      'OpenRouter batch requires a WAV of up to 24 MiB per recording track.',
    );
  }
  // `prompt` biases OpenAI-style models and is ignored by the rest.
  // `keyterms` is not sent: models that cannot use it reject the request.
  final prompt = vocabularyPrompt(vocabulary);
  final request =
      http.Request(
          'POST',
          Uri.https('openrouter.ai', '/api/v1/audio/transcriptions'),
        )
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode({
          'model': route.modelId,
          'provider': openRouterRouting(route.upstream!),
          'response_format': 'verbose_json',
          'diarize': true,
          'timestamp_granularities': ['word'],
          'prompt': ?prompt,
          'input_audio': {
            'format': 'wav',
            'data': base64Encode(await wav.readAsBytes()),
          },
        });
  beforeDispatch?.call();
  final complete = beginUsage?.call(
    LiveProvider.openrouter,
    route.credential.containsOpenRouterCredential(route.modelId)
        ? 'Unavailable'
        : route.modelId,
    UsageFeature.transcription,
  );
  var usage = const ProviderUsage();
  var succeeded = false;
  String? generationId;
  var unconfirmed = false;
  var successfulBody = false;
  Future<ProviderUsage?> Function()? lateReceipt;
  ProviderUsage recordedUsage({Future<ProviderUsage?> Function()? grace}) =>
      generationId != null
      ? usage.withOpenRouterReceipt(
          route.credential,
          generationId,
          lookup: !succeeded || !successfulBody || usage.cost == null,
          successfulBody: successfulBody,
          transport: client,
          lateReceipt: grace,
        )
      : unconfirmed || grace != null || (usage.cost != null && !successfulBody)
      ? usage.withUnconfirmedCharge(grace, route.credential.usageScope)
      : usage;
  try {
    final data = await _routerJson(
      request,
      route.credential,
      client: client,
      timeout: const Duration(minutes: 5),
      observeUsage: (data, id, status) {
        successfulBody = status == 200 && data['error'] == null;
        generationId = ProviderUsage.openRouterGenerationId(data) ?? id;
        usage = ProviderUsage.fromResponse(LiveProvider.openrouter, data);
      },
      onLateReceipt: complete == null
          ? null
          : (receipt) {
              lateReceipt = () async {
                await receipt;
                return recordedUsage();
              };
            },
      onUnconfirmedUsage: (id) {
        unconfirmed = true;
        generationId ??= id;
      },
    );
    try {
      final rows = data['words'] as List? ?? const [];
      if (data['text'] is! String ||
          (rows.isEmpty && (data['text'] as String).trim().isNotEmpty)) {
        throw const FormatException();
      }
      final words = [
        for (final row in rows)
          speechWord(row['start'], row['end'], row['word'], _speaker(row)),
      ];
      succeeded = true;
      return applyVocabulary(words, vocabulary);
    } catch (_) {
      unconfirmed = true;
      throw const SpeechFailure(
        'OpenRouter returned invalid or missing timed speaker labels.',
      );
    }
  } finally {
    complete?.call(
      succeeded,
      recordedUsage(grace: lateReceipt),
      audioSeconds: audioSeconds,
    );
  }
}

String _speaker(dynamic row) {
  if (row['speaker_label'] case final String label
      when label.trim().isNotEmpty) {
    return label;
  }
  if (row['speaker'] case final int index when index >= 0) return '$index';
  throw const FormatException();
}

Future<Map<String, dynamic>> _routerJson(
  http.Request request,
  ProviderCredential credential, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 20),
  void Function(Map<String, dynamic>, String?, int)? observeUsage,
  void Function(String?)? onUnconfirmedUsage,
  void Function(Future<void>)? onLateReceipt,
}) async {
  credential.authorizeOpenRouter(request);
  final transport = client ?? http.Client();
  int? status;
  String? generationId;
  Future<Map<String, dynamic>> receive() async {
    final response = await transport.send(request);
    status = response.statusCode;
    generationId = ProviderUsage.openRouterGenerationHeader(
      response.headers['x-generation-id'],
    );
    if (observeUsage != null && response.statusCode != 200) {
      try {
        observeUsage(
          await _readRouterBody(response),
          generationId,
          response.statusCode,
        );
      } catch (_) {
        // Some provider errors don't contain a JSON body.
      }
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const SpeechFailure(
        'OpenRouter rejected access. Check the connection key and permissions.',
      );
    }
    if (response.statusCode != 200) {
      throw SpeechFailure(
        'OpenRouter returned HTTP ${response.statusCode}. Check the model, upstream and account.',
      );
    }
    final data = await _readRouterBody(response);
    observeUsage?.call(data, generationId, response.statusCode);
    return data;
  }

  final receipt = receive();
  var pollingForReceipt = false;
  try {
    return await receipt.timeout(timeout);
  } on TimeoutException {
    if (onLateReceipt != null) {
      pollingForReceipt = true;
      onLateReceipt(() async {
        try {
          await receipt.timeout(const Duration(seconds: 30));
        } catch (_) {
          // An error body may still have supplied useful accounting metadata.
          onUnconfirmedUsage?.call(generationId);
        } finally {
          if (client == null) transport.close();
        }
      }());
    }
    onUnconfirmedUsage?.call(generationId);
    throw const SpeechFailure('Could not read the OpenRouter response.');
  } on SpeechFailure {
    if (generationId != null ||
        status == 408 ||
        status == 499 ||
        (status ?? 0) >= 500) {
      onUnconfirmedUsage?.call(generationId);
    }
    rethrow;
  } catch (_) {
    onUnconfirmedUsage?.call(generationId);
    throw const SpeechFailure('Could not read the OpenRouter response.');
  } finally {
    if (client == null && !pollingForReceipt) transport.close();
  }
}

Future<Map<String, dynamic>> _readRouterBody(
  http.StreamedResponse response,
) async {
  final body = BytesBuilder();
  await for (final bytes in response.stream) {
    if (body.length + bytes.length > 16 * 1024 * 1024) {
      throw const SpeechFailure('OpenRouter returned more than 16 MiB.');
    }
    body.add(bytes);
  }
  return jsonDecode(utf8.decode(body.takeBytes())) as Map<String, dynamic>;
}
