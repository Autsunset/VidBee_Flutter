import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers/service_providers.dart';
import '../../shared/constants/languages.dart';
import '../../shared/i18n/app_localizations.dart';
import 'settings_choice_dialog.dart';

class LanguageThemeSettings extends ConsumerWidget {
  const LanguageThemeSettings({super.key});

  Future<void> _chooseLanguage(BuildContext context, WidgetRef ref) async {
    final loc = AppLocalizations.of(context)!;
    final notifier = ref.read(languageProvider.notifier);
    final languages = getLanguageList();
    final selection = await showSettingsChoiceDialog(
      context,
      title: loc.language,
      initialValue: notifier.state,
      values: languages.map((language) => language['code']!).toList(),
      label: _languageLabel,
      onPreview: (value) => notifier.state = value,
    );
    if (selection == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('language', selection);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${loc.languageChanged}: ${_languageLabel(selection)}'),
      ),
    );
  }

  Future<void> _chooseTheme(BuildContext context, WidgetRef ref) async {
    final loc = AppLocalizations.of(context)!;
    final selection = await showSettingsChoiceDialog(
      context,
      title: loc.themeMode,
      initialValue: ref.read(themeModeProvider),
      values: ThemeMode.values,
      label: (mode) => _themeLabel(loc, mode),
    );
    if (selection == null || !context.mounted) return;
    ref.read(themeModeProvider.notifier).state = selection;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_mode', selection.name);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${loc.themeChanged}: ${_themeLabel(loc, selection)}'),
      ),
    );
  }

  String _languageLabel(String code) =>
      getLanguageByCode(code)?.nativeName ?? code;

  String _themeLabel(AppLocalizations loc, ThemeMode mode) => switch (mode) {
    ThemeMode.system => loc.systemDefault,
    ThemeMode.light => loc.lightMode,
    ThemeMode.dark => loc.darkMode,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = AppLocalizations.of(context)!;
    final language = ref.watch(languageProvider);
    final themeMode = ref.watch(themeModeProvider);
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.language_outlined),
          title: Text(loc.language),
          subtitle: Text(_languageLabel(language)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _chooseLanguage(context, ref),
        ),
        ListTile(
          leading: const Icon(Icons.dark_mode_outlined),
          title: Text(loc.themeMode),
          subtitle: Text(_themeLabel(loc, themeMode)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _chooseTheme(context, ref),
        ),
      ],
    );
  }
}
