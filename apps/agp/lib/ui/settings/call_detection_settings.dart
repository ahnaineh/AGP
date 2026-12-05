import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../desktop_call_detection.dart';
import '../theme/agp_theme_tokens.dart';
import 'settings_kit.dart';

/// Settings → Recording → Call detection.
class CallDetectionSettingsSection extends StatelessWidget {
  const CallDetectionSettingsSection({
    super.key,
    required this.detection,
    this.platformNote,
  });

  final CallDetection detection;

  /// Overrides the platform line (tests).
  final String? platformNote;

  static String defaultPlatformNote() => Platform.isWindows
      ? 'Duo checks which apps use your mic. Nothing leaves this PC.'
      : Platform.isLinux
      ? 'Best effort on Linux: needs pactl (PulseAudio or PipeWire).'
      : 'Not available on this system yet.';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([detection, detection.settings]),
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      final settings = detection.settings;
      final supported = detection.supported;
      final on = supported && settings.detect;
      final ignored = settings.ignored;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsGroupTitle('Call detection'),
          SettingsGroup(
            children: [
              SettingsSwitchRow(
                label: 'Detect calls',
                helper: supported
                    ? 'Ask to record when Zoom, Teams or a browser call starts.'
                    : platformNote ?? defaultPlatformNote(),
                info: supported ? platformNote ?? defaultPlatformNote() : null,
                value: on,
                onChanged: supported
                    ? (value) => unawaited(settings.setDetect(value))
                    : null,
              ),
              SettingsSwitchRow(
                label: 'Start recording automatically',
                helper: 'Uses the audio you picked in the Record menu.',
                value: detection.autoStart,
                onChanged: on && !detection.capture.savingPreference
                    ? (value) => unawaited(detection.setAutoStart(value))
                    : null,
              ),
              SettingsSwitchRow(
                label: 'Stop when the call ends',
                helper: 'Stops one minute after the call ends.',
                value: detection.stopWhenEnded,
                onChanged: on
                    ? (value) => unawaited(settings.setStopWhenEnded(value))
                    : null,
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingsRow(
                    label: 'Ignored apps',
                    helper: ignored.isEmpty
                        ? 'None. Choose “Never for …” on a call prompt.'
                        : null,
                  ),
                  if (ignored.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final app in ignored)
                            InputChip(
                              key: ValueKey('ignored-call-app-${app.id}'),
                              visualDensity: VisualDensity.compact,
                              avatar: Icon(
                                app.browser
                                    ? Icons.public
                                    : Icons.videocam_outlined,
                                size: 16,
                                color: tokens.textSecondary,
                              ),
                              label: Text(
                                app.name,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.textPrimary,
                                ),
                              ),
                              deleteButtonTooltipMessage: 'Stop ignoring',
                              onDeleted: () =>
                                  unawaited(settings.unignore(app.id)),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (settings.error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                error,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.danger,
                ),
              ),
            ),
        ],
      );
    },
  );
}
