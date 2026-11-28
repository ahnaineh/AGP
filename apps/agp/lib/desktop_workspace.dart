import 'package:flutter/material.dart';

import 'yari_icons.dart';

ThemeData workspaceTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xffA46AE0),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xffD9B8FF) : const Color(0xff8450BD),
        onPrimary: dark ? const Color(0xff29143F) : Colors.white,
        surface: dark ? const Color(0xff1C1625) : const Color(0xffFCFAFF),
        surfaceContainerLowest: dark ? const Color(0xff16101E) : Colors.white,
        surfaceContainerLow: dark
            ? const Color(0xff241C30)
            : const Color(0xffF6F0FC),
        surfaceContainer: dark
            ? const Color(0xff2B2138)
            : const Color(0xffF0E7F8),
        surfaceContainerHigh: dark
            ? const Color(0xff342744)
            : const Color(0xffE9DEF4),
        surfaceContainerHighest: dark
            ? const Color(0xff403151)
            : const Color(0xffE1D2F0),
        onSurface: dark ? const Color(0xffF4ECFC) : const Color(0xff352443),
        onSurfaceVariant: dark
            ? const Color(0xffCCBBD8)
            : const Color(0xff786386),
        secondaryContainer: dark
            ? const Color(0xff432A5D)
            : const Color(0xffEDE0FB),
        onSecondaryContainer: dark
            ? const Color(0xffE3C7FF)
            : const Color(0xff65408B),
        outlineVariant: dark
            ? const Color(0xff503D61)
            : const Color(0xffE6DBEE),
        error: dark ? const Color(0xffffb2aa) : const Color(0xffa63835),
        errorContainer: dark
            ? const Color(0xff522d2c)
            : const Color(0xffffe7e4),
        onErrorContainer: dark
            ? const Color(0xffffc6bf)
            : const Color(0xff842522),
      );
  final radius = BorderRadius.circular(14);
  final buttonShape = RoundedRectangleBorder(borderRadius: radius);
  final keyboard = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.focused)) {
      return scheme.primary.withValues(alpha: .22);
    }
    if (states.contains(WidgetState.hovered)) {
      return scheme.primary.withValues(alpha: .09);
    }
    return null;
  });
  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: color, width: width),
      );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Manrope',
    scaffoldBackgroundColor: scheme.surface,
    focusColor: scheme.primary.withValues(alpha: .21),
    hoverColor: scheme.primary.withValues(alpha: .07),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -.9,
      ),
      headlineSmall: TextStyle(
        fontSize: 27,
        fontWeight: FontWeight.w700,
        letterSpacing: -.55,
      ),
      titleLarge: TextStyle(
        fontSize: 21,
        fontWeight: FontWeight.w700,
        letterSpacing: -.3,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
      ),
      titleSmall: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
      ),
      bodyLarge: TextStyle(fontSize: 16, height: 1.48, letterSpacing: 0),
      bodyMedium: TextStyle(fontSize: 14, height: 1.4, letterSpacing: 0),
      bodySmall: TextStyle(fontSize: 12, height: 1.4, letterSpacing: .08),
      labelLarge: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        letterSpacing: .05,
      ),
      labelMedium: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: .15,
      ),
      labelSmall: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: .12,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 38),
      enabledBorder: inputBorder(scheme.outlineVariant),
      border: inputBorder(scheme.outlineVariant),
      focusedBorder: inputBorder(scheme.primary, 1.5),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: buttonShape,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ).copyWith(overlayColor: keyboard),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        side: BorderSide(color: scheme.outlineVariant),
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ).copyWith(overlayColor: keyboard),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerLowest,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      textStyle: TextStyle(
        fontFamily: 'Manrope',
        fontSize: 14,
        color: scheme.onSurface,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: buttonShape)
          .copyWith(overlayColor: keyboard),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      titleTextStyle: TextStyle(
        fontFamily: 'Manrope',
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
    expansionTileTheme: ExpansionTileThemeData(
      shape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      collapsedShape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
    ),
  );
}

class WorkspaceFrame extends StatelessWidget {
  const WorkspaceFrame({
    super.key,
    required this.library,
    required this.settingsSelected,
    required this.navigate,
    required this.settings,
    required this.importText,
    this.home,
    this.homeSelected = false,
    this.record,
    required this.child,
  });

  final bool library, settingsSelected;
  final ValueChanged<bool> navigate;
  final VoidCallback settings;
  final VoidCallback? importText;
  final VoidCallback? home;
  final bool homeSelected;
  final Widget? record;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      // Keep capture controls on their own row until the complete toolbar fits.
      final compact = size.maxWidth < (record == null ? 860 : 1040);
      final toolbar = Theme.of(context).brightness == Brightness.dark
          ? const Color(0xff20172B)
          : const Color(0xffFFFFFF);
      final toolbarInk = Theme.of(context).brightness == Brightness.dark
          ? const Color(0xffF0E3FF)
          : const Color(0xff543768);
      final toolbarSelection = Theme.of(context).brightness == Brightness.dark
          ? const Color(0xff4A3262)
          : const Color(0xffEBDDF8);
      final wordmark = Semantics(
        label: 'Yari',
        image: true,
        child: const YariWordmark(width: 104),
      );
      final brand = home == null
          ? wordmark
          : Tooltip(
              message: 'Yari home',
              child: Semantics(
                button: true,
                selected: homeSelected,
                child: InkWell(
                  onTap: home,
                  borderRadius: BorderRadius.circular(12),
                  child: wordmark,
                ),
              ),
            );

      Widget destination(
        String label,
        Widget icon,
        VoidCallback? onPressed, {
        bool selected = false,
        String? shortcut,
      }) {
        final button = Semantics(
          selected: selected,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: toolbarInk,
              backgroundColor: selected ? toolbarSelection : null,
              disabledForegroundColor: const Color(0xffB3A2BE),
              padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 13),
            ),
            onPressed: onPressed,
            icon: size.maxWidth < 480 ? null : icon,
            label: Text(label),
          ),
        );
        return shortcut == null
            ? button
            : Tooltip(message: '$label ($shortcut)', child: button);
      }

      final destinations = [
        destination(
          'Chat',
          const YariIcon(YariSymbol.chat),
          () => navigate(false),
          selected: !homeSelected && !settingsSelected && !library,
          shortcut: 'Ctrl+1',
        ),
        destination(
          'Meetings',
          const YariIcon(YariSymbol.meetings),
          () => navigate(true),
          selected: !settingsSelected && library,
          shortcut: 'Ctrl+2',
        ),
        destination(
          'Settings',
          const YariIcon(YariSymbol.settings),
          settings,
          selected: settingsSelected,
          shortcut: 'Ctrl+,',
        ),
      ];
      final import = destination(
        'Import text',
        const Icon(Icons.note_add_outlined, size: 19),
        importText,
      );

      return Column(
        children: [
          Material(
            color: toolbar,
            child: Padding(
              padding: EdgeInsets.fromLTRB(compact ? 12 : 24, 10, 20, 10),
              child: compact
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            brand,
                            const Spacer(),
                            if (record != null)
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 182,
                                ),
                                child: record!,
                              ),
                          ],
                        ),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(children: [...destinations, import]),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        brand,
                        const SizedBox(width: 28),
                        ...destinations,
                        const Spacer(),
                        import,
                        if (record != null) ...[
                          const SizedBox(width: 10),
                          SizedBox(width: 166, child: record),
                        ],
                      ],
                    ),
            ),
          ),
          Expanded(child: child),
        ],
      );
    },
  );
}

/// Keeps the transcript or answer aligned with its time marker as each row grows.
class TimelineLane extends StatelessWidget {
  const TimelineLane({
    super.key,
    required this.label,
    required this.child,
    this.active = false,
    this.first = false,
    this.last = false,
  });

  final String label;
  final Widget child;
  final bool active, first, last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final time = Text(
      label,
      style: theme.textTheme.labelMedium?.copyWith(
        color: colors.primary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return LayoutBuilder(
      builder: (context, size) {
        final sideBySide = size.maxWidth >= 488;
        return Stack(
          children: [
            if (!first || !last)
              Positioned(
                left: 4,
                top: first ? 17 : 0,
                bottom: last ? null : 0,
                height: last ? 17 : null,
                width: 1,
                child: ColoredBox(color: colors.outlineVariant),
              ),
            Positioned(
              left: 0,
              top: 13,
              child: Container(
                height: 9,
                width: 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? colors.primary : colors.surface,
                  border: Border.all(color: colors.primary, width: 1.5),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 7, 0, 9),
              child: sideBySide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 112,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 3, right: 8),
                            child: time,
                          ),
                        ),
                        Expanded(child: child),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [time, const SizedBox(height: 3), child],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class MeetingShortcut extends StatelessWidget {
  const MeetingShortcut({
    super.key,
    required this.title,
    this.subtitle = 'Open in meeting library',
    required this.open,
  });
  final String title;
  final String subtitle;
  final VoidCallback? open;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        const Divider(height: 1),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            Icons.calendar_today_outlined,
            color: theme.colorScheme.primary,
            size: 19,
          ),
          title: Text(title, style: theme.textTheme.titleSmall),
          subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
          trailing: const Icon(Icons.chevron_right, size: 19),
          onTap: open,
        ),
        const Divider(height: 1),
      ],
    );
  }
}

/// Displays the supplied artwork unchanged, framing its central wordmark.
class YariWordmark extends StatelessWidget {
  const YariWordmark({super.key, this.width = 104});
  final double width;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: ColoredBox(
      color: Colors.white,
      child: SizedBox(
        width: width,
        height: width * .49,
        child: ClipRect(
          child: OverflowBox(
            maxWidth: width * 2.20,
            maxHeight: width * 2.20 * 2 / 3,
            child: Image.asset(
              'assets/branding/yari-wordmark.png',
              width: width * 2.20,
              height: width * 2.20 * 2 / 3,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
    ),
  );
}
