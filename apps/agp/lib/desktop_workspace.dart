import 'package:flutter/material.dart';

ThemeData workspaceTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xff474c97),
    brightness: brightness,
    primary: dark ? const Color(0xffbdc3ff) : const Color(0xff40468a),
    surface: dark ? const Color(0xff20212b) : const Color(0xfffafafe),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'DejaVu Sans',
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        fontFamily: 'DejaVu Serif',
        fontSize: 36,
        letterSpacing: -1.3,
      ),
      headlineSmall: TextStyle(
        fontFamily: 'DejaVu Serif',
        fontSize: 30,
        letterSpacing: -.8,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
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
      final compact = size.maxWidth < 840;
      final scheme = Theme.of(context).colorScheme;
      final ink = scheme.onSurface;
      final brand = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.graphic_eq_rounded,
              size: 23,
              color: scheme.onPrimary,
            ),
          ),
          const SizedBox(width: 9),
          Text(
            'AGP',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 22,
              letterSpacing: -1,
              color: ink,
            ),
          ),
        ],
      );
      Widget destination(
        String title,
        IconData icon,
        VoidCallback? action, {
        bool selected = false,
      }) => Semantics(
        selected: selected,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            alignment: Alignment.centerLeft,
            minimumSize: Size(compact ? 0 : 174, 40),
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
            foregroundColor: selected ? scheme.onSecondaryContainer : ink,
            backgroundColor: selected ? scheme.secondaryContainer : null,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: action,
          icon: size.maxWidth < 460 ? null : Icon(icon, size: 19),
          label: Text(title),
        ),
      );
      final chat = destination(
        'Chat',
        Icons.chat_bubble_outline_rounded,
        () => navigate(false),
        selected: !settingsSelected && !library,
      );
      final meetings = destination(
        'Meetings',
        Icons.collections_bookmark_outlined,
        () => navigate(true),
        selected: !settingsSelected && library,
      );
      final prefs = destination(
        'Settings',
        Icons.tune,
        settings,
        selected: settingsSelected,
      );
      final action = destination(
        'Import text',
        Icons.note_add_outlined,
        importText,
      );
      if (compact) {
        return Column(
          children: [
            Material(
              color: scheme.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        brand,
                        const Spacer(),
                        if (record != null) Flexible(flex: 5, child: record!),
                      ],
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [chat, meetings, prefs, action]),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: child),
          ],
        );
      }
      return Row(
        children: [
          Material(
            color: scheme.surfaceContainer,
            child: SizedBox(
              width: 212,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: brand,
                    ),
                    const SizedBox(height: 24),
                    ?record,
                    const SizedBox(height: 22),
                    chat,
                    const SizedBox(height: 4),
                    meetings,
                    action,
                    const Spacer(),
                    const Divider(),
                    prefs,
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: child),
        ],
      );
    },
  );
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
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: Icon(Icons.book_outlined, color: colors.primary),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: open,
      ),
    );
  }
}
