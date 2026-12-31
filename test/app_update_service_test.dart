import 'dart:io';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vidbee_flutter/core/services/app_update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('AppUpdateService', () {
    test('manual source is persisted and never uses the other route', () async {
      SharedPreferences.setMockInitialValues({});
      const url = 'https://github.com/release.apk';
      await UpdateSource.mirror.save();
      expect((await UpdateSource.load()).urls(url), [
        'https://gh-proxy.com/$url',
      ]);
      await UpdateSource.github.save();
      expect((await UpdateSource.load()).urls(url), [url]);
    });

    test(
      'auto retries direct after a faster mirror delivers a corrupt APK',
      () async {
        SharedPreferences.setMockInitialValues({});
        final directory = await Directory.systemTemp.createTemp('update');
        addTearDown(() => directory.delete(recursive: true));
        final original = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _LogDirectory(directory.path);
        addTearDown(() => PathProviderPlatform.instance = original);
        final attempts = <String>[];
        final service = AppUpdateService(
          temporaryDirectoryProvider: () async => directory,
          client: _StreamClient((request) async {
            final host = request.url.host;
            if (request.headers.containsKey('Range')) {
              if (host == 'github.com') {
                await Future<void>.delayed(const Duration(milliseconds: 50));
              }
              return http.StreamedResponse(
                Stream.value([80, 75, ...List.filled(32766, 0)]),
                206,
              );
            }
            attempts.add(host);
            return http.StreamedResponse(
              Stream.value(host == 'github.com' ? [97, 98, 99] : [0, 0, 0]),
              200,
            );
          }),
        );
        addTearDown(service.dispose);
        final file = await service.downloadReleaseAsset(
          const AppReleaseInfo(
            currentVersion: '1',
            latestVersion: '2',
            releaseName: '2',
            releaseUrl: '',
            isUpdateAvailable: true,
            asset: AppReleaseAsset(
              name: 'app.apk',
              downloadUrl: 'https://github.com/release.apk',
              size: 3,
              digest:
                  'sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
            ),
          ),
        );
        expect(attempts, ['gh-proxy.com', 'github.com']);
        expect(await file.readAsString(), 'abc');
      },
    );

    test('compares release versions without tag prefixes', () {
      expect(AppUpdateService.isNewerVersion('v1.0.13', '1.0.12'), isTrue);
      expect(AppUpdateService.isNewerVersion('v1.0.12', '1.0.12'), isFalse);
      expect(AppUpdateService.isNewerVersion('v1.0.12+13', '1.0.12'), isFalse);
    });

    test('selects APK asset matching supported ABI', () {
      final assets = [
        AppReleaseAsset(
          name: 'app-armeabi-v7a-release.apk',
          downloadUrl: 'https://example.com/armeabi.apk',
          size: 10,
        ),
        AppReleaseAsset(
          name: 'app-arm64-v8a-release.apk',
          downloadUrl: 'https://example.com/arm64.apk',
          size: 20,
        ),
      ];

      final asset = AppUpdateService.selectBestApkAsset(assets, ['arm64-v8a']);

      expect(asset?.name, 'app-arm64-v8a-release.apk');
    });

    test('falls back to universal APK asset', () {
      final assets = [
        AppReleaseAsset(
          name: 'app-release.apk',
          downloadUrl: 'https://example.com/universal.apk',
          size: 30,
        ),
      ];

      final asset = AppUpdateService.selectBestApkAsset(assets, ['arm64-v8a']);

      expect(asset?.name, 'app-release.apk');
    });

    test('rejects a truncated APK and removes the partial file', () async {
      final temporaryDirectory = await Directory.systemTemp.createTemp(
        'vidbee_update_test_',
      );
      final client = _StreamClient(
        (_) async => http.StreamedResponse(
          Stream.value(<int>[1, 2, 3]),
          HttpStatus.ok,
          contentLength: 5,
        ),
      );
      final service = AppUpdateService(
        client: client,
        temporaryDirectoryProvider: () async => temporaryDirectory,
      );
      const asset = AppReleaseAsset(
        name: 'app-release.apk',
        downloadUrl: 'https://example.com/app-release.apk',
        size: 5,
      );
      const release = AppReleaseInfo(
        currentVersion: '1.0.0',
        latestVersion: '1.0.1',
        releaseName: '1.0.1',
        releaseUrl: 'https://example.com/release',
        isUpdateAvailable: true,
        asset: asset,
      );
      final partialFile = File('${temporaryDirectory.path}/${asset.name}');

      try {
        await expectLater(
          service.downloadReleaseAsset(release),
          throwsA(
            isA<HttpException>().having(
              (error) => error.message,
              'message',
              contains('received 3 of 5 bytes'),
            ),
          ),
        );
        expect(await partialFile.exists(), isFalse);
      } finally {
        service.dispose();
        if (await temporaryDirectory.exists()) {
          await temporaryDirectory.delete(recursive: true);
        }
      }
    });
  });
}

class _StreamClient extends http.BaseClient {
  _StreamClient(this._send);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) _send;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _send(request);
}

class _LogDirectory extends PathProviderPlatform {
  _LogDirectory(this.path);
  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}
