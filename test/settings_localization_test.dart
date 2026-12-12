import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vidbee_flutter/core/utils/app_logger.dart';
import 'package:vidbee_flutter/core/utils/permission_helper.dart';
import 'package:vidbee_flutter/features/settings/bilibili_login_page.dart';
import 'package:vidbee_flutter/features/settings/logs_page.dart';
import 'package:vidbee_flutter/shared/i18n/app_localizations.dart';

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
      '${locale.languageCode} permission actions use the app locale',
      (tester) async {
        var granted = false;
        var denied = false;
        final loc = AppLocalizations(locale);
        await tester.pumpWidget(
          _localizedApp(
            locale,
            Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => PermissionHelper.showPermissionDialog(
                    context,
                    title: loc.needStoragePermission,
                    message: loc.storagePermissionMessage,
                    onGranted: () => granted = true,
                    onDenied: () => denied = true,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text(loc.needStoragePermission), findsOneWidget);
        await tester.tap(find.text(loc.cancel));
        await tester.pumpAndSettle();
        expect(denied, isTrue);
        expect(granted, isFalse);

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(loc.permissionOpenSettings));
        await tester.pumpAndSettle();
        expect(granted, isTrue);
      },
    );
  }

  testWidgets('logs controls and empty range use Korean', (tester) async {
    const locale = Locale('ko');
    final loc = AppLocalizations(locale);
    await tester.runAsync(() async {
      final directory = await _createFixtureDirectory();
      addTearDown(() async {
        await AppLogger.resetForTesting();
        await directory.delete(recursive: true);
      });
      await AppLogger.resetForTesting(logDirectoryPath: directory.path);
      await AppLogger.initialize();
      await for (final entry in directory.list()) {
        await entry.delete();
      }
      await tester.pumpWidget(_localizedApp(locale, const LogsPage()));
      await _waitForWidget(tester, find.text(loc.logsEmptyRange));
    });

    expect(find.text(loc.logs), findsOneWidget);
    expect(find.text(loc.logsStartTime), findsOneWidget);
    expect(find.text(loc.logsEndTime), findsOneWidget);
    expect(find.byTooltip(loc.refresh), findsOneWidget);
    expect(find.text(loc.copy), findsOneWidget);
    expect(find.text(loc.logsExportFile), findsOneWidget);
    expect(find.text(loc.logsEmptyRange), findsOneWidget);
  });

  testWidgets('Bilibili saved state uses Japanese without opening WebView', (
    tester,
  ) async {
    const locale = Locale('ja');
    final loc = AppLocalizations(locale);
    await tester.runAsync(() async {
      final directory = await _createFixtureDirectory();
      addTearDown(() => directory.delete(recursive: true));
      final marker = await File('${directory.path}/marker.txt').create();
      SharedPreferences.setMockInitialValues({
        'cookie_bilibili.com': 'fixture-only',
        'cookie_file_path': marker.path,
      });
      await tester.pumpWidget(_localizedApp(locale, const BilibiliLoginPage()));
      expect(find.text(loc.loginCheckingStatus), findsOneWidget);
      await _waitForWidget(tester, find.text(loc.bilibiliSignedIn));
    });

    expect(
      find.text(loc.loginSiteTitle.replaceAll('{site}', 'Bilibili')),
      findsOneWidget,
    );
    expect(find.text(loc.bilibiliSavedCookieHint), findsOneWidget);
    expect(find.text(loc.loginAgain), findsOneWidget);
    expect(find.text(loc.ok), findsOneWidget);
  });
}

Widget _localizedApp(Locale locale, Widget home) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: home,
);

Future<Directory> _createFixtureDirectory() =>
    Directory.systemTemp.createTemp('settings_i18n_');

Future<void> _waitForWidget(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 20 && finder.evaluate().isEmpty; attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
  expect(finder, findsOneWidget);
}
