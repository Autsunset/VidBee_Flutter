import 'package:flutter/material.dart';

import '../../shared/i18n/app_localizations.dart';

Future<T?> showSettingsChoiceDialog<T>(
  BuildContext context, {
  required String title,
  required T initialValue,
  required List<T> values,
  required String Function(T) label,
  ValueChanged<T>? onPreview,
}) {
  final loc = AppLocalizations.of(context)!;
  var selection = initialValue;
  return showDialog<T>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: RadioGroup<T>(
          groupValue: selection,
          onChanged: (value) {
            if (value == null) return;
            setDialogState(() => selection = value);
            onPreview?.call(value);
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final value in values)
                RadioListTile<T>(title: Text(label(value)), value: value),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(loc.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(selection),
            child: Text(loc.ok),
          ),
        ],
      ),
    ),
  );
}
