import 'package:flutter/material.dart';

import '../../desktop_web_search.dart';
import '../theme/agp_theme_tokens.dart';
import 'settings_kit.dart';

/// Settings → AI models → Web search: the mode (Disabled, Ask first,
/// Allowed) and the search service key, as dense rows.
class WebSearchSettings extends StatefulWidget {
  const WebSearchSettings({super.key, required this.search});
  final DesktopWebSearch search;

  static const modeKey = ValueKey<String>('web-search-mode');
  static const keyFieldKey = ValueKey<String>('web-search-key');
  static const saveKeyButton = ValueKey<String>('web-search-key-save');
  static const removeKeyButton = ValueKey<String>('web-search-key-remove');

  @override
  State<WebSearchSettings> createState() => _WebSearchSettingsState();
}

class _WebSearchSettingsState extends State<WebSearchSettings> {
  /// Below this row width the control moves under the label.
  static const _stackBelow = 600.0;

  final _key = TextEditingController();
  bool _editing = false, _saving = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.search.saveKey(_key.text);
      _key.clear();
      if (mounted) setState(() => _editing = false);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.search,
    builder: (context, _) {
      final search = widget.search;
      final tokens = AgpThemeTokens.of(context);
      final service = search.service;
      final off = search.mode == WebSearchMode.disabled;
      return SettingsGroup(
        children: [
          SettingsRow(
            label: 'Web search',
            helper: switch (search.mode) {
              WebSearchMode.disabled => 'Chat answers from your records only.',
              WebSearchMode.ask =>
                'Duo shows the exact query and waits for you.',
              WebSearchMode.allowed =>
                'Duo searches when needed and shows the query.',
            },
            info:
                'Lets Chat look up public information. Web pages are shown '
                'as web sources, never as meeting evidence. Each search uses '
                'your ${service.label} credits and appears in Usage.',
            // Three segments and a key field need room: stack early so the
            // label keeps its width, and scale the segments down when even
            // the stacked row is narrower than they are.
            stackBelow: _stackBelow,
            control: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: SettingsSegments<WebSearchMode>(
                key: WebSearchSettings.modeKey,
                value: search.mode,
                options: {for (final m in WebSearchMode.values) m: m.label},
                onChanged: search.setMode,
              ),
            ),
          ),
          SettingsRow(
            label: '${service.label} API key',
            helper:
                _error ??
                search.notice ??
                (search.hasKey
                    ? search.keyForSessionOnly
                          ? 'Saved until Duo closes.'
                          : 'Saved in the system keyring.'
                    : off
                    ? 'Not needed while web search is off.'
                    : 'Add a key from ${Uri.parse(service.signUp).host} to search.'),
            helperColor: _error != null || search.notice != null
                ? tokens.danger
                : !search.hasKey && !off
                ? tokens.warning
                : null,
            info:
                'Kept in the system keyring like model provider keys. Only '
                'the search query is sent to ${service.label}.',
            stackBelow: _stackBelow,
            control: _editing || !search.hasKey
                ? Wrap(
                    spacing: tokens.spaceSm,
                    runSpacing: tokens.spaceXs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 200,
                        child: TextField(
                          key: WebSearchSettings.keyFieldKey,
                          controller: _key,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          enabled: !_saving,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: service.keyHint,
                          ),
                          onSubmitted: (_) => _save(),
                        ),
                      ),
                      FilledButton(
                        key: WebSearchSettings.saveKeyButton,
                        onPressed: _saving ? null : _save,
                        child: const Text('Save'),
                      ),
                      if (search.hasKey)
                        TextButton(
                          onPressed: () => setState(() {
                            _editing = false;
                            _error = null;
                            _key.clear();
                          }),
                          child: const Text('Cancel'),
                        ),
                    ],
                  )
                : Wrap(
                    children: [
                      TextButton(
                        onPressed: () => setState(() => _editing = true),
                        child: const Text('Replace'),
                      ),
                      TextButton(
                        key: WebSearchSettings.removeKeyButton,
                        onPressed: search.removeKey,
                        child: const Text('Remove'),
                      ),
                    ],
                  ),
          ),
        ],
      );
    },
  );
}
