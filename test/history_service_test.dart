import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vidbee_flutter/core/database/app_database.dart';
import 'package:vidbee_flutter/core/database/download_history_dao.dart';
import 'package:vidbee_flutter/core/models/download_task.dart';
import 'package:vidbee_flutter/core/services/history_service.dart';

void main() {
  late FakeDownloadHistoryDao dao;
  late HistoryService service;

  setUp(() {
    dao = FakeDownloadHistoryDao();
    service = HistoryService(dao);
  });

  tearDown(() {
    service.dispose();
  });

  DownloadTask task(String id) {
    return DownloadTask(
      id: id,
      url: 'https://example.com/video/$id',
      title: 'Video $id',
      type: DownloadType.video,
      status: DownloadStatus.completed,
      createdAt: 1000,
    );
  }

  test('addToHistory persists task and broadcasts updated history', () async {
    final updates = <List<DownloadTask>>[];
    final subscription = service.historyStream.listen(updates.add);

    await service.initialize();
    await service.addToHistory(task('one'));
    await Future<void>.delayed(Duration.zero);

    final cachedHistory = service.getHistory();
    final persistedHistory = await dao.getAllDownloadHistory();

    expect(cachedHistory, hasLength(1));
    expect(cachedHistory.single.id, 'one');
    expect(persistedHistory, hasLength(1));
    expect(persistedHistory.single.id, 'one');
    expect(updates.last.single.id, 'one');

    await subscription.cancel();
  });

  test('removeFromHistory deletes task from cache and database', () async {
    await service.addToHistory(task('one'));
    await service.addToHistory(task('two'));

    await service.removeFromHistory('one');

    final cachedHistory = service.getHistory();
    final persistedHistory = await dao.getAllDownloadHistory();

    expect(cachedHistory.map((task) => task.id), ['two']);
    expect(persistedHistory.map((task) => task.id), ['two']);
  });

  test('clearHistory deletes all cached and persisted tasks', () async {
    await service.addToHistory(task('one'));
    await service.addToHistory(task('two'));

    await service.clearHistory();

    expect(service.getHistory(), isEmpty);
    expect(await dao.getAllDownloadHistory(), isEmpty);
  });

  test('updateSavedFile persists download path and file name', () async {
    await service.addToHistory(task('one'));

    await service.updateSavedFile(
      'one',
      '/storage/emulated/0/Download/VidBee_Clip.mp4',
      'VidBee_Clip.mp4',
      fileSize: 12345,
    );

    final cached = service.getHistory().single;
    final persisted = (await dao.getAllDownloadHistory()).single;

    expect(cached.savedFileName, 'VidBee_Clip.mp4');
    expect(cached.downloadPath, '/storage/emulated/0/Download/VidBee_Clip.mp4');
    expect(cached.fileSize, 12345);
    expect(persisted.savedFileName, 'VidBee_Clip.mp4');
    expect(persisted.fileSize, 12345);
  });

  test('addToHistory always stamps a positive completedAt', () async {
    final before = DateTime.now().millisecondsSinceEpoch;
    await service.addToHistory(task('one'));
    final after = DateTime.now().millisecondsSinceEpoch;

    final saved = service.getHistory().single;
    expect(saved.completedAt, isNotNull);
    expect(saved.completedAt!, greaterThan(0));
    expect(saved.completedAt!, greaterThanOrEqualTo(before));
    expect(saved.completedAt!, lessThanOrEqualTo(after));
  });

  test('updateSavedFile is a no-op for unknown task id', () async {
    await service.addToHistory(task('one'));

    await service.updateSavedFile('missing', '/path/file.mp4', 'file.mp4');

    expect(service.getHistory().single.savedFileName, isNull);
  });

  test('concurrent initialize calls share one database read', () async {
    final gate = Completer<void>();
    dao.readGate = gate;

    final first = service.initialize();
    final second = service.initialize();
    await Future<void>.delayed(Duration.zero);

    expect(dao.readCount, 1);
    gate.complete();
    await Future.wait([first, second]);
    expect(dao.readCount, 1);
  });

  test('hasHistory also works with a DAO using the original methods', () async {
    await service.initialize();
    await dao.insertDownloadHistory(task('stored'));
    expect(await service.hasHistory('stored'), isTrue);
    await dao.deleteDownloadHistoryById('stored');
    expect(await service.hasHistory('stored'), isFalse);
  });

  test('SQLite history loads one page and finds tasks outside it', () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final sqliteDao = DownloadHistoryDao(database);
    final sqliteService = HistoryService(sqliteDao);
    addTearDown(() async {
      sqliteService.dispose();
      await database.close();
    });
    for (var index = 0; index < 65; index++) {
      final id = 'video-${index.toString().padLeft(2, '0')}';
      await sqliteDao.insertDownloadHistory(task(id));
    }

    final pagination = sqliteService as HistoryPagination;
    await sqliteService.initialize();
    expect(sqliteService.getHistory(), hasLength(30));
    expect(sqliteService.getHistory().last.id, 'video-35');
    expect(pagination.hasMoreHistory, isTrue);
    expect(await sqliteService.hasHistory('video-00'), isTrue);
    expect(await sqliteService.hasHistory('missing'), isFalse);
    expect(
      await sqliteService.updateSavedFile(
        'video-00',
        '/downloads/old.mp4',
        'old.mp4',
      ),
      isTrue,
    );
    expect(sqliteService.getHistory(), hasLength(30));

    await Future.wait([
      pagination.loadMoreHistory(),
      pagination.loadMoreHistory(),
    ]);
    expect(sqliteService.getHistory(), hasLength(60));
    expect(sqliteService.getHistory().last.id, 'video-05');
    await pagination.loadMoreHistory();
    final loaded = sqliteService.getHistory();
    expect(loaded.map((task) => task.id).toSet(), hasLength(65));
    expect(loaded.last.savedFileName, 'old.mp4');
    expect(pagination.hasMoreHistory, isFalse);
  });

  test(
    'SQLite paging stays consistent after inserting, deleting and clearing',
    () async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      final sqliteDao = DownloadHistoryDao(database);
      final sqliteService = HistoryService(sqliteDao);
      addTearDown(() async {
        sqliteService.dispose();
        await database.close();
      });
      for (var index = 0; index < 32; index++) {
        final id = 'video-${index.toString().padLeft(2, '0')}';
        await sqliteDao.insertDownloadHistory(task(id));
      }

      final pagination = sqliteService as HistoryPagination;
      await sqliteService.initialize();
      await sqliteService.addToHistory(
        task('newest').copyWith(createdAt: 2000),
      );
      await sqliteService.addToHistory(task('oldest').copyWith(createdAt: 500));
      await sqliteService.removeFromHistory('video-30');
      expect(sqliteService.getHistory().first.id, 'newest');
      expect(sqliteService.getHistory().last.id, 'video-02');
      expect(await sqliteService.hasHistory('video-30'), isFalse);
      expect(await sqliteService.hasHistory('oldest'), isTrue);

      await pagination.loadMoreHistory();
      expect(
        sqliteService.getHistory().map((task) => task.id),
        (await sqliteDao.getAllDownloadHistory()).map((task) => task.id),
      );
      await sqliteService.clearHistory();
      await pagination.loadMoreHistory();
      expect(sqliteService.getHistory(), isEmpty);
      expect(pagination.hasMoreHistory, isFalse);
      expect(await sqliteService.hasHistory('oldest'), isFalse);

      await sqliteService.addToHistory(task('fresh'));
      expect(sqliteService.getHistory().single.id, 'fresh');
    },
  );
}

class FakeDownloadHistoryDao implements DownloadHistoryDao {
  final Map<String, DownloadTask> _history = {};
  Completer<void>? readGate;
  int readCount = 0;

  @override
  Future<int> insertDownloadHistory(DownloadTask task) async {
    _history[task.id] = task;
    return 1;
  }

  @override
  Future<List<DownloadTask>> getAllDownloadHistory() async {
    readCount++;
    await readGate?.future;
    return _history.values.toList().reversed.toList();
  }

  @override
  Future<int> deleteDownloadHistoryById(String id) async {
    return _history.remove(id) == null ? 0 : 1;
  }

  @override
  Future<int> deleteAllDownloadHistory() async {
    final count = _history.length;
    _history.clear();
    return count;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
