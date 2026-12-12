import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vidbee_flutter/core/models/models.dart';
import 'package:vidbee_flutter/core/providers/service_providers.dart';
import 'package:vidbee_flutter/core/services/services.dart';
import 'package:vidbee_flutter/features/download/add_url_dialog.dart';
import 'package:vidbee_flutter/shared/i18n/app_localizations.dart';

const _urlA = 'https://example.com/a';
const _urlB = 'https://example.com/b';
const _bilibiliUrl = 'https://www.bilibili.com/video/BV1234567890';
const _video1080 = VideoFormat(formatId: '1080', ext: 'mp4', height: 1080);
const _video720 = VideoFormat(formatId: '720', ext: 'mp4', height: 720);
const _audioHigh = VideoFormat(formatId: '160', ext: 'm4a', tbr: 160);
const _audioLow = VideoFormat(formatId: '64', ext: 'm4a', tbr: 64);

void main() {
  late _FakeExtractor extractor;
  late _FakeDownloads downloads;

  setUp(() {
    extractor = _FakeExtractor();
    downloads = _FakeDownloads();
    SharedPreferences.setMockInitialValues({'default_video_quality': '720p'});
  });

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openDialog(WidgetTester tester, String url) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ytDlpServiceProvider.overrideWithValue(extractor),
          downloadServiceProvider.overrideWithValue(downloads),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => AddUrlDialog(initialUrl: url),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('Open'));
  }

  final parse = find.widgetWithText(FilledButton, 'Parse');
  final download = find.widgetWithText(FilledButton, 'Download');
  final urlField = find.byType(TextField);
  final audioOnly = find.byType(SwitchListTile);
  final video1080Chip = find.widgetWithText(FilterChip, '1080p • MP4');
  final video720Chip = find.widgetWithText(FilterChip, '720p • MP4');
  final audioHighChip = find.widgetWithText(FilterChip, '160k • M4A');
  final audioLowChip = find.widgetWithText(FilterChip, '64k • M4A');

  testWidgets('replacing a parsed URL requires parsing the new link', (
    tester,
  ) async {
    await openDialog(tester, _urlA);
    await tap(tester, parse);
    expect(find.text('Video A'), findsOneWidget);

    await tester.enterText(urlField, _urlB);
    await tester.pumpAndSettle();
    expect(download, findsNothing);
    expect(find.text('Video A'), findsNothing);
    expect(find.byType(FilterChip), findsNothing);
    expect(downloads.tasks, isEmpty);

    await tap(tester, parse);
    expect(extractor.requests, [_urlA, _urlB]);
    expect(find.text('Video B'), findsOneWidget);
    await tap(tester, download);
    final task = downloads.tasks.single;
    expect(task.url, _urlB);
    expect(task.title, 'Video B');
    expect(task.selectedFormat, _video1080);
  });

  testWidgets('blank input never submits an empty URL', (tester) async {
    await openDialog(tester, ' ');
    await tap(tester, parse);
    expect(extractor.requests, isEmpty);
    expect(download, findsNothing);
    expect(downloads.tasks, isEmpty);

    await tester.enterText(urlField, _urlA);
    await tap(tester, parse);
    await tester.enterText(urlField, ' ');
    await tester.pumpAndSettle();
    await tap(tester, download);
    expect(downloads.tasks.single.url, _urlA);
  });

  testWidgets('repeated submit taps enqueue only one download', (tester) async {
    await openDialog(tester, _urlA);
    await tap(tester, parse);
    final submit = tester.widget<FilledButton>(download).onPressed!;
    submit();
    submit();
    await tester.pumpAndSettle();
    expect(downloads.tasks, hasLength(1));
    expect(find.byType(AddUrlDialog), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('mode changes pick audio and restore the default video quality', (
    tester,
  ) async {
    await openDialog(tester, _urlA);
    await tap(tester, parse);
    expect(tester.widget<FilterChip>(video720Chip).selected, isTrue);
    await tap(tester, video1080Chip);
    expect(tester.widget<FilterChip>(video1080Chip).selected, isTrue);

    await tap(tester, audioOnly);
    expect(tester.widget<FilterChip>(audioHighChip).selected, isTrue);
    await tap(tester, audioOnly);
    expect(tester.widget<FilterChip>(video720Chip).selected, isTrue);
    await tap(tester, download);
    final task = downloads.tasks.single;
    expect(task.type, DownloadType.video);
    expect(task.selectedFormat, _video720);
  });

  testWidgets('Bilibili defaults skip disabled video and audio chips', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'default_video_quality': '1080p'});
    await openDialog(tester, _bilibiliUrl);
    await tap(tester, parse);
    final highVideo = tester.widget<FilterChip>(video1080Chip);
    expect(highVideo.onSelected, isNull);
    expect(highVideo.selected, isFalse);
    expect(tester.widget<FilterChip>(video720Chip).selected, isTrue);

    await tap(tester, audioOnly);
    final highAudio = tester.widget<FilterChip>(audioHighChip);
    expect(highAudio.onSelected, isNull);
    expect(highAudio.selected, isFalse);
    expect(tester.widget<FilterChip>(audioLowChip).selected, isTrue);
    await tap(tester, download);
    final task = downloads.tasks.single;
    expect(task.type, DownloadType.audio);
    expect(task.selectedFormat, _audioLow);
  });

  testWidgets('switching to a mode without format chips clears the selection', (
    tester,
  ) async {
    await openDialog(tester, _urlB);
    await tap(tester, parse);
    expect(tester.widget<FilterChip>(video1080Chip).selected, isTrue);

    await tap(tester, audioOnly);
    expect(find.byType(FilterChip), findsNothing);
    await tap(tester, download);
    final task = downloads.tasks.single;
    expect(task.type, DownloadType.audio);
    expect(task.selectedFormat, isNull);
  });
}

class _FakeExtractor implements YtDlpService {
  final requests = <String>[];

  @override
  Future<VideoInfo?> getVideoInfo(String url, {String? customUA}) async {
    requests.add(url);
    if (url == _urlB) {
      return const VideoInfo(
        id: 'b',
        title: 'Video B',
        webpageUrl: _urlB,
        formats: [_video1080],
      );
    }
    return VideoInfo(
      id: 'a',
      title: 'Video A',
      webpageUrl: url,
      formats: const [_video1080, _video720, _audioHigh, _audioLow],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDownloads implements DownloadService {
  final tasks = <DownloadTask>[];

  @override
  List<DownloadTask> getAllTasks() => List.of(tasks);

  @override
  Future<DownloadTask> addTask({
    required String url,
    DownloadType type = DownloadType.video,
    VideoFormat? selectedFormat,
    String? title,
    String? thumbnail,
    String? channel,
    String? duration,
    int? fileSize,
    String? downloadPath,
  }) async {
    final task = DownloadTask(
      id: 'download',
      url: url,
      type: type,
      title: title,
      status: DownloadStatus.pending,
      createdAt: 0,
      selectedFormat: selectedFormat,
    );
    tasks.add(task);
    return task;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
