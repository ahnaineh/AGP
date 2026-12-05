import 'package:agp_agent/agp_agent.dart';

class EvalCredentials {
  ProviderCredential? openRouter;
  final _chatGptTokens = <String>{};

  void rememberChatGptTokens(String access, String refresh) {
    _chatGptTokens.addAll([access, refresh]);
  }

  static final _jsonEscape = RegExp(r'\\u([0-9a-fA-F]{4})');

  bool contains(Object? value) {
    if (openRouter?.containsOpenRouterCredential(value) == true) return true;
    return _chatGptTokens.isNotEmpty && _containsChatGptToken(value);
  }

  bool _containsChatGptToken(Object? value) => switch (value) {
    String text =>
      _chatGptTokens.any(text.contains) ||
          (_jsonEscape.hasMatch(text) &&
              _chatGptTokens.any(
                text.replaceAllMapped(_jsonEscape, (match) {
                  return String.fromCharCode(int.parse(match[1]!, radix: 16));
                }).contains,
              )),
    Map<Object?, Object?> map =>
      map.keys.any(_containsChatGptToken) ||
          map.values.any(_containsChatGptToken),
    Iterable<Object?> items => items.any(_containsChatGptToken),
    _ => false,
  };
}
