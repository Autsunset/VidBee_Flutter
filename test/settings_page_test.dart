import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vidbee_flutter/core/providers/appearance_provider.dart';
import 'package:vidbee_flutter/core/providers/service_providers.dart';
import 'package:vidbee_flutter/core/services/app_update_service.dart';
import 'package:vidbee_flutter/core/services/download_service.dart';
import 'package:vidbee_flutter/core/services/ytdlp_service.dart';
import 'package:vidbee_flutter/features/settings/settings_page.dart';
import 'package:vidbee_flutter/features/settings/update_settings_tiles.dart';
import 'package:vidbee_flutter/shared/i18n/app_localizations.dart';
import 'package:vidbee_flutter/shared/theme/app_theme.dart';

void main() {
  final english = AppLocalizations(const Locale('en'));
  late _FakeDownloadService downloads;
  late _FakeYtDlpService ytDlp;
  late _FakeAppUpdateService updates;
  late String downloadPath;

  setUp(() {
    downloadPath = '${Directory.systemTemp.path}/settings-downloads';
    SharedPreferences.setMockInitialValues({
      'download_path': downloadPath,
      'language': 'en',
      'max_concurrent_downloads': 2,
      'default_video_quality': '720p',
      'default_audio_quality': '5',
      'custom_ua': 'Original agent',
      'enable_notification': true,
    });
    PackageInfo.setMockInitialValues(
      appName: 'VidBee',
      packageName: 'test.vidbee',
      version: '1.2.3',
      buildNumber: '1',
      buildSignature: '',
    );
    downloads = _FakeDownloadService();
    ytDlp = _FakeYtDlpService();
  });

  Future<ProviderContainer> pumpSettings(WidgetTester tester) async {
    updates = _FakeAppUpdateService();
    tester.view.physicalSize = const Size(480, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [
        languageProvider.overrideWith((ref) => 'en'),
        downloadServiceProvider.overrideWithValue(downloads),
        ytDlpServiceProvider.overrideWithValue(ytDlp),
        appUpdateServiceProvider.overrideWithValue(updates),
      ],
    );
    addTearDown(container.dispose);
    await container.read(appThemeStyleProvider.notifier).ready;
    await container
        .read(appThemeStyleProvider.notifier)
        .setStyle(AppThemeStyle.classic);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, child) {
            final style = ref.watch(appThemeStyleProvider);
            return MaterialApp(
              locale: Locale(ref.watch(languageProvider)),
              themeMode: ref.watch(themeModeProvider),
              theme: AppTheme.build(brightness: Brightness.light, style: style),
              darkTheme: AppTheme.build(
                brightness: Brightness.dark,
                style: style,
              ),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: const Scaffold(body: SettingsPage()),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> revealTile(
    WidgetTester tester,
    Finder tile, {
    double scrollDelta = 300,
  }) async {
    final scrollable = find.descendant(
      of: find.byType(SettingsPage),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(tile, scrollDelta, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(tile.hitTestable(), findsOneWidget);
  }

  Future<void> tapTile(WidgetTester tester, Finder tile) async {
    await revealTile(tester, tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  Finder tileWith(String label) => find.widgetWithText(ListTile, label);
  Finder inDialog(String label) =>
      find.descendant(of: find.byType(AlertDialog), matching: find.text(label));

  testWidgets(
    'download and format choices persist their own confirmed values',
    (tester) async {
      await pumpSettings(tester);
      final prefs = await SharedPreferences.getInstance();
      expect(find.text(downloadPath), findsOneWidget);
      expect(find.text('HD (720p)'), findsOneWidget);

      await tapTile(tester, tileWith(english.concurrentDownloads));
      await tester.tap(inDialog('4'));
      await tester.pump();
      await tester.tap(inDialog(english.ok));
      await tester.pumpAndSettle();
      expect(prefs.getInt('max_concurrent_downloads'), 4);
      expect(downloads.concurrency, [4]);

      await tapTile(tester, tileWith(english.videoQuality));
      await tester.tap(inDialog('FHD (1080p)'));
      await tester.pump();
      await tester.tap(inDialog(english.cancel));
      await tester.pumpAndSettle();
      expect(find.text('HD (720p)'), findsOneWidget);

      final notificationSwitch = find.widgetWithText(
        SwitchListTile,
        english.enableNotification,
      );
      await revealTile(tester, notificationSwitch, scrollDelta: -300);
      await tester.tap(notificationSwitch);
      await tester.pumpAndSettle();
      expect(downloads.notifications, [false]);
      expect(prefs.getBool('enable_notification'), isFalse);
      expect(prefs.getString('default_video_quality'), '720p');

      await tapTile(tester, tileWith(english.audioQuality));
      final bestAudio = inDialog('0 (${english.best} (320Kbps))');
      await tester.ensureVisible(bestAudio);
      await tester.pump();
      await tester.tap(bestAudio);
      await tester.pump();
      await tester.tap(inDialog(english.ok));
      await tester.pumpAndSettle();
      expect(prefs.getString('default_audio_quality'), '0');
      expect(prefs.getString('custom_ua'), 'Original agent');
    },
  );

  testWidgets('language previews live and language and theme save on confirm', (
    tester,
  ) async {
    final container = await pumpSettings(tester);
    final prefs = await SharedPreferences.getInstance();
    await tapTile(tester, tileWith(english.language));
    await tester.tap(inDialog('日本語'));
    await tester.pumpAndSettle();
    expect(container.read(languageProvider), 'ja');
    expect(prefs.getString('language'), 'en');
    await tester.tap(inDialog(english.ok));
    await tester.pumpAndSettle();
    expect(prefs.getString('language'), 'ja');
    expect(find.text('日本語'), findsOneWidget);

    final japanese = AppLocalizations(const Locale('ja'));
    await tapTile(tester, tileWith(japanese.themeMode));
    await tester.tap(inDialog(japanese.darkMode));
    await tester.pump();
    expect(container.read(themeModeProvider), ThemeMode.system);
    await tester.tap(inDialog(japanese.ok));
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(prefs.getString('theme_mode'), 'dark');
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom user agent saves, reopens and restores the default', (
    tester,
  ) async {
    await pumpSettings(tester);
    final agentTile = tileWith(english.customUA);
    await tapTile(tester, agentTile);
    expect(find.text('Original agent'), findsWidgets);
    await tester.enterText(find.byType(TextField), 'New agent');
    await tester.tap(inDialog(english.save));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('custom_ua'), 'New agent');
    expect(find.text('New agent'), findsOneWidget);
    await tapTile(tester, agentTile);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'New agent',
    );
    await tester.tap(inDialog(english.restoreDefault));
    await tester.pumpAndSettle();
    expect(prefs.getString('custom_ua'), '');
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual cookie entry persists through the settings page', (
    tester,
  ) async {
    await pumpSettings(tester);
    await tapTile(tester, tileWith(english.addOtherCookies));
    final inputs = find.byType(TextField);
    await tester.enterText(inputs.first, 'example.com');
    await tester.enterText(inputs.last, 'sample=value');
    await tester.tap(inDialog(english.save));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('cookie_example.com'), 'sample=value');
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'app update shows progress and retains update state across styles',
    (tester) async {
      final container = await pumpSettings(tester);
      final appUpdateTile = tileWith(english.checkForUpdates);
      await revealTile(tester, appUpdateTile);
      final ytDlpTile = find.byType(
        YtDlpUpdateSettingsTile,
        skipOffstage: false,
      );
      final settingsState = tester.state(find.byType(SettingsPage));
      final advancedGroup = find.byKey(
        const ValueKey('advanced'),
        skipOffstage: false,
      );
      final advancedState = tester.state(advancedGroup);
      final ytDlpState = tester.state(ytDlpTile);
      expect(ytDlp.versionReads, 1);
      expect(find.text('${english.currentVersion}: 1.2.3'), findsOneWidget);

      await tester.tap(appUpdateTile);
      await tester.pump();
      expect(find.text(english.checkingForUpdates), findsOneWidget);
      updates.release.complete(_FakeAppUpdateService.availableRelease);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(inDialog(english.downloadAndInstall));
      await tester.pump();
      expect(updates.progress, isNotNull);
      updates.progress!(1, 2);
      await tester.pump();
      expect(find.text('${english.updating} 50%'), findsOneWidget);

      await container
          .read(appThemeStyleProvider.notifier)
          .setStyle(AppThemeStyle.liquidGlass);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.state(advancedGroup), same(advancedState));
      expect(tester.state(ytDlpTile), same(ytDlpState));

      final apk = File('${Directory.systemTemp.path}/test-update.apk');
      updates.download.complete(apk);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(SettingsPage)), same(settingsState));
      expect(updates.installed, [apk.path]);
      expect(ytDlp.versionReads, 1);
      expect(tester.takeException(), isNull);
    },
  );
}

class _FakeDownloadService implements DownloadService {
  final concurrency = <int>[];
  final notifications = <bool>[];

  @override
  void setMaxConcurrentDownloads(int value) => concurrency.add(value);

  @override
  void setNotificationsEnabled(bool value) => notifications.add(value);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeYtDlpService implements YtDlpService {
  int versionReads = 0;

  @override
  Future<Map<String, String>> getVersionInfo() async {
    versionReads++;
    return {'yt-dlp': 'yt-dlp 2026.06.01'};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAppUpdateService implements AppUpdateService {
  static const availableRelease = AppReleaseInfo(
    currentVersion: '1.2.3',
    latestVersion: '1.3.0',
    releaseName: 'Test release',
    releaseUrl: '',
    isUpdateAvailable: true,
    asset: AppReleaseAsset(name: 'test.apk', downloadUrl: '', size: 2),
  );

  final release = Completer<AppReleaseInfo>();
  final download = Completer<File>();
  final installed = <String>[];
  void Function(int, int?)? progress;

  @override
  Future<AppReleaseInfo> checkForUpdate() => release.future;

  @override
  Future<File> downloadReleaseAsset(
    AppReleaseInfo release, {
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) {
    progress = onProgress;
    return download.future;
  }

  @override
  Future<void> installApk(String path) async {
    installed.add(path);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
