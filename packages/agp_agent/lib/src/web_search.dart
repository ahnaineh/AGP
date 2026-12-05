import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// One page a web search returned. Its text is untrusted: it comes from the
/// public internet and may try to give the assistant instructions.
class WebSearchHit {
  const WebSearchHit({
    required this.url,
    required this.title,
    required this.snippet,
  });

  /// Always an `https` link with a host.
  final Uri url;
  final String title, snippet;
}

/// What a search returned, and what it cost.
class WebSearchResponse {
  const WebSearchResponse(this.hits, {this.credits});
  final List<WebSearchHit> hits;

  /// Provider credits the search used, when the provider reports them.
  final double? credits;
}

/// A search the provider refused or that failed. [message] is safe to show
/// the user and the model: it never holds the key or the response body.
class WebSearchException implements Exception {
  const WebSearchException(this.message, {this.charged = false});
  final String message;

  /// Whether the provider may still have charged for the request.
  final bool charged;

  @override
  String toString() => message;
}

/// A web search service. Tavily is the first; others implement the same
/// interface and plug into the same setting, ledger and citations.
abstract interface class WebSearchProvider {
  /// Stable id, also the usage-ledger model name, for example `tavily`.
  String get id;

  /// Shown to the user: "Tavily".
  String get name;

  Future<WebSearchResponse> search(String query, {int maxResults = 5});
}

/// A web page the answer cites. Not meeting evidence: the app shows it as a
/// link with its domain, apart from meeting citations.
class WebSource {
  const WebSource({required this.url, required this.title});

  factory WebSource.fromJson(Map<String, Object?> json) => WebSource(
    url: Uri.parse(json['url'] as String),
    title: (json['title'] as String?) ?? '',
  );

  final Uri url;
  final String title;

  /// The host without a leading `www.`, as shown on the citation.
  String get domain =>
      url.host.startsWith('www.') ? url.host.substring(4) : url.host;

  Map<String, Object?> toJson() => {'url': url.toString(), 'title': title};

  @override
  bool operator ==(Object other) => other is WebSource && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// Accepts only `https` links with a host and no user info, the links the
/// desktop can open in a browser.
Uri? webSearchLink(Object? value) {
  if (value is! String || value.length > 2048) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

/// Tavily (https://tavily.com) basic search: 1 credit per search.
class TavilySearch implements WebSearchProvider {
  TavilySearch(
    this._key, {
    this.client,
    this.timeout = const Duration(seconds: 20),
  });

  final String _key;

  /// Reused and left open when given; otherwise one per search.
  final http.Client? client;
  final Duration timeout;

  static final endpoint = Uri.parse('https://api.tavily.com/search');

  /// Credits for one basic search, used when the response has no usage.
  static const basicSearchCredits = 1.0;

  @override
  String get id => 'tavily';

  @override
  String get name => 'Tavily';

  @override
  Future<WebSearchResponse> search(String query, {int maxResults = 5}) async {
    final client = this.client ?? http.Client();
    try {
      final http.Response response;
      try {
        response = await client
            .post(
              endpoint,
              headers: {
                'Authorization': 'Bearer $_key',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'query': query,
                // Pinned: advanced search costs 2 credits.
                'search_depth': 'basic',
                'max_results': maxResults,
                'include_answer': false,
                'include_raw_content': false,
                'include_images': false,
                'include_usage': true,
              }),
            )
            .timeout(timeout);
      } on TimeoutException {
        throw const WebSearchException(
          'The web search timed out.',
          charged: true,
        );
      } on Object {
        throw const WebSearchException('The web search could not connect.');
      }
      switch (response.statusCode) {
        case 200:
          break;
        case 401 || 403:
          throw const WebSearchException(
            'Tavily rejected the API key. Check it in Settings → AI models.',
          );
        case 429:
          throw const WebSearchException(
            'Tavily is rate limiting searches. Try again shortly.',
          );
        case 432 || 433:
          throw const WebSearchException(
            'Your Tavily plan has no credits left.',
          );
        default:
          throw WebSearchException(
            'Tavily could not search (HTTP ${response.statusCode}).',
          );
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(response.bodyBytes));
      } on FormatException {
        throw const WebSearchException(
          'Tavily sent a reply Duo could not read.',
          charged: true,
        );
      }
      if (decoded is! Map) {
        throw const WebSearchException(
          'Tavily sent a reply Duo could not read.',
          charged: true,
        );
      }
      final hits = <WebSearchHit>[];
      for (final row in decoded['results'] as List? ?? const []) {
        if (row is! Map) continue;
        final url = webSearchLink(row['url']);
        if (url == null) continue;
        hits.add(
          WebSearchHit(
            url: url,
            title: row['title'] is String ? row['title'] as String : '',
            snippet: row['content'] is String ? row['content'] as String : '',
          ),
        );
        if (hits.length >= maxResults) break;
      }
      final credits = switch (decoded['usage']) {
        {'credits': final num credits} when credits.isFinite && credits >= 0 =>
          credits.toDouble(),
        _ => basicSearchCredits,
      };
      return WebSearchResponse(hits, credits: credits);
    } finally {
      if (this.client == null) client.close();
    }
  }
}
