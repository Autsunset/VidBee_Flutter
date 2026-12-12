import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/app_logger.dart';
import '../../core/utils/permission_helper.dart';
import '../../shared/constants/app_constants.dart';
import '../../shared/i18n/app_localizations.dart';
import 'logs_page.dart';

class SettingsPermissionTiles extends StatelessWidget {
  const SettingsPermissionTiles({super.key});

  Future<void> _requestStoragePermission(BuildContext context) async {
    final loc = AppLocalizations.of(context)!;
    final granted = await PermissionHelper.requestDownloadStoragePermission();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(granted ? loc.permissionGranted : loc.permissionDenied),
      ),
    );
  }

  Future<void> _requestNotificationPermission(BuildContext context) async {
    final loc = AppLocalizations.of(context)!;
    final status = await Permission.notification.request();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          status.isGranted ? loc.permissionGranted : loc.permissionDenied,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.storage_outlined),
          title: Text(loc.storagePermission),
          subtitle: Text(loc.storagePermission),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _requestStoragePermission(context),
        ),
        ListTile(
          leading: const Icon(Icons.notifications_active_outlined),
          title: Text(loc.notificationSettings),
          subtitle: Text(loc.notificationSettings),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _requestNotificationPermission(context),
        ),
      ],
    );
  }
}

class SettingsLogsTile extends StatelessWidget {
  const SettingsLogsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    return ListTile(
      leading: const Icon(Icons.article_outlined),
      title: Text(loc.logs),
      subtitle: Text(loc.logsSubtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (context) => const LogsPage())),
    );
  }
}

class SettingsClearCacheTile extends StatelessWidget {
  const SettingsClearCacheTile({super.key});

  Future<void> _showClearCacheDialog(BuildContext context) async {
    final loc = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.clearCache),
        content: Text(loc.clearCacheConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(loc.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: Text(loc.clearAction),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final cleared = await _clearAppCache();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(cleared ? loc.cacheCleared : loc.cacheClearFailed),
      ),
    );
  }

  Future<bool> _clearAppCache() async {
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();

      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final entity in tempDir.list()) {
          try {
            await entity.delete(recursive: true);
          } catch (error) {
            AppLogger.error('删除缓存项失败: ${entity.path}', error);
          }
        }
      }

      final externalDir = await getExternalStorageDirectory();
      final docsDir =
          externalDir ??
          (Platform.isAndroid
              ? await getApplicationSupportDirectory()
              : Directory.current);
      final mergedCookies = File('${docsDir.path}/merged_cookies.txt');
      if (await mergedCookies.exists()) await mergedCookies.delete();
      return true;
    } catch (error) {
      AppLogger.error('清理缓存失败', error);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    return ListTile(
      leading: const Icon(Icons.delete_sweep_outlined),
      title: Text(loc.clearCache),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _showClearCacheDialog(context),
    );
  }
}

class AboutSettingsTile extends StatelessWidget {
  const AboutSettingsTile({super.key, required this.appVersion});

  final Future<String> appVersion;

  void _showAboutDialog(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.about),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.download_for_offline, size: 48),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppConstants.appName,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        FutureBuilder<String>(
                          future: appVersion,
                          builder: (context, snapshot) => Text(
                            '${loc.version} ${snapshot.data ?? AppConstants.appVersion}',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(loc.appDescription),
              const SizedBox(height: 16),
              InkWell(
                onTap: () async {
                  final uri = Uri.parse(AppConstants.githubUrl);
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                child: Row(
                  children: [
                    const Icon(Icons.code, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        AppConstants.githubUrl,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          decoration: TextDecoration.underline,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '© 2026 ${AppConstants.appName}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(loc.close),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    return ListTile(
      leading: const Icon(Icons.info_outlined),
      title: Text('${loc.about} VidBee_Flutter'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _showAboutDialog(context),
    );
  }
}
