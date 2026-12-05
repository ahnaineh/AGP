import 'package:flutter/material.dart';

import '../../desktop_screen_privacy.dart';
import '../preferences/ui_preferences_store.dart';
import '../theme/agp_theme_tokens.dart';
import 'settings_kit.dart';

/// Settings → Privacy & data → Screen sharing: the "Hide Duo when sharing
/// your screen" switch and a one-line status from the runner.
class ScreenShareSettings extends StatelessWidget {
  const ScreenShareSettings({
    super.key,
    required this.privacy,
    required this.store,
  });

  final ScreenSharePrivacy privacy;
  final UiPreferencesStore store;

  static const switchKey = ValueKey<String>('settings-hide-from-screen-share');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([privacy, store]),
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final status = privacy.status;
      final hide = store.value.hideFromScreenShare;
      final onChanged = privacy.supported ? store.setHideFromScreenShare : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsGroupTitle('Screen sharing'),
          SettingsGroup(
            children: [
              MergeSemantics(
                child: SettingsRow(
                  label: 'Hide Duo when sharing your screen',
                  helper: status.label,
                  helperColor: switch (status) {
                    ScreenShareProtection.hidden => tokens.success,
                    ScreenShareProtection.blackBox => tokens.warning,
                    ScreenShareProtection.failed => tokens.danger,
                    _ => tokens.textSecondary,
                  },
                  info:
                      'Zoom, Teams, Meet and screen recorders capture your '
                      'screen without Duo, so notes, Heads Up and answers '
                      'stay private. You still see Duo. Windows only.',
                  stackBelow: 0,
                  onTap: onChanged == null ? null : () => onChanged(!hide),
                  control: Switch(
                    key: switchKey,
                    value: hide,
                    onChanged: onChanged,
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}
