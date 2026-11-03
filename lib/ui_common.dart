import 'package:flutter/material.dart';

import 'app_settings.dart';
import 'l10n/app_localizations.dart';

/// Shared UI atoms used on every page — section headers, value rows,
/// confirm dialogs, progress bars — so spacing, typography and colors
/// stay identical app-wide.

/// Section title above a grouped card or list.
Widget sectionHeader(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
    );

/// Row trailing: current value plus a chevron.
Widget valueTrailing(BuildContext context, String value) {
  final color = Theme.of(context).colorScheme.onSurfaceVariant;
  return Row(mainAxisSize: MainAxisSize.min, children: [
    Flexible(child: Text(value, style: TextStyle(color: color))),
    const SizedBox(width: 4),
    Icon(Icons.chevron_right, size: 20, color: color),
  ]);
}

/// Display name of the UI language currently set in [kSettings].
String localeLabel(AppLocalizations l10n) => switch (kSettings.localeCode) {
      'zhHant' => l10n.localeZhHant,
      'zhHans' => l10n.localeZhHans,
      'en' => l10n.localeEn,
      _ => l10n.localeSystem,
    };

/// Confirmation dialog with a cancel and a confirm button. Destructive
/// confirmations tint the confirm button with the scheme error color.
Future<bool> showConfirmDialog({
  required BuildContext context,
  required String title,
  required String body,
  required String confirmLabel,
  required String cancelLabel,
  bool destructive = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(cancelLabel)),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: destructive
              ? TextButton.styleFrom(
                  foregroundColor:
                      Theme.of(context).colorScheme.error,
                )
              : null,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

/// App-wide rounded linear progress bar.
class RoundedProgress extends StatelessWidget {
  final double? value;
  const RoundedProgress({super.key, this.value});

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: value,
      minHeight: 6,
      borderRadius: BorderRadius.circular(3),
    );
  }
}
