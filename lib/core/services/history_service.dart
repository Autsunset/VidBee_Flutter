// 历史记录服务
import 'dart:async';
import '../database/download_history_dao.dart';
import '../models/download_task.dart';

abstract interface class HistoryPagination {
  bool get hasMoreHistory;
  Future<void> loadMoreHistory();
}

/// 历史记录服务类
class HistoryService {
  factory HistoryService(DownloadHistoryDao dao) = _PaginatedHistoryService;

  HistoryService._(this._downloadHistoryDao)
    : _paginatedDao = switch (_downloadHistoryDao) {
        final PaginatedDownloadHistoryDao dao => dao,
        _ => null,
      };

  static const _pageSize = 30;

  final DownloadHistoryDao _downloadHistoryDao;
  final PaginatedDownloadHistoryDao? _paginatedDao;

  final List<DownloadTask> _history = [];
  final StreamController<List<DownloadTask>> _historyController =
      StreamController.broadcast();
  bool _isInitialized = false;
  Future<void>? _initializationFuture;
  Future<void>? _loadMoreFuture;
  Future<void> _operations = Future<void>.value();
  DownloadHistoryCursor? _nextCursor;
  int _windowLimit = _pageSize;

  Stream<List<DownloadTask>> get historyStream => _historyController.stream;

  /// 初始化历史记录缓存
  Future<void> initialize() {
    if (_isInitialized) return Future<void>.value();
    final currentInitialization = _initializationFuture;
    if (currentInitialization != null) return currentInitialization;

    final initialization = _initialize();
    _initializationFuture = initialization;
    return initialization.whenComplete(() {
      if (identical(_initializationFuture, initialization)) {
        _initializationFuture = null;
      }
    });
  }

  Future<void> _initialize() async {
    try {
      final dao = _paginatedDao;
      if (dao == null) {
        _history.addAll(await _downloadHistoryDao.getAllDownloadHistory());
      } else {
        await _refreshWindow(dao);
      }
    } catch (_) {
      // 历史加载失败不应阻止应用启动/下载服务初始化。
      // 保留空列表，后续写入仍可走 insertOnConflictUpdate。
      _history.clear();
    }
    _isInitialized = true;
    _notifyHistoryUpdated();
  }

  Future<void> _refreshWindow(PaginatedDownloadHistoryDao dao) async {
    final page = await _readPage(dao, limit: _windowLimit);
    _history
      ..clear()
      ..addAll(page.tasks);
    _nextCursor = page.nextCursor;
  }

  Future<DownloadHistoryPage> _readPage(
    PaginatedDownloadHistoryDao dao, {
    required int limit,
    DownloadHistoryCursor? before,
  }) async {
    var page = await dao.getDownloadHistoryPage(limit: limit, before: before);
    while (page.tasks.isEmpty && page.nextCursor != null) {
      page = await dao.getDownloadHistoryPage(
        limit: limit,
        before: page.nextCursor,
      );
    }
    return page;
  }

  Future<void> _loadMoreHistory() async {
    await initialize();
    await _serialize(() async {
      final dao = _paginatedDao;
      final cursor = _nextCursor;
      if (dao == null || cursor == null) return;

      final page = await _readPage(dao, limit: _pageSize, before: cursor);
      _history.addAll(page.tasks);
      _windowLimit += _pageSize;
      _nextCursor = page.nextCursor;
      _notifyHistoryUpdated();
    });
  }

  Future<T> _serialize<T>(FutureOr<T> Function() action) {
    final operation = _operations.then((_) => action());
    _operations = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  /// 添加到历史记录
  Future<void> addToHistory(DownloadTask task) async {
    await initialize();

    await _serialize(() async {
      final historyTask = task.copyWith(
        completedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await _downloadHistoryDao.insertDownloadHistory(historyTask);

      final dao = _paginatedDao;
      if (dao == null) {
        _history.removeWhere((task) => task.id == historyTask.id);
        _history.insert(0, historyTask);
      } else {
        await _refreshWindow(dao);
      }
      _notifyHistoryUpdated();
    });
  }

  /// 获取已加载的历史记录
  List<DownloadTask> getHistory() {
    return List.from(_history);
  }

  Future<bool> hasHistory(String id) async {
    final dao = _paginatedDao;
    if (dao != null) {
      return _serialize(() => dao.hasDownloadHistory(id));
    }
    return _serialize(() async {
      final history = await _downloadHistoryDao.getAllDownloadHistory();
      return history.any((task) => task.id == id);
    });
  }

  /// 从历史记录中删除
  Future<void> removeFromHistory(String taskId) async {
    await initialize();

    await _serialize(() async {
      await _downloadHistoryDao.deleteDownloadHistoryById(taskId);
      final dao = _paginatedDao;
      if (dao == null) {
        _history.removeWhere((task) => task.id == taskId);
      } else {
        await _refreshWindow(dao);
      }
      _notifyHistoryUpdated();
    });
  }

  /// 更新某条历史记录的已保存文件路径/文件名（若该记录已存在）
  Future<bool> updateSavedFile(
    String taskId,
    String downloadPath,
    String savedFileName, {
    int? fileSize,
  }) async {
    await initialize();

    return _serialize(() async {
      final index = _history.indexWhere((task) => task.id == taskId);
      final updated = index == -1
          ? null
          : _history[index].copyWith(
              downloadPath: downloadPath,
              savedFileName: savedFileName,
              fileSize: fileSize != null && fileSize > 0 ? fileSize : null,
            );
      final dao = _paginatedDao;
      if (dao == null) {
        if (updated == null) return false;
        await _downloadHistoryDao.insertDownloadHistory(updated);
      } else {
        final saved = await dao.updateDownloadHistorySavedFile(
          taskId,
          downloadPath,
          savedFileName,
          fileSize: fileSize,
        );
        if (!saved) return false;
      }
      if (updated != null) {
        _history[index] = updated;
        _notifyHistoryUpdated();
      }
      return true;
    });
  }

  /// 清空历史记录
  Future<void> clearHistory() async {
    await initialize();

    await _serialize(() async {
      await _downloadHistoryDao.deleteAllDownloadHistory();
      _history.clear();
      _nextCursor = null;
      _windowLimit = _pageSize;
      _notifyHistoryUpdated();
    });
  }

  /// 通知历史记录更新
  void _notifyHistoryUpdated() {
    if (!_historyController.isClosed) {
      _historyController.add(List.from(_history));
    }
  }

  /// 清理资源
  void dispose() {
    _historyController.close();
  }
}

class _PaginatedHistoryService extends HistoryService
    implements HistoryPagination {
  _PaginatedHistoryService(super.dao) : super._();

  @override
  bool get hasMoreHistory => _nextCursor != null;

  @override
  Future<void> loadMoreHistory() =>
      _loadMoreFuture ??= _loadMoreHistory().whenComplete(() {
        _loadMoreFuture = null;
      });
}
