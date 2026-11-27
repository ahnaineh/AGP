import 'package:flutter/material.dart';

ThemeData workspaceTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff087568),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xff80dbc9) : const Color(0xff00685b),
        onPrimary: dark ? const Color(0xff0b2823) : Colors.white,
        surface: dark ? const Color(0xff171d20) : const Color(0xfffbfcfc),
        surfaceContainerLowest: dark ? const Color(0xff14191b) : Colors.white,
        surfaceContainerLow: dark
            ? const Color(0xff1e2528)
            : const Color(0xfff4f7f7),
        surfaceContainer: dark
            ? const Color(0xff232b2e)
            : const Color(0xffebf0f0),
        surfaceContainerHigh: dark
            ? const Color(0xff2a3538)
            : const Color(0xffe3ebeb),
        surfaceContainerHighest: dark
            ? const Color(0xff354448)
            : const Color(0xffd8e4e4),
        onSurface: dark ? const Color(0xffe7eeee) : const Color(0xff19272b),
        onSurfaceVariant: dark
            ? const Color(0xffafc0c2)
            : const Color(0xff4e6267),
        secondaryContainer: dark
            ? const Color(0xff233d38)
            : const Color(0xffdeeee9),
        onSecondaryContainer: dark
            ? const Color(0xffa6e5d6)
            : const Color(0xff12584d),
        outlineVariant: dark
            ? const Color(0xff39494d)
            : const Color(0xffd5dfe0),
        error: dark ? const Color(0xffffb2aa) : const Color(0xffa63835),
        errorContainer: dark
            ? const Color(0xff522d2c)
            : const Color(0xffffe7e4),
        onErrorContainer: dark
            ? const Color(0xffffc6bf)
            : const Color(0xff842522),
      );
  final radius = BorderRadius.circular(7);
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
    fontFamily: 'Lato',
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
        fontSize: 13,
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
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ).copyWith(overlayColor: keyboard),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        side: BorderSide(color: scheme.outlineVariant),
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ).copyWith(overlayColor: keyboard),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: buttonShape)
          .copyWith(overlayColor: keyboard),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      titleTextStyle: TextStyle(
        fontFamily: 'Lato',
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
    this.record,
    required this.child,
  });

  final bool library, settingsSelected;
  final ValueChanged<bool> navigate;
  final VoidCallback settings;
  final VoidCallback? importText;
  final Widget? record;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      // Keep capture controls on their own row until the complete toolbar fits.
      final compact = size.maxWidth < (record == null ? 720 : 960);
      final toolbar = Theme.of(context).brightness == Brightness.dark
          ? const Color(0xff11191b)
          : const Color(0xff183437);
      const toolbarInk = Color(0xffeaf5f3);
      const toolbarSelection = Color(0xff3b5858);
      final brand = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.graphic_eq_rounded,
            color: Color(0xff9fe6d2),
            size: 24,
          ),
          const SizedBox(width: 8),
          const Text(
            'AGP',
            style: TextStyle(
              color: toolbarInk,
              fontWeight: FontWeight.w700,
              fontSize: 21,
              letterSpacing: -.65,
            ),
          ),
        ],
      );

      Widget destination(
        String label,
        IconData icon,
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
              disabledForegroundColor: const Color(0xff9eafae),
              padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 13),
            ),
            onPressed: onPressed,
            icon: size.maxWidth < 480 ? null : Icon(icon, size: 17),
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
          Icons.chat_bubble_outline,
          () => navigate(false),
          selected: !settingsSelected && !library,
          shortcut: 'Ctrl+1',
        ),
        destination(
          'Meetings',
          Icons.calendar_today_outlined,
          () => navigate(true),
          selected: !settingsSelected && library,
          shortcut: 'Ctrl+2',
        ),
        destination(
          'Settings',
          Icons.tune,
          settings,
          selected: settingsSelected,
          shortcut: 'Ctrl+,',
        ),
      ];
      final import = destination(
        'Import text',
        Icons.note_add_outlined,
        importText,
      );

      return Column(
        children: [
          Material(
            color: toolbar,
            child: Padding(
              padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 7, 12, 7),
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
