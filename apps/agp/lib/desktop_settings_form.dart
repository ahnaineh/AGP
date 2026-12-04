import 'package:flutter/material.dart';

/// Settings owns its own detail routes. Outside the workspace the same
/// controls can still be opened by the chat composer or recording workflow.
class SettingsSurface extends InheritedWidget {
  const SettingsSurface({super.key, required super.child});
  static bool contains(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsSurface>() != null;
  @override
  bool updateShouldNotify(SettingsSurface oldWidget) => false;
}

Future<T?> openSettingsDetail<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  if (!SettingsSurface.contains(context)) {
    return showDialog<T>(
      context: context,
      builder: builder,
      barrierDismissible: barrierDismissible,
    );
  }
  return Navigator.of(context).push<T>(
    MaterialPageRoute(
      builder: (context) => SettingsScroll(child: builder(context)),
    ),
  );
}

class SettingsScroll extends StatelessWidget {
  const SettingsScroll({
    super.key,
    required this.child,
    this.maxWidth = 670,
    this.alignment = Alignment.topLeft,
  });
  final Widget child;
  final double maxWidth;
  final Alignment alignment;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 28),
      child: Align(
        alignment: alignment,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    ),
  );
}

class SettingsForm extends StatelessWidget {
  const SettingsForm({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.scrollable = false,
    this.showPageTitle = false,
  });
  final Widget title, content;
  final List<Widget> actions;
  final bool scrollable, showPageTitle;
  @override
  Widget build(BuildContext context) {
    if (!SettingsSurface.contains(context)) {
      return AlertDialog(
        title: title,
        content: content,
        actions: actions,
        scrollable: scrollable,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showPageTitle)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: DefaultTextStyle(
              style: Theme.of(context).textTheme.titleLarge!,
              child: title,
            ),
          ),
        content,
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Divider(height: 15),
                Wrap(spacing: 8, runSpacing: 6, children: actions),
              ],
            ),
          ),
      ],
    );
  }
}
