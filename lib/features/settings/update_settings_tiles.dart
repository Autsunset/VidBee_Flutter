import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/providers/service_providers.dart';
import '../../core/services/app_update_service.dart';
import '../../core/utils/app_logger.dart';
import '../../shared/constants/app_constants.dart';
import '../../shared/i18n/app_localizations.dart';

Future<String> loadSettingsAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    if (info.version.isNotEmpty) return info.version;
  } catch (error) {
    AppLogger.error('加载应用版本失败', error);
  }
  return AppConstants.appVersion;
}

class YtDlpUpdateSettingsTile extends ConsumerStatefulWidget {
  const YtDlpUpdateSettingsTile({super.key});

  @override
  ConsumerState<YtDlpUpdateSettingsTile> createState() =>
      _YtDlpUpdateSettingsTileState();
}

class _YtDlpUpdateSettingsTileState
    extends ConsumerState<YtDlpUpdateSettingsTile> {
  Map<String, String> _versionInfo = {};
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    _loadVersionInfo();
  }

  Future<void> _loadVersionInfo() async {
    try {
      final versionInfo = await ref.read(ytDlpServiceProvider).getVersionInfo();
      if (mounted) setState(() => _versionInfo = versionInfo);
    } catch (error) {
      AppLogger.error('加载版本信息失败', error);
    }
  }

  Future<void> _updateYtDlp() async {
    if (_isUpdating) return;
    final loc = AppLocalizations.of(context)!;
    setState(() => _isUpdating = true);
    try {
      final result = await ref.read(ytDlpServiceProvider).updateYtDlp();
      if (!mounted) return;
      await _loadVersionInfo();
      if (!mounted) return;

      final version = result.version;
      final message = result.message;
      final String feedback;
      if (result.success) {
        feedback = version == null || version.isEmpty
            ? loc.updateYtDlpSuccess
            : '${loc.updateYtDlpSuccess} ($version)';
      } else {
        feedback = message == null || message.isEmpty
            ? loc.updateYtDlpRetry
            : '${loc.updateYtDlpRetry}: $message';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(feedback),
          duration: const Duration(seconds: 3),
          backgroundColor: result.success ? null : Colors.red,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${loc.updateFailed}: $error'),
          duration: const Duration(seconds: 3),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _isUpdating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final version =
        _versionInfo['yt-dlp']?.replaceFirst('yt-dlp ', '') ?? 'Unknown';
    return ListTile(
      leading: _isUpdating ? _updateSpinner : const Icon(Icons.update_outlined),
      title: Text(loc.updateYtDlp),
      subtitle: Text(
        _versionInfo.isEmpty ? loc.updateYtDlp : '${loc.version}: $version',
      ),
      trailing: _isUpdating ? null : const Icon(Icons.chevron_right),
      onTap: _isUpdating ? null : _updateYtDlp,
    );
  }
}

class AppUpdateSettingsTile extends ConsumerStatefulWidget {
  const AppUpdateSettingsTile({super.key, required this.appVersion});

  final Future<String> appVersion;

  @override
  ConsumerState<AppUpdateSettingsTile> createState() =>
      _AppUpdateSettingsTileState();
}

class _AppUpdateSettingsTileState extends ConsumerState<AppUpdateSettingsTile> {
  bool _isChecking = false;
  bool _isDownloading = false;
  double? _progress;
  AppReleaseInfo? _latestRelease;
  late Future<UpdateSource> _source = UpdateSource.load();

  Future<void> _checkForUpdate() async {
    if (_isChecking || _isDownloading) return;
    final loc = AppLocalizations.of(context)!;
    setState(() {
      _isChecking = true;
      _progress = null;
    });

    try {
      final release = await ref.read(appUpdateServiceProvider).checkForUpdate();
      if (!mounted) return;
      setState(() => _latestRelease = release);

      if (!release.isUpdateAvailable) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(loc.noUpdate)));
        return;
      }

      final asset = release.asset;
      if (asset == null) {
        await _showNoCompatibleApkDialog(release, loc);
        return;
      }

      final install = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(loc.updateAvailable),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${loc.currentVersion}: ${release.currentVersion}'),
              Text('${loc.latestVersion}: ${release.latestVersion}'),
              const SizedBox(height: 8),
              Text('${loc.downloadPackage}: ${asset.name}'),
              Text('${loc.size}: ${_formatBytes(asset.size)}'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(loc.cancel),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.system_update_alt),
              label: Text(loc.downloadAndInstall),
            ),
          ],
        ),
      );
      if (install == true && mounted) await _downloadAndInstall(release);
    } catch (error) {
      AppLogger.error('检查应用更新失败', error);
      if (mounted) _showError('${loc.updateFailed}: $error');
    } finally {
      if (mounted) setState(() => _isChecking = false);
    }
  }

  Future<void> _downloadAndInstall(AppReleaseInfo release) async {
    final loc = AppLocalizations.of(context)!;
    setState(() {
      _isDownloading = true;
      _progress = 0;
    });

    try {
      final service = ref.read(appUpdateServiceProvider);
      final apk = await service.downloadReleaseAsset(
        release,
        onProgress: (receivedBytes, totalBytes) {
          if (!mounted || totalBytes == null || totalBytes == 0) return;
          setState(() => _progress = receivedBytes / totalBytes);
        },
      );
      if (!mounted) return;
      setState(() => _progress = 1);
      await service.installApk(apk.path);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(loc.installPackageReady)));
    } on PlatformException catch (error) {
      AppLogger.error('安装应用更新失败', error);
      if (!mounted) return;
      if (error.code == 'INSTALL_PERMISSION_REQUIRED') {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(loc.installPermissionRequired),
            content: Text(loc.installPermissionMessage),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(loc.ok),
              ),
            ],
          ),
        );
      } else {
        _showError('${loc.updateFailed}: ${error.message ?? error.code}');
      }
    } catch (error) {
      AppLogger.error('下载应用更新失败', error);
      if (mounted) _showError('${loc.updateFailed}: $error');
    } finally {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _progress = null;
        });
      }
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red),
    );
  }

  Future<void> _showNoCompatibleApkDialog(
    AppReleaseInfo release,
    AppLocalizations loc,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(loc.noCompatibleApk),
      content: Text(
        '${loc.latestVersion}: ${release.latestVersion}\n${release.releaseName}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.cancel),
        ),
        FilledButton(
          onPressed: release.releaseUrl.isEmpty
              ? null
              : () async {
                  final uri = Uri.parse(release.releaseUrl);
                  Navigator.of(context).pop();
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
          child: Text(loc.openReleasePage),
        ),
      ],
    ),
  );

  String _subtitle(AppLocalizations loc, String appVersion) {
    if (_isDownloading) {
      final progress = _progress;
      if (progress == null) return loc.updating;
      return '${loc.updating} ${(progress * 100).clamp(0, 100).toStringAsFixed(0)}%';
    }
    if (_isChecking) return loc.checkingForUpdates;

    final release = _latestRelease;
    if (release == null) return '${loc.currentVersion}: $appVersion';
    if (release.isUpdateAvailable) {
      return '${loc.updateAvailable}: ${release.currentVersion} -> ${release.latestVersion}';
    }
    return '${loc.noUpdate}: ${release.currentVersion}';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var size = bytes.toDouble();
    var unitIndex = 0;
    while (size >= 1024 && unitIndex < units.length - 1) {
      size /= 1024;
      unitIndex++;
    }
    final fixed = unitIndex == 0 ? 0 : 1;
    return '${size.toStringAsFixed(fixed)} ${units[unitIndex]}';
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    final busy = _isChecking || _isDownloading;
    return ListTile(
      leading: busy
          ? _updateSpinner
          : const Icon(Icons.system_update_alt_outlined),
      title: Text(loc.checkForUpdates),
      subtitle: FutureBuilder<String>(
        future: widget.appVersion,
        builder: (context, snapshot) =>
            Text(_subtitle(loc, snapshot.data ?? AppConstants.appVersion)),
      ),
      trailing: busy
          ? null
          : FutureBuilder<UpdateSource>(
              future: _source,
              builder: (context, snapshot) => PopupMenuButton<UpdateSource>(
                tooltip: loc.updateSource,
                icon: const Icon(Icons.dns_outlined),
                initialValue: snapshot.data,
                onSelected: (value) async {
                  await value.save();
                  if (mounted) setState(() => _source = Future.value(value));
                },
                itemBuilder: (_) => [
                  for (final source in UpdateSource.values)
                    CheckedPopupMenuItem(
                      value: source,
                      checked: source == snapshot.data,
                      child: Text(switch (source) {
                        UpdateSource.auto => loc.fastestSource,
                        UpdateSource.github => 'GitHub',
                        UpdateSource.mirror => 'gh-proxy.com',
                      }),
                    ),
                ],
              ),
            ),
      onTap: busy ? null : _checkForUpdate,
    );
  }
}

const _updateSpinner = SizedBox(
  width: 24,
  height: 24,
  child: CircularProgressIndicator(strokeWidth: 2),
);
