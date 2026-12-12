import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers/service_providers.dart';
import '../../shared/i18n/app_localizations.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/glass_widgets.dart';
import '../../shared/widgets/workspace_widgets.dart';
import 'appearance_settings_section.dart';
import 'download_preferences_section.dart';
import 'language_theme_settings.dart';
import 'settings_section_header.dart';
import 'settings_tools.dart';
import 'site_cookie_settings.dart';
import 'update_settings_tiles.dart';
import 'user_agent_settings_tile.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _scrollController = ScrollController();
  late final Future<String> _appVersion;

  @override
  void initState() {
    super.initState();
    _appVersion = loadSettingsAppVersion();
    _loadLanguage();
  }

  Future<void> _loadLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLanguage = prefs.getString('language');
    if (!mounted || savedLanguage == null || savedLanguage.isEmpty) return;
    ref.read(languageProvider.notifier).state = resolveAppLanguageCode(
      savedLanguage,
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final isGlass = AppTheme.isLiquidGlass(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final appearance = _SettingsGroup(
      key: const ValueKey('appearance'),
      title: loc.appearance,
      children: const [AppearanceSettingsSection(), LanguageThemeSettings()],
    );
    return ListView(
      controller: _scrollController,
      padding: isGlass
          ? EdgeInsets.only(bottom: 24 + mediaPadding.bottom)
          : EdgeInsets.only(top: mediaPadding.top, bottom: mediaPadding.bottom),
      children: [
        if (isGlass) ...[
          WorkspaceHeading(
            title: loc.settings,
            description: loc.settingsDescription,
          ),
          appearance,
        ],
        _SettingsGroup(
          key: const ValueKey('downloads'),
          title: loc.downloadSettings,
          separated: false,
          children: const [DownloadPreferencesSection()],
        ),
        _SettingsGroup(
          key: const ValueKey('formats'),
          title: loc.defaultSettings,
          children: const [DefaultFormatSettingsSection()],
        ),
        if (!isGlass) appearance,
        _SettingsGroup(
          key: const ValueKey('permissions'),
          title: loc.permissionManagement,
          children: const [SettingsPermissionTiles()],
        ),
        _SettingsGroup(
          key: const ValueKey('cookies'),
          title: loc.cookieManagement,
          children: const [SiteCookieSettings()],
        ),
        _SettingsGroup(
          key: const ValueKey('advanced'),
          title: loc.advanced,
          children: [
            const SettingsLogsTile(),
            const YtDlpUpdateSettingsTile(),
            AppUpdateSettingsTile(appVersion: _appVersion),
            const SettingsClearCacheTile(),
            const UserAgentSettingsTile(),
          ],
        ),
        _SettingsGroup(
          key: const ValueKey('about'),
          title: loc.about,
          children: [AboutSettingsTile(appVersion: _appVersion)],
        ),
      ],
    );
  }
}

class _SettingsGroup extends StatefulWidget {
  const _SettingsGroup({
    super.key,
    required this.title,
    required this.children,
    this.separated = true,
  });

  final String title;
  final List<Widget> children;
  final bool separated;

  @override
  State<_SettingsGroup> createState() => _SettingsGroupState();
}

class _SettingsGroupState extends State<_SettingsGroup>
    with AutomaticKeepAliveClientMixin<_SettingsGroup> {
  final _contentKey = GlobalKey();

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isGlass = AppTheme.isLiquidGlass(context);
    final content = Column(
      key: _contentKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isGlass && widget.separated) const Divider(),
        SettingsSectionHeader(widget.title),
        ...widget.children,
      ],
    );
    if (!isGlass) return content;
    return GlassCard(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.only(bottom: 8),
      child: content,
    );
  }
}
