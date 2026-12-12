import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidbee_flutter/core/models/download_task.dart';
import 'package:vidbee_flutter/core/providers/appearance_provider.dart';
import 'package:vidbee_flutter/core/providers/service_providers.dart';
import 'package:vidbee_flutter/core/services/history_service.dart';
import 'package:vidbee_flutter/features/history/history_page.dart';
import 'package:vidbee_flutter/shared/i18n/app_localizations.dart';
import 'package:vidbee_flutter/shared/theme/app_theme.dart';

void main() {
  Future<void> pumpHistory(
    WidgetTester tester,
    HistoryService history,
    AppThemeStyle style,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [historyServiceProvider.overrideWithValue(history)],
        child: MaterialApp(
          theme: AppTheme.build(brightness: Brightness.light, style: style),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(body: HistoryPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final style in AppThemeStyle.values) {
    testWidgets('$style loads the next history page near the end', (
      tester,
    ) async {
      final history = _PaginatedHistoryFake();
      addTearDown(history.updates.close);
      await pumpHistory(tester, history, style);
      expect(history.loadCount, 0);

      final scrollable = find.byType(Scrollable);
      final oldest = find.text('Saved video 24');
      await tester.scrollUntilVisible(oldest, 300, scrollable: scrollable);
      await tester.pumpAndSettle();

      expect(oldest, findsOneWidget);
      expect(history.loadCount, 1);
      expect(history.hasMoreHistory, isFalse);
    });
  }

  testWidgets('a history override with the original methods still scrolls', (
    tester,
  ) async {
    final history = _HistoryFake(25);
    addTearDown(history.updates.close);
    await pumpHistory(tester, history, AppThemeStyle.liquidGlass);
    final oldest = find.text('Saved video 24');
    await tester.scrollUntilVisible(oldest, 300);
    expect(oldest, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _HistoryFake implements HistoryService {
  _HistoryFake(this.visibleCount);

  int visibleCount;
  final updates = StreamController<List<DownloadTask>>.broadcast();

  @override
  Future<void> initialize() async {}

  @override
  List<DownloadTask> getHistory() => List.generate(
    visibleCount,
    (index) => DownloadTask(
      id: 'video-$index',
      url: 'https://example.com/video/$index',
      title: 'Saved video $index',
      type: DownloadType.video,
      status: DownloadStatus.completed,
      createdAt: 1000 - index,
    ),
  );

  @override
  Stream<List<DownloadTask>> get historyStream => updates.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PaginatedHistoryFake extends _HistoryFake implements HistoryPagination {
  _PaginatedHistoryFake() : super(20);

  int loadCount = 0;

  @override
  bool get hasMoreHistory => visibleCount < 25;

  @override
  Future<void> loadMoreHistory() async {
    loadCount++;
    visibleCount = 25;
    updates.add(getHistory());
  }
}
