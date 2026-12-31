import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/app_logger.dart';

class AppReleaseAsset {
  const AppReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
    this.digest,
  });

  factory AppReleaseAsset.fromJson(Map<String, dynamic> json) {
    return AppReleaseAsset(
      name: json['name'] as String? ?? '',
      downloadUrl: json['browser_download_url'] as String? ?? '',
      digest: json['digest'] as String?,
      size: json['size'] as int? ?? 0,
    );
  }

  final String name;
  final String downloadUrl;
  final int size;
  final String? digest;
}

class AppReleaseInfo {
  const AppReleaseInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseName,
    required this.releaseUrl,
    required this.isUpdateAvailable,
    required this.asset,
  });

  final String currentVersion;
  final String latestVersion;
  final String releaseName;
  final String releaseUrl;
  final bool isUpdateAvailable;
  final AppReleaseAsset? asset;
}

enum UpdateSource {
  auto,
  github,
  mirror;

  static const _key = 'app_update_source';
  static const _mirror = 'https://gh-proxy.com/';

  static Future<UpdateSource> load() async {
    final value = (await SharedPreferences.getInstance()).getString(_key);
    return values.firstWhere((item) => item.name == value, orElse: () => auto);
  }

  Future<void> save() async {
    await (await SharedPreferences.getInstance()).setString(_key, name);
  }

  List<String> urls(String url) => [
    if (this != mirror) url,
    if (this != github) '$_mirror$url',
  ];
}

class AppUpdateService {
  AppUpdateService({
    http.Client? client,
    Future<Directory> Function()? temporaryDirectoryProvider,
  }) : _client = client ?? http.Client(),
       _temporaryDirectoryProvider =
           temporaryDirectoryProvider ?? getTemporaryDirectory;

  static const _channel = MethodChannel('com.vidbee.app_update');
  static const _latestReleaseApi =
      'https://api.github.com/repos/Autsunset/VidBee_Flutter/releases/latest';

  final http.Client _client;
  final Future<Directory> Function() _temporaryDirectoryProvider;

  Future<AppReleaseInfo> checkForUpdate() async {
    final packageInfo = await PackageInfo.fromPlatform();
    final supportedAbis = await getSupportedAbis();
    final source = await UpdateSource.load();
    final json = await _tryUrls(source.urls(_latestReleaseApi), (url) async {
      final response = await _client
          .get(
            Uri.parse(url),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'X-GitHub-Api-Version': '2022-11-28',
            },
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'GitHub release request failed: ${response.statusCode}',
        );
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['tag_name'] is! String || data['assets'] is! List) {
        throw const FormatException('Invalid release');
      }
      return data;
    });
    final tagName = json['tag_name'] as String? ?? '';
    final assetsJson = json['assets'] as List<dynamic>? ?? const [];
    final assets = assetsJson
        .whereType<Map<String, dynamic>>()
        .map(AppReleaseAsset.fromJson)
        .where(
          (asset) =>
              asset.downloadUrl.startsWith(
                'https://github.com/Autsunset/VidBee_Flutter/releases/download/',
              ) &&
              !asset.name.contains('/') &&
              !asset.name.contains(r'\'),
        )
        .toList();
    final asset = selectBestApkAsset(assets, supportedAbis);

    return AppReleaseInfo(
      currentVersion: packageInfo.version,
      latestVersion: normalizeVersion(tagName),
      releaseName: json['name'] as String? ?? tagName,
      releaseUrl: 'https://github.com/Autsunset/VidBee_Flutter/releases/latest',
      isUpdateAvailable: isNewerVersion(tagName, packageInfo.version),
      asset: asset,
    );
  }

  Future<List<String>> getSupportedAbis() async {
    try {
      final result = await _channel.invokeListMethod<String>(
        'getSupportedAbis',
      );
      return result ?? const [];
    } catch (e) {
      AppLogger.error('获取设备 ABI 失败', e);
      return const [];
    }
  }

  Future<File> downloadReleaseAsset(
    AppReleaseInfo release, {
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    final asset = release.asset;
    if (asset == null || asset.downloadUrl.isEmpty) {
      throw StateError('No compatible APK asset found');
    }

    final urls = asset.downloadUrl.startsWith('https://github.com/')
        ? (await UpdateSource.load()).urls(asset.downloadUrl)
        : [asset.downloadUrl];
    if (urls.length > 1) {
      final times = await Future.wait(urls.map(_probe));
      if (times.last < times.first) {
        urls.insert(0, urls.removeLast());
      }
    }
    return _tryUrls(urls, (url) => _download(asset, url, onProgress));
  }

  Future<T> _tryUrls<T>(
    List<String> urls,
    Future<T> Function(String) action,
  ) async {
    for (final url in urls) {
      try {
        return await action(url);
      } catch (_) {
        if (url == urls.last) rethrow;
      }
    }
    throw StateError('No update source');
  }

  Future<int> _probe(String url) async {
    final watch = Stopwatch()..start();
    const timeout = Duration(seconds: 4);
    try {
      final request = http.Request('GET', Uri.parse(url))
        ..headers['Range'] = 'bytes=0-32767';
      final response = await _client.send(request).timeout(timeout);
      final sample = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(timeout)) {
        if (![200, 206].contains(response.statusCode)) break;
        sample.add(chunk);
        if (sample.length >= 32768) {
          final bytes = sample.takeBytes();
          if (bytes[0] == 80 && bytes[1] == 75) {
            return watch.elapsedMicroseconds;
          }
          break;
        }
      }
    } catch (_) {
      // Keep sources without range support as a fallback.
    }
    return 1 << 60;
  }

  Future<File> _download(
    AppReleaseAsset asset,
    String url,
    void Function(int, int?)? onProgress,
  ) async {
    final directory = await _temporaryDirectoryProvider();
    final file = File('${directory.path}/${asset.name}');
    if (await file.exists()) {
      await file.delete();
    }

    final request = http.Request('GET', Uri.parse(url));
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.listen(null).cancel();
      throw HttpException(
        'APK download failed: ${response.statusCode}',
        uri: Uri.parse(url),
      );
    }

    final totalBytes = asset.size > 0 ? asset.size : response.contentLength;
    var receivedBytes = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 20),
      )) {
        receivedBytes += chunk.length;
        if (totalBytes != null && receivedBytes > totalBytes) {
          throw const HttpException('APK exceeds expected size');
        }
        sink.add(chunk);
        onProgress?.call(receivedBytes, totalBytes);
      }
      await sink.flush();
      await sink.close();
      if (totalBytes != null && receivedBytes != totalBytes) {
        throw HttpException(
          'APK download incomplete: received $receivedBytes of $totalBytes bytes',
          uri: Uri.parse(url),
        );
      }
      if (asset.digest?.startsWith('sha256:') == true) {
        final hash = await sha256.bind(file.openRead()).first;
        if ('sha256:$hash' != asset.digest) {
          throw const HttpException('APK checksum mismatch');
        }
      }
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {
        // 保留原始下载异常，并继续清理半成品。
      }
      if (await file.exists()) {
        await file.delete();
      }
      rethrow;
    }

    AppLogger.info('应用更新安装包下载完成: ${file.path}');
    return file;
  }

  Future<void> installApk(String filePath) async {
    await _channel.invokeMethod<void>('installApk', {'filePath': filePath});
  }

  void dispose() {
    _client.close();
  }

  static AppReleaseAsset? selectBestApkAsset(
    List<AppReleaseAsset> assets,
    List<String> supportedAbis,
  ) {
    final apkAssets = assets
        .where((asset) => asset.name.toLowerCase().endsWith('.apk'))
        .where((asset) => asset.downloadUrl.isNotEmpty)
        .toList();
    if (apkAssets.isEmpty) return null;

    for (final abi in supportedAbis) {
      final normalizedAbi = abi.toLowerCase();
      for (final asset in apkAssets) {
        if (asset.name.toLowerCase().contains(normalizedAbi)) {
          return asset;
        }
      }
    }

    for (final asset in apkAssets) {
      if (!_containsKnownAbi(asset.name)) {
        return asset;
      }
    }

    return supportedAbis.isEmpty ? apkAssets.first : null;
  }

  static bool isNewerVersion(String latest, String current) {
    final latestParts = _parseVersionParts(latest);
    final currentParts = _parseVersionParts(current);
    final length = latestParts.length > currentParts.length
        ? latestParts.length
        : currentParts.length;

    for (var i = 0; i < length; i++) {
      final latestPart = i < latestParts.length ? latestParts[i] : 0;
      final currentPart = i < currentParts.length ? currentParts[i] : 0;
      if (latestPart > currentPart) return true;
      if (latestPart < currentPart) return false;
    }
    return false;
  }

  static String normalizeVersion(String version) {
    return version
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first
        .split('-')
        .first;
  }

  static List<int> _parseVersionParts(String version) {
    final normalized = normalizeVersion(version);
    if (normalized.isEmpty) return const [0];
    return normalized
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
  }

  static bool _containsKnownAbi(String name) {
    final normalizedName = name.toLowerCase();
    return normalizedName.contains('arm64-v8a') ||
        normalizedName.contains('armeabi-v7a') ||
        normalizedName.contains('x86_64');
  }
}
