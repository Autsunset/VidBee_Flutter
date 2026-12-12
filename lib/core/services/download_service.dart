// 下载服务
// 管理下载任务队列和状态

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../../shared/i18n/app_localizations.dart';
import '../models/download_task.dart';
import '../models/video_info.dart';
import 'background_download_service.dart';
import 'ytdlp_service.dart';
import 'history_service.dart';
import 'notification_service.dart';
import '../utils/app_logger.dart';
import '../utils/download_filename.dart';
import '../utils/event_bus.dart';

/// 下载服务类
class DownloadService {
  DownloadService({
    required YtDlpService ytDlpService,
    required HistoryService historyService,
    required NotificationService notificationService,
    BackgroundDownloadService? backgroundDownloadService,
    AppLocalizations Function()? messages,
    this.retryDelay = const Duration(seconds: 1),
  }) : _ytDlpService = ytDlpService,
       _messages = messages,
       _historyService = historyService,
       _notificationService = notificationService,
       _backgroundDownloadService =
           backgroundDownloadService ?? BackgroundDownloadService();

  final YtDlpService _ytDlpService;
  final HistoryService _historyService;
  final NotificationService _notificationService;
  final BackgroundDownloadService _backgroundDownloadService;
  final Uuid _uuid = const Uuid();
  final Duration retryDelay;
  final AppLocalizations Function()? _messages;
  AppLocalizations get _loc =>
      _messages?.call() ?? AppLocalizations(const Locale('zh'));

  final Queue<DownloadTask> _downloadQueue = ListQueue<DownloadTask>();
  final Map<String, DownloadTask> _activeTasks = {};
  final Map<String, DownloadTask> _pausedTasks = {};
  final Set<String> _inFlight = {};
  final Set<String> _nativeDownloads = {};
  final Map<String, DownloadStatus> _stopRequests = {};
  final Map<String, String> _networkFailures = {};
  final Map<String, Completer<void>> _retryDelays = {};
  final Map<String, DownloadTask> _awaitingOutput = {};
  final Map<String, DownloadTask> _pendingHistory = {};
  final Map<String, int> _lastNotifiedProgress = {};
  int _maxConcurrentDownloads = 3;
  bool _notificationsEnabled = true;

  static const String _prefMaxConcurrent = 'max_concurrent_downloads';
  static const String _prefNotificationsEnabled = 'enable_notification';
  static const String _prefIncompleteTasks = 'incomplete_download_tasks';

  StreamSubscription? _ytdlpProgressSubscription;
  StreamSubscription? _ytdlpStatusSubscription;
  StreamSubscription? _ytdlpErrorSubscription;
  StreamSubscription<void>? _backgroundTimeoutSubscription;
  bool _queuePaused = false;

  bool _isInitialized = false;
  Future<void>? _initializationFuture;
  Future<void>? _persistenceFuture;
  bool _persistenceRequested = false;
  final Map<String, Future<void>> _taskCompletions = {};

  /// 初始化下载服务
  ///
  /// 注意：这里**不**调用 `_ytDlpService.initialize()`。
  /// 该调用会触发 youtubedl-android 的 native 库初始化——解压随包的
  /// ffmpeg / aria2c / python 二进制（合计约 50MB）到设备存储。
  /// 在部分机型上这一步会发生 native 层崩溃（SIGSEGV，无法被 Dart
  /// 的 try/catch 拦截），表现为「打开即闪退」。
  /// 因此把 native 初始化推迟到真正需要时（首次解析 URL / 下载），
  /// 由 `YtDlpService.getVideoInfo`/`startDownload`/`getVersionInfo`
  /// 内部的懒加载触发，保证应用启动流程不再触碰 native 库。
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
    await _loadPreferences();
    await _historyService.initialize();
    await _restoreIncompleteTasks();
    _queuePaused = _downloadQueue.isNotEmpty;
    _setupYtDlpEventListeners();
    _backgroundTimeoutSubscription = _backgroundDownloadService.timeouts.listen(
      (_) => unawaited(_onBackgroundTimeout()),
    );
    _isInitialized = true;
    // 不在启动时调用 _processQueue()：它会启动恢复出的 pending 任务，
    // 进而触发 native 初始化。若存在遗留 pending 任务且 native 初始化在该机型
    // 上崩溃，会形成「每次启动都恢复→启动任务→native 崩溃」的死循环。
  }

  /// 从 SharedPreferences 读取下载相关设置
  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final maxConcurrent = prefs.getInt(_prefMaxConcurrent);
    if (maxConcurrent != null && maxConcurrent > 0) {
      _maxConcurrentDownloads = maxConcurrent;
    }
    _notificationsEnabled = prefs.getBool(_prefNotificationsEnabled) ?? true;
  }

  /// 更新最大并发下载数（设置变更时由设置页调用，立即生效）
  void setMaxConcurrentDownloads(int value) {
    if (value <= 0) return;
    _maxConcurrentDownloads = value;
    if (_isInitialized) unawaited(_processQueue());
  }

  /// 更新通知开关（设置变更时由设置页调用）
  void setNotificationsEnabled(bool value) {
    if (_notificationsEnabled == value) return;
    _notificationsEnabled = value;
    if (!value) {
      // 关闭开关时立即移除已有常驻进度通知，而不只是停止后续刷新。
      for (final taskId in _activeTasks.keys.followedBy(_awaitingOutput.keys)) {
        unawaited(_cancelNotification(taskId));
      }
      _lastNotifiedProgress.clear();
    }
  }

  /// 设置 yt-dlp 事件监听器（直接来自 YtDlpService）
  void _setupYtDlpEventListeners() {
    // 监听下载状态变化
    _ytdlpStatusSubscription = eventBus.on<DownloadStatusChangedEvent>().listen(
      (event) {
        final task =
            _activeTasks[event.taskId] ?? _awaitingOutput[event.taskId];
        if (task == null || task.status == DownloadStatus.retrying) return;
        if (event.status == DownloadStatus.cancelled ||
            event.status == DownloadStatus.error) {
          unawaited(_stopOrFinish(task, event.status));
          return;
        }
        if (_awaitingOutput.containsKey(task.id)) return;

        if (event.status == DownloadStatus.completed) {
          _activeTasks.remove(task.id);
          final processing = task.copyWith(status: DownloadStatus.processing);
          _awaitingOutput[task.id] = processing;
          _notifyTaskUpdate(processing);
          unawaited(_processQueue());
          return;
        }

        final updatedTask = task.copyWith(status: event.status);
        _activeTasks[event.taskId] = updatedTask;
        _notifyTaskUpdate(updatedTask);
        unawaited(_persistIncompleteTasks());
      },
    );

    // 监听下载错误
    _ytdlpErrorSubscription = eventBus.on<DownloadErrorEvent>().listen((event) {
      final task = _activeTasks[event.taskId] ?? _awaitingOutput[event.taskId];
      if (task != null && task.status != DownloadStatus.retrying) {
        if (_nativeDownloads.contains(task.id) &&
            !_stopRequests.containsKey(task.id) &&
            _isNetworkFailure(event.error)) {
          _networkFailures[task.id] = event.error;
          return;
        }
        unawaited(
          _stopOrFinish(task, DownloadStatus.error, error: event.error),
        );
      }
    });

    // 监听下载进度
    _ytdlpProgressSubscription = eventBus.on<DownloadProgressEvent>().listen((
      event,
    ) {
      final task = _activeTasks[event.taskId];
      if (task != null &&
          task.status == DownloadStatus.downloading &&
          event.progress.isFinite) {
        final progress = DownloadProgress(
          percent: event.progress.clamp(0.0, 100.0),
          eta: event.eta > 0 ? '${event.eta}s' : null,
        );
        final updatedTask = task.copyWith(progress: progress);
        _activeTasks[event.taskId] = updatedTask;
        eventBus.fire(TaskUpdatedEvent(task: updatedTask, progressOnly: true));

        // 更新下载进度通知
        final notificationProgress = event.progress.clamp(0, 100).toInt();
        if (_notificationsEnabled &&
            _lastNotifiedProgress[task.id] != notificationProgress) {
          // extractor 可能在同一整数百分比内回调数十次；通知栏无需同频刷新。
          _lastNotifiedProgress[task.id] = notificationProgress;
          unawaited(
            _showDownloadProgressNotification(
              task,
              notificationProgress,
              progress,
            ),
          );
        }
      }
    });
  }

  Future<void> _showDownloadProgressNotification(
    DownloadTask task,
    int progress,
    DownloadProgress details,
  ) async {
    try {
      await _notificationService.showDownloadProgress(
        taskId: task.id,
        title: task.title ?? _loc.downloadInProgress,
        progress: progress,
        speed: details.currentSpeed,
        eta: details.eta,
      );
    } catch (e, stackTrace) {
      AppLogger.error('更新下载进度通知失败', e, stackTrace);
    }
  }

  Future<void> _showDownloadCompleteNotification(DownloadTask task) async {
    try {
      await _notificationService.showDownloadComplete(
        taskId: task.id,
        title: task.title ?? _loc.video,
      );
    } catch (e, stackTrace) {
      AppLogger.error('显示下载完成通知失败', e, stackTrace);
    }
  }

  Future<void> _showDownloadErrorNotification(
    DownloadTask task,
    String error,
  ) async {
    try {
      await _notificationService.showDownloadError(
        taskId: task.id,
        title: task.title ?? _loc.video,
        error: error,
      );
    } catch (e, stackTrace) {
      AppLogger.error('显示下载失败通知失败', e, stackTrace);
    }
  }

  Future<void> _cancelNotification(String taskId) async {
    try {
      await _notificationService.cancelNotification(taskId);
    } catch (e, stackTrace) {
      AppLogger.error('取消下载通知失败', e, stackTrace);
    }
  }

  /// 通知任务更新
  void _notifyTaskUpdate(DownloadTask task) {
    eventBus.fire(TaskUpdatedEvent(task: task));
  }

  /// 任务完成处理
  Future<void> _onTaskComplete(DownloadTask task) {
    return _taskCompletions[task.id] ??= _finishTask(task).whenComplete(() {
      _taskCompletions.remove(task.id);
    });
  }

  Future<void> _finishTask(DownloadTask task) async {
    _activeTasks.remove(task.id);
    _awaitingOutput.remove(task.id);
    _pendingHistory[task.id] = task;
    _retryDelays.remove(task.id)?.complete();
    _lastNotifiedProgress.remove(task.id);
    _notifyTaskUpdate(task);

    if (task.status == DownloadStatus.cancelled) {
      unawaited(_cancelNotification(task.id));
    } else if (_notificationsEnabled) {
      if (task.status == DownloadStatus.completed) {
        unawaited(_showDownloadCompleteNotification(task));
      } else {
        unawaited(
          _showDownloadErrorNotification(
            task,
            task.error ?? _loc.downloadFailed,
          ),
        );
      }
    }

    try {
      await Future.wait([_processQueue(), _saveToHistory(task)]);
      _pendingHistory.remove(task.id);
      await _persistIncompleteTasks();
    } catch (error, stackTrace) {
      AppLogger.error('保存下载结果失败', error, stackTrace);
    }
  }

  /// 保存到历史记录
  Future<void> _saveToHistory(DownloadTask task) async {
    final fileSize = task.status == DownloadStatus.completed
        ? await _resolveFileSize(task.downloadPath, task.fileSize)
        : task.fileSize;
    await _historyService.addToHistory(task.copyWith(fileSize: fileSize));
  }

  /// 优先用落盘文件实测大小；失败再回退任务里已有的 filesize。
  Future<int?> _resolveFileSize(String? path, int? fallback) async {
    if (path != null && path.isNotEmpty && !isYtDlpTemplatePath(path)) {
      try {
        final file = File(path);
        if (await file.exists()) {
          final size = await file.length();
          if (size > 0) return size;
        }
      } catch (e) {
        AppLogger.debug('读取下载文件大小失败: $path, $e');
      }
    }
    return fallback;
  }

  /// 处理队列
  Future<void> _processQueue() {
    while (!_queuePaused &&
        _activeTasks.length < _maxConcurrentDownloads &&
        _downloadQueue.isNotEmpty) {
      final task = _downloadQueue
          .where((task) => !_inFlight.contains(task.id))
          .firstOrNull;
      if (task == null) break;
      _downloadQueue.remove(task);
      unawaited(_startTask(task));
    }
    return _persistIncompleteTasks();
  }

  /// 启动任务
  Future<void> _startTask(DownloadTask task) async {
    _inFlight.add(task.id);
    final updatedTask = task.copyWith(
      status: DownloadStatus.downloading,
      startedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _activeTasks[task.id] = updatedTask;
    _notifyTaskUpdate(updatedTask);

    try {
      // Acquire before native initialization or disk I/O. Notifications alone
      // do not keep Android downloads or ffmpeg running in the background.
      await _backgroundDownloadService.acquire(task.id);
      await _persistIncompleteTasks();
      // Cancellation can arrive while the foreground service is starting.
      if (!_activeTasks.containsKey(task.id)) return;
      final result = await _downloadWithRetries(updatedTask);
      final currentTask = _activeTasks[task.id] ?? _awaitingOutput[task.id];
      if (currentTask == null) return;
      if (_stopRequests.containsKey(task.id) && result == null) {
        await _stopOrFinish(currentTask, DownloadStatus.cancelled);
        return;
      }
      if (result == null ||
          result.trim().isEmpty ||
          isYtDlpTemplatePath(result)) {
        await _onTaskComplete(
          currentTask.copyWith(
            status: DownloadStatus.error,
            error: isYtDlpTemplatePath(result)
                ? _loc.downloadFilenameMissing
                : _loc.downloadOutputMissing,
          ),
        );
        return;
      }
      await _onTaskComplete(
        currentTask.copyWith(
          status: DownloadStatus.completed,
          downloadPath: result,
          savedFileName: fileNameFromPath(result),
        ),
      );
    } catch (e, stackTrace) {
      // 防御性处理：startDownload 抛出未预期异常时，避免任务卡在 downloading
      // 状态而长期占用并发槽位，导致整个队列停摆。
      AppLogger.error('下载任务执行异常', e, stackTrace);
      final currentTask = _activeTasks[task.id] ?? _awaitingOutput[task.id];
      if (currentTask != null) {
        final message = e.toString().trim();
        await _stopOrFinish(
          currentTask,
          DownloadStatus.error,
          error: message.isEmpty
              ? _loc.downloadFailed
              : '${_loc.downloadFailed}: $message',
        );
      }
    } finally {
      // A completed event can precede output resolution and media scanning.
      // Keep protection until the actual operation (including merging) returns.
      try {
        await _taskCompletions[task.id];
      } catch (e, stackTrace) {
        AppLogger.error('保存后台下载结果失败', e, stackTrace);
      }
      try {
        await _backgroundDownloadService.release(task.id);
      } catch (e, stackTrace) {
        AppLogger.error('停止后台下载服务失败', e, stackTrace);
      }
      _inFlight.remove(task.id);
      _networkFailures.remove(task.id);
      if (_downloadQueue.any((queued) => queued.id == task.id)) {
        await _processQueue();
      }
    }
  }

  static bool _isNetworkFailure(String message) => RegExp(
    r'timed? out|timeout|socketexception|connection (?:reset|refused|aborted)|'
    r'network is unreachable|failed host lookup|temporary failure in name resolution|'
    r'http error (?:408|429|500|502|503|504)\b',
    caseSensitive: false,
  ).hasMatch(message);

  Future<String?> _downloadWithRetries(DownloadTask task) async {
    for (var attempt = 0; ; attempt++) {
      String? output;
      String? failure;
      _nativeDownloads.add(task.id);
      try {
        output = await _ytDlpService.startDownload(task);
      } catch (error) {
        if (!_isNetworkFailure(error.toString())) rethrow;
        failure = error.toString();
      } finally {
        _nativeDownloads.remove(task.id);
      }
      final reported = _networkFailures.remove(task.id);
      failure ??= reported;
      final current = _activeTasks[task.id];
      if (output != null ||
          failure == null ||
          current == null ||
          _stopRequests.containsKey(task.id)) {
        return output;
      }
      if (attempt >= 2) throw DownloadEngineFailure(failure);

      final waiting = current.copyWith(status: DownloadStatus.retrying);
      _activeTasks[task.id] = waiting;
      _notifyTaskUpdate(waiting);
      final delay = Completer<void>();
      _retryDelays[task.id] = delay;
      final timer = Timer(retryDelay * (1 << attempt), delay.complete);
      await delay.future;
      timer.cancel();
      _retryDelays.remove(task.id);
      if (!_activeTasks.containsKey(task.id) || _queuePaused) return null;
      _activeTasks[task.id] = task;
      _notifyTaskUpdate(task);
    }
  }

  Future<void> _onBackgroundTimeout() async {
    // Android 15+ limits dataSync foreground time. Do not restart the queued
    // work from the background after the OS has exhausted that allowance.
    _queuePaused = true;
    final tasks = _activeTasks.values.toList();
    for (final task in tasks) {
      final failedTask = task.copyWith(
        status: DownloadStatus.error,
        error: _loc.downloadTimeout,
      );
      unawaited(_onTaskComplete(failedTask));
    }
    for (final task in tasks) {
      try {
        await _ytDlpService.cancelDownload(task.id);
      } catch (e, stackTrace) {
        AppLogger.error('后台下载超时后停止任务失败', e, stackTrace);
      }
    }
  }

  /// 添加下载任务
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
    await initialize();

    final task = DownloadTask(
      id: _uuid.v4(),
      url: url,
      type: type,
      status: DownloadStatus.pending,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      selectedFormat: selectedFormat,
      title: title,
      thumbnail: thumbnail,
      channel: channel,
      duration: duration != null ? int.tryParse(duration) : null,
      fileSize: fileSize,
      downloadPath: downloadPath,
    );

    _downloadQueue.add(task);
    _notifyTaskUpdate(task);
    await _persistIncompleteTasks();
    _queuePaused = false;
    await _processQueue();

    return task;
  }

  /// 基于已有任务创建一次新的下载尝试。
  Future<DownloadTask> retryTask(DownloadTask sourceTask) async {
    await initialize();

    final task = DownloadTask(
      id: _uuid.v4(),
      url: sourceTask.url,
      type: sourceTask.type,
      status: DownloadStatus.pending,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      selectedFormat: sourceTask.selectedFormat,
      title: sourceTask.title,
      thumbnail: sourceTask.thumbnail,
      channel: sourceTask.channel,
      uploader: sourceTask.uploader,
      duration: sourceTask.duration,
      fileSize: sourceTask.fileSize,
      downloadPath: _retryDownloadPath(sourceTask),
      playlistId: sourceTask.playlistId,
      playlistTitle: sourceTask.playlistTitle,
      playlistIndex: sourceTask.playlistIndex,
      playlistSize: sourceTask.playlistSize,
    );

    _downloadQueue.add(task);
    _notifyTaskUpdate(task);
    await _persistIncompleteTasks();
    _queuePaused = false;
    await _processQueue();

    return task;
  }

  String? _retryDownloadPath(DownloadTask task) {
    final path = task.downloadPath;
    final savedFileName = task.savedFileName;
    if (path == null || path.isEmpty || savedFileName == null) return path;

    final normalizedPath = path.replaceAll('\\', '/');
    if (!normalizedPath.endsWith('/$savedFileName')) return path;

    final separatorIndex = normalizedPath.lastIndexOf('/');
    if (separatorIndex <= 0) return path;
    return path.substring(0, separatorIndex);
  }

  Future<void> startQueue() async {
    await initialize();
    _queuePaused = false;
    await _processQueue();
  }

  Future<bool> resumeTask(String taskId) async {
    final paused = _pausedTasks.remove(taskId);
    if (paused == null) return false;
    final pending = paused.copyWith(status: DownloadStatus.pending);
    _downloadQueue.add(pending);
    _notifyTaskUpdate(pending);
    await startQueue();
    return true;
  }

  Future<bool> pauseTask(String taskId) =>
      _stopTask(taskId, DownloadStatus.paused);

  Future<bool> cancelTask(String taskId) =>
      _stopTask(taskId, DownloadStatus.cancelled);

  Future<bool> _stopTask(String taskId, DownloadStatus status) async {
    if (_stopRequests.containsKey(taskId)) return false;
    final queued = _downloadQueue
        .where((task) => task.id == taskId)
        .firstOrNull;
    final paused = _pausedTasks[taskId];
    if (queued != null || paused != null) {
      if (paused != null && status == DownloadStatus.paused) return false;
      if (queued != null) _downloadQueue.remove(queued);
      _pausedTasks.remove(taskId);
      final updated = (queued ?? paused!).copyWith(status: status);
      if (status == DownloadStatus.paused) _pausedTasks[taskId] = updated;
      _notifyTaskUpdate(updated);
      await _persistIncompleteTasks();
      return true;
    }

    if (!_activeTasks.containsKey(taskId)) return false;
    _stopRequests[taskId] = status;
    try {
      if (_nativeDownloads.contains(taskId) &&
          !await _ytDlpService.cancelDownload(taskId)) {
        return _pausedTasks.containsKey(taskId);
      }
      final current = _activeTasks[taskId];
      if (current != null) {
        await _stopOrFinish(current, status);
      } else {
        await _taskCompletions[taskId];
      }
      return true;
    } finally {
      _stopRequests.remove(taskId);
    }
  }

  Future<void> _stopOrFinish(
    DownloadTask task,
    DownloadStatus fallback, {
    String? error,
  }) async {
    final status = _stopRequests[task.id] ?? fallback;
    if (status != DownloadStatus.paused) {
      await _onTaskComplete(
        task.copyWith(
          status: status,
          error: status == DownloadStatus.error
              ? error ?? _loc.downloadFailed
              : null,
        ),
      );
      return;
    }
    _activeTasks.remove(task.id);
    _awaitingOutput.remove(task.id);
    _lastNotifiedProgress.remove(task.id);
    _retryDelays.remove(task.id)?.complete();
    final paused = task.copyWith(status: DownloadStatus.paused);
    _pausedTasks[task.id] = paused;
    _notifyTaskUpdate(paused);
    await Future.wait([_cancelNotification(task.id), _processQueue()]);
  }

  /// 获取所有活动任务
  List<DownloadTask> getActiveTasks() {
    return _activeTasks.values.toList();
  }

  /// 获取队列中的任务
  List<DownloadTask> getQueuedTasks() {
    return List.from(_downloadQueue);
  }

  /// 获取所有任务
  List<DownloadTask> getAllTasks() {
    return [
      ..._activeTasks.values,
      ..._awaitingOutput.values,
      ..._downloadQueue,
      ..._pausedTasks.values,
    ];
  }

  /// 恢复上次退出前尚未完成的任务。
  Future<void> _restoreIncompleteTasks() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefIncompleteTasks);
    if (raw == null || raw.isEmpty) return;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;

      final restoredQueue = <DownloadTask>[];
      final historyToRestore = <DownloadTask>[];

      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          final task = DownloadTask.fromJson(Map<String, dynamic>.from(item));
          switch (task.status) {
            case DownloadStatus.paused:
              _pausedTasks[task.id] = task;
              break;
            case DownloadStatus.pending:
            case DownloadStatus.retrying:
              restoredQueue.add(task.copyWith(status: DownloadStatus.pending));
              break;
            case DownloadStatus.downloading:
            case DownloadStatus.processing:
              historyToRestore.add(
                task.copyWith(
                  status: DownloadStatus.error,
                  error: task.error ?? _loc.downloadInterrupted,
                ),
              );
              break;
            case DownloadStatus.completed:
            case DownloadStatus.error:
            case DownloadStatus.cancelled:
              if (item['pendingHistory'] == true) historyToRestore.add(task);
              break;
          }
        } catch (e) {
          AppLogger.debug('跳过无法恢复的未完成任务条目: $e');
        }
      }

      _downloadQueue
        ..clear()
        ..addAll(restoredQueue);

      if (historyToRestore.isNotEmpty) {
        final recordedIds = <String>{};
        for (final task in historyToRestore) {
          if (!recordedIds.add(task.id)) continue;
          try {
            if (await _historyService.hasHistory(task.id)) continue;
            await _saveToHistory(task);
          } catch (error, stackTrace) {
            _pendingHistory[task.id] = task;
            AppLogger.error('恢复下载历史失败，保留任务供下次启动重试', error, stackTrace);
          }
        }
      }
    } catch (e, stackTrace) {
      AppLogger.error('恢复未完成任务失败，已清空待恢复队列', e, stackTrace);
      await prefs.remove(_prefIncompleteTasks);
      return;
    }

    await _persistIncompleteTasks();
  }

  /// 持久化未完成任务，防止进程被杀后队列静默丢失。
  Future<void> _persistIncompleteTasks() {
    _persistenceRequested = true;
    return _persistenceFuture ??= _drainPersistenceRequests();
  }

  /// 串行合并短时间内的写请求，避免状态事件并发覆盖较新的任务快照。
  Future<void> _drainPersistenceRequests() async {
    try {
      while (_persistenceRequested) {
        _persistenceRequested = false;
        await _writeIncompleteTasksSnapshot();
      }
    } finally {
      _persistenceFuture = null;
    }
  }

  Future<void> _writeIncompleteTasksSnapshot() async {
    final incompleteTasks = [
      for (final task in getAllTasks()) task.toJson(),
      for (final task in _pendingHistory.values)
        {...task.toJson(), 'pendingHistory': true},
    ];

    final prefs = await SharedPreferences.getInstance();
    if (incompleteTasks.isEmpty) {
      await prefs.remove(_prefIncompleteTasks);
      return;
    }

    await prefs.setString(_prefIncompleteTasks, jsonEncode(incompleteTasks));
  }

  /// 清理资源
  void dispose() {
    _queuePaused = true;
    for (final delay in _retryDelays.values) {
      if (!delay.isCompleted) delay.complete();
    }
    _ytdlpProgressSubscription?.cancel();
    _ytdlpStatusSubscription?.cancel();
    _ytdlpErrorSubscription?.cancel();
    _backgroundTimeoutSubscription?.cancel();
  }
}
