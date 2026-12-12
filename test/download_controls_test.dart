import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidbee_flutter/core/models/download_task.dart';
import 'package:vidbee_flutter/core/providers/appearance_provider.dart';
import 'package:vidbee_flutter/core/providers/service_providers.dart';
import 'package:vidbee_flutter/core/services/download_service.dart';
import 'package:vidbee_flutter/core/utils/event_bus.dart';
import 'package:vidbee_flutter/features/download/downloads_page.dart';
import 'package:vidbee_flutter/shared/i18n/app_localizations.dart';
import 'package:vidbee_flutter/shared/theme/app_theme.dart';

void main() {
  Future<void> showPage(
    WidgetTester tester,
    _Queue service,
    AppThemeStyle style,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [downloadServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          theme: AppTheme.build(brightness: Brightness.light, style: style),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: DownloadsPage(onAddUrl: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final style in AppThemeStyle.values) {
    testWidgets(
      '$style supports starting, pausing and resuming a restored queue',
      (tester) async {
        final service = _Queue();
        await showPage(tester, service, style);
        for (final label in ['Start queue', 'Pause', 'Resume', 'Cancel']) {
          await tester.ensureVisible(find.text(label));
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }
        expect(service.actions, ['start', 'pause', 'resume', 'cancel']);
        expect(find.byType(DownloadTaskCard), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'progress updates coalesce without rebuilding cards or reading the whole queue',
    (tester) async {
      final service = _Queue();
      await service.startQueue();
      await showPage(tester, service, AppThemeStyle.classic);
      final initialReads = service.reads;
      final originalCard = tester.widget<DownloadTaskCard>(
        find.byType(DownloadTaskCard),
      );
      for (final percent in [12.0, 16.0, 20.5]) {
        eventBus.fire(
          TaskUpdatedEvent(
            task: service.tasks.single.copyWith(
              progress: DownloadProgress(percent: percent),
            ),
            progressOnly: true,
          ),
        );
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 310));
      expect(find.text('20.5%'), findsOneWidget);
      expect(service.reads, initialReads);
      expect(
        tester.widget<DownloadTaskCard>(find.byType(DownloadTaskCard)),
        same(originalCard),
      );
    },
  );
}

class _Queue implements DownloadService {
  final actions = <String>[];
  int reads = 0;
  final tasks = [
    const DownloadTask(
      id: 'saved',
      title: 'Saved video',
      url: 'https://example.com/saved',
      type: DownloadType.video,
      status: DownloadStatus.pending,
      createdAt: 1,
    ),
  ];

  @override
  Future<void> initialize() async {}

  @override
  List<DownloadTask> getAllTasks() {
    reads++;
    return List.of(tasks);
  }

  @override
  Future<void> startQueue() async {
    actions.add('start');
    tasks[0] = tasks.first.copyWith(status: DownloadStatus.downloading);
  }

  @override
  Future<bool> pauseTask(String taskId) async {
    actions.add('pause');
    tasks[0] = tasks.first.copyWith(status: DownloadStatus.paused);
    return true;
  }

  @override
  Future<bool> resumeTask(String taskId) async {
    actions.add('resume');
    tasks[0] = tasks.first.copyWith(status: DownloadStatus.downloading);
    return true;
  }

  @override
  Future<bool> cancelTask(String taskId) async {
    actions.add('cancel');
    tasks.clear();
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
