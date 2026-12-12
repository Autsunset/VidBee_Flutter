import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers/service_providers.dart';
import '../../core/utils/permission_helper.dart';
import '../../shared/i18n/app_localizations.dart';
import 'settings_choice_dialog.dart';

class DownloadPreferencesSection extends ConsumerStatefulWidget {
  const DownloadPreferencesSection({super.key});

  @override
  ConsumerState<DownloadPreferencesSection> createState() =>
      _DownloadPreferencesSectionState();
}

class _DownloadPreferencesSectionState
    extends ConsumerState<DownloadPreferencesSection> {
  int _concurrentDownloads = 3;
  bool _enableNotification = true;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _concurrentDownloads = prefs.getInt('max_concurrent_downloads') ?? 3;
      _enableNotification = prefs.getBool('enable_notification') ?? true;
    });
    final savedPath = prefs.getString('download_path');
    final downloadPath = savedPath != null && savedPath.isNotEmpty
        ? savedPath
        : await PermissionHelper.getDefaultDownloadPath();
    if (mounted) ref.read(downloadPathProvider.notifier).state = downloadPath;
  }

  Future<void> _selectDownloadPath() async {
    final loc = AppLocalizations.of(context)!;
    final hasPermission =
        await PermissionHelper.checkManageExternalStoragePermission();
    if (!mounted) return;
    if (!hasPermission) {
      await PermissionHelper.showPermissionDialog(
        context,
        title: loc.needStoragePermission,
        message: loc.storagePermissionMessage,
        onGranted: () async {
          await PermissionHelper.openManageExternalStorageSettings();
        },
      );
      return;
    }

    try {
      final selectedPath = await FilePicker.platform.getDirectoryPath(
        dialogTitle: loc.selectDownloadDirectory,
      );
      if (selectedPath == null || !mounted) return;
      ref.read(downloadPathProvider.notifier).state = selectedPath;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('download_path', selectedPath);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            loc.downloadPathSaved.replaceAll('{path}', selectedPath),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(loc.selectPathFailed.replaceAll('{error}', '$error')),
        ),
      );
    }
  }

  Future<void> _selectConcurrentDownloads() async {
    final loc = AppLocalizations.of(context)!;
    final selection = await showSettingsChoiceDialog(
      context,
      title: loc.concurrentDownloads,
      initialValue: _concurrentDownloads,
      values: const [1, 2, 3, 4, 5],
      label: (value) => '$value',
    );
    if (selection == null || !mounted) return;
    setState(() => _concurrentDownloads = selection);
    ref.read(downloadServiceProvider).setMaxConcurrentDownloads(selection);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('max_concurrent_downloads', selection);
  }

  Future<void> _setNotifications(bool enabled) async {
    setState(() => _enableNotification = enabled);
    ref.read(downloadServiceProvider).setNotificationsEnabled(enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('enable_notification', enabled);
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final downloadPath = ref.watch(downloadPathProvider);
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: Text(loc.downloadPath),
          subtitle: Text(downloadPath),
          trailing: const Icon(Icons.chevron_right),
          onTap: _selectDownloadPath,
        ),
        ListTile(
          leading: const Icon(Icons.download_done_outlined),
          title: Text(loc.concurrentDownloads),
          subtitle: Text('$_concurrentDownloads'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _selectConcurrentDownloads,
        ),
        SwitchListTile(
          secondary: const Icon(Icons.notifications_outlined),
          title: Text(loc.enableNotification),
          value: _enableNotification,
          onChanged: _setNotifications,
        ),
      ],
    );
  }
}

class DefaultFormatSettingsSection extends StatefulWidget {
  const DefaultFormatSettingsSection({super.key});

  @override
  State<DefaultFormatSettingsSection> createState() =>
      _DefaultFormatSettingsSectionState();
}

class _DefaultFormatSettingsSectionState
    extends State<DefaultFormatSettingsSection> {
  String _videoQuality = '1080p';
  String _audioQuality = '3';

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _videoQuality = prefs.getString('default_video_quality') ?? '1080p';
      _audioQuality = prefs.getString('default_audio_quality') ?? '3';
    });
  }

  Future<void> _selectVideoQuality() async {
    final loc = AppLocalizations.of(context)!;
    final choices = _videoLabels(loc);
    final selection = await showSettingsChoiceDialog(
      context,
      title: loc.videoQuality,
      initialValue: _videoQuality,
      values: choices.keys.toList(),
      label: (value) => choices[value]!,
    );
    if (selection == null || !mounted) return;
    setState(() => _videoQuality = selection);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('default_video_quality', selection);
  }

  Future<void> _selectAudioQuality() async {
    final loc = AppLocalizations.of(context)!;
    final choices = _audioLabels(loc);
    final selection = await showSettingsChoiceDialog(
      context,
      title: loc.audioQuality,
      initialValue: _audioQuality,
      values: choices.keys.toList(),
      label: (value) => '$value (${choices[value]})',
    );
    if (selection == null || !mounted) return;
    setState(() => _audioQuality = selection);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('default_audio_quality', selection);
  }

  Map<String, String> _videoLabels(AppLocalizations loc) => {
    '2160p': '4K (2160p)',
    '1440p': '2K (1440p)',
    '1080p': 'FHD (1080p)',
    '720p': 'HD (720p)',
    '480p': 'SD (480p)',
    '360p': 'LD (360p)',
    'best': loc.best,
  };

  Map<String, String> _audioLabels(AppLocalizations loc) => {
    '0': '${loc.best} (320Kbps)',
    '1': '${loc.good} (256Kbps)',
    '2': '${loc.good} (192Kbps)',
    '3': '${loc.normal} (160Kbps)',
    '4': '${loc.normal} (128Kbps)',
    '5': '${loc.low} (112Kbps)',
    '6': '${loc.low} (96Kbps)',
    '7': '${loc.veryLow} (80Kbps)',
    '8': '${loc.veryLow} (64Kbps)',
    '9': '${loc.veryLow} (48Kbps)',
  };

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.video_library_outlined),
          title: Text(loc.videoQuality),
          subtitle: Text(_videoLabels(loc)[_videoQuality] ?? _videoQuality),
          trailing: const Icon(Icons.chevron_right),
          onTap: _selectVideoQuality,
        ),
        ListTile(
          leading: const Icon(Icons.audiotrack_outlined),
          title: Text(loc.audioQuality),
          subtitle: Text(_audioLabels(loc)[_audioQuality] ?? _audioQuality),
          trailing: const Icon(Icons.chevron_right),
          onTap: _selectAudioQuality,
        ),
      ],
    );
  }
}
