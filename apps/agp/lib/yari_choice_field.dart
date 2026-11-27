import 'package:flutter/material.dart';

class YariOption<T> {
  const YariOption(this.value, this.label);
  final T value;
  final String label;
}

/// Keeps selection explicit: opening, searching or cancelling never applies it.
class YariChoiceField<T> extends StatelessWidget {
  const YariChoiceField({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.options,
    required this.onChanged,
    this.selectedValue,
    this.footerLabel,
    this.onFooter,
    this.compact = false,
  });
  final String label, valueLabel;
  final List<YariOption<T>> options;
  final T? selectedValue;
  final ValueChanged<T>? onChanged;
  final String? footerLabel;
  final VoidCallback? onFooter;
  final bool compact;

  Future<void> _choose(BuildContext context) async {
    final picked = await showDialog<YariOption<T>>(
      context: context,
      builder: (_) => _ChoiceDialog<T>(
        label: label,
        options: options,
        selectedValue: selectedValue,
        footerLabel: footerLabel,
        onFooter: onFooter,
      ),
    );
    if (picked != null && context.mounted) onChanged?.call(picked.value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: label,
      child: OutlinedButton(
        onPressed: onChanged == null ? null : () => _choose(context),
        style: OutlinedButton.styleFrom(
          backgroundColor: colors.surfaceContainerLowest,
          padding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: compact ? 10 : 15,
          ),
          alignment: Alignment.centerLeft,
        ),
        child: Row(
          mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
          children: [
            Icon(Icons.tune_rounded, size: 18, color: colors.primary),
            const SizedBox(width: 10),
            Flexible(child: Text(valueLabel, overflow: TextOverflow.ellipsis)),
            SizedBox(width: compact ? 10 : 18),
            Icon(Icons.unfold_more_rounded, size: 19, color: colors.primary),
          ],
        ),
      ),
    );
  }
}

class _ChoiceDialog<T> extends StatefulWidget {
  const _ChoiceDialog({
    required this.label,
    required this.options,
    this.selectedValue,
    this.footerLabel,
    this.onFooter,
  });
  final String label;
  final List<YariOption<T>> options;
  final T? selectedValue;
  final String? footerLabel;
  final VoidCallback? onFooter;
  @override
  State<_ChoiceDialog<T>> createState() => _ChoiceDialogState<T>();
}

class _ChoiceDialogState<T> extends State<_ChoiceDialog<T>> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final options = widget.options
        .where(
          (o) => o.label.toLowerCase().contains(_query.trim().toLowerCase()),
        )
        .toList();
    return Dialog(
      child: SizedBox(
        width: 520,
        height: (MediaQuery.sizeOf(context).height * .72).clamp(240.0, 520.0),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search choices',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                onChanged: (value) => setState(() => _query = value),
                onSubmitted: (_) {
                  if (options.length == 1) {
                    Navigator.pop(context, options.single);
                  }
                },
              ),
              const SizedBox(height: 14),
              Expanded(
                child: options.isEmpty
                    ? Center(
                        child: Text(
                          widget.options.isEmpty
                              ? 'Add and connect a model in Connections to choose it here.'
                              : 'No matching choices.',
                        ),
                      )
                    : ListView.separated(
                        itemCount: options.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final option = options[index];
                          final selected = option.value == widget.selectedValue;
                          return Semantics(
                            selected: selected,
                            child: Material(
                              color: selected
                                  ? colors.secondaryContainer
                                  : colors.surfaceContainerLow,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(
                                  color: selected
                                      ? colors.primary
                                      : colors.outlineVariant,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 5,
                                ),
                                title: Text(option.label),
                                trailing: Icon(
                                  selected
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  color: selected
                                      ? colors.primary
                                      : colors.onSurfaceVariant,
                                  size: 22,
                                ),
                                onTap: () => Navigator.pop(context, option),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              if (widget.onFooter != null) ...[
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(widget.footerLabel ?? 'Manage choices'),
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onFooter!();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
