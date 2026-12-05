import 'dart:async';

import 'package:flutter/material.dart';

import '../ui/duo/duo_loader.dart';
import '../ui/duo/duo_mark.dart';
import '../ui/settings/settings_kit.dart';
import '../ui/theme/agp_theme_tokens.dart';
import 'desktop_updater.dart';

/// The "Updates" group in Settings → Advanced.
class UpdateSettingsGroup extends StatelessWidget {
  const UpdateSettingsGroup(this.updater, {super.key});

  final DesktopUpdater updater;

  static const Key checkButtonKey = ValueKey('update-check-button');

  /// The inline offer: notes, progress, errors and install choices.
  static const Key offerKey = ValueKey('update-settings-offer');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final u = updater;
      final (String? status, Color? statusColor) = switch (u.status) {
        _ when !u.supported => (
          'Updates are published for Windows and Linux x64 only.',
          null,
        ),
        UpdateStatus.checking => ('Checking GitHub…', null),
        UpdateStatus.upToDate => ("You're up to date.", tokens.success),
        UpdateStatus.failed => (u.error, tokens.warning),
        UpdateStatus.available ||
        UpdateStatus.downloading ||
        UpdateStatus.verifying ||
        UpdateStatus.installing ||
        UpdateStatus.manualInstall => (
          'Duo ${u.release?.version} is available.',
          tokens.accent,
        ),
        UpdateStatus.idle => (u.lastUpdateNote, null),
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsGroupTitle('Updates'),
          SettingsGroup(
            children: [
              SettingsRow(
                label: 'Duo ${u.current}',
                helper: status ?? (u.installable ? null : 'Development build'),
                helperColor: statusColor,
                info:
                    'Releases come from github.com/$updateRepository. Each '
                    'download is checked against its SHA-256 before install. '
                    'Your workspace and settings live outside the app '
                    'folder, so updates never touch them.',
                control: u.status == UpdateStatus.checking
                    ? const DuoLoader(size: 22, semanticLabel: 'Checking')
                    : TextButton(
                        key: checkButtonKey,
                        onPressed: !u.supported || u.busy
                            ? null
                            : () => unawaited(u.check()),
                        child: const Text('Check for updates'),
                      ),
              ),
              // Download progress, errors and the install choices also show
              // here, because the Settings overlay covers the main window's
              // banner.
              if (u.release != null && u.hasOffer)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: _UpdateCard(u, inline: true),
                ),
              SettingsSwitchRow(
                label: 'Automatically check for updates',
                helper: 'At most once a day, when Duo starts.',
                value: u.autoCheck,
                onChanged: u.supported
                    ? (value) => unawaited(u.setAutoCheck(value))
                    : null,
              ),
            ],
          ),
        ],
      );
    },
  );
}

/// A small card that offers a newer Duo. It never blocks the window.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner(this.updater, {super.key});

  final DesktopUpdater updater;

  static const Key cardKey = ValueKey('update-banner');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      if (!updater.bannerVisible) return const SizedBox.shrink();
      return _UpdateCard(updater, inline: false);
    },
  );
}

class _UpdateCard extends StatelessWidget {
  const _UpdateCard(this.u, {required this.inline});

  final DesktopUpdater u;

  /// Inside Settings: no shadow or border of its own, and no "Later",
  /// which only hides the floating card.
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final release = u.release!;
    final notes = release.notes.isEmpty
        ? 'No release notes.'
        : plainReleaseNotes(release.notes);
    final Widget footer = switch (u.status) {
      UpdateStatus.downloading => DuoProgressBar(
        value: u.progress,
        semanticsLabel: 'Downloading Duo ${release.version}',
        semanticsValue: u.progress == null
            ? null
            : '${(u.progress! * 100).round()}%',
      ),
      UpdateStatus.verifying => const _Working('Checking the download…'),
      UpdateStatus.installing => const _Working('Restarting into the update…'),
      UpdateStatus.manualInstall => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            u.installable
                ? "Duo can't replace its own folder, so the verified update "
                      'is in the folder that just opened. Close Duo and '
                      'unpack it over your install.'
                : 'This is a development build, so Duo won\'t replace '
                      'itself. The verified update is in the folder that '
                      'just opened.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
          if (u.downloadFolder case final folder?) ...[
            const SizedBox(height: 4),
            SelectableText(
              folder.path,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              if (!inline)
                TextButton(onPressed: u.later, child: const Text('Close')),
              FilledButton.tonal(
                onPressed: () => unawaited(u.openDownloadFolder()),
                child: const Text('Open folder'),
              ),
            ],
          ),
        ],
      ),
      _ => Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 4,
        children: [
          TextButton(
            onPressed: () => unawaited(u.skip()),
            child: const Text('Skip this version'),
          ),
          if (!inline)
            TextButton(onPressed: u.later, child: const Text('Later')),
          FilledButton(
            onPressed: release.asset == null
                ? null
                : () => unawaited(u.downloadAndRestart()),
            child: const Text('Download & restart'),
          ),
        ],
      ),
    };
    return Semantics(
      container: true,
      liveRegion: !inline,
      label: 'Duo ${release.version} is available',
      child: ConstrainedBox(
        key: inline ? UpdateSettingsGroup.offerKey : UpdateBanner.cardKey,
        constraints: BoxConstraints(maxWidth: inline ? double.infinity : 400),
        child: Material(
          color: inline ? Colors.transparent : tokens.surfaceElevated,
          elevation: inline ? 0 : 6,
          shadowColor: Colors.black26,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusLg),
            side: inline
                ? BorderSide.none
                : BorderSide(color: tokens.borderSubtle),
          ),
          child: Padding(
            padding: inline
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const DuoMark(size: 36, pose: DuoPose.found),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Duo ${release.version} is ready',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            "You have ${u.current}. Your workspace stays as "
                            'it is.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 140),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Text(
                        notes,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
                if (u.error case final error?) ...[
                  const SizedBox(height: 8),
                  Text(
                    error,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.danger,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                footer,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Working extends StatelessWidget {
  const _Working(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Row(
      children: [
        DuoLoader(size: 20, semanticLabel: label),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: tokens.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// GitHub's generated notes are Markdown. Shows headings as plain lines and
/// list items as bullets, without a Markdown renderer.
String plainReleaseNotes(String markdown) => markdown
    .split('\n')
    .map((raw) {
      final line = raw.replaceAll('**', '');
      final heading = RegExp(r'^\s{0,3}#{1,6}\s+').firstMatch(line);
      if (heading != null) return line.substring(heading.end);
      final bullet = RegExp(r'^(\s*)[-*+]\s+').firstMatch(line);
      if (bullet != null) {
        return '${bullet[1]}• ${line.substring(bullet.end)}';
      }
      return line;
    })
    .join('\n')
    .trim();
