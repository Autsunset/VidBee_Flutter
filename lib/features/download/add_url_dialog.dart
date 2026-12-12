// 添加 URL 对话框
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/providers/providers.dart';
import '../../core/models/models.dart';
import '../../core/services/cookie_service.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/permission_helper.dart';
import '../../core/utils/url_utils.dart';
import '../../shared/i18n/app_localizations.dart';
import '../../shared/theme/app_theme.dart';

class AddUrlDialog extends ConsumerStatefulWidget {
  const AddUrlDialog({super.key, this.initialUrl});

  final String? initialUrl;

  @override
  ConsumerState<AddUrlDialog> createState() => _AddUrlDialogState();
}

class _AddUrlDialogState extends ConsumerState<AddUrlDialog> {
  late final _urlController = TextEditingController(text: widget.initialUrl);
  bool _isAudioOnly = false;
  bool _isLoading = false;
  bool _isSubmitting = false;
  VideoInfo? _videoInfo;
  VideoFormat? _selectedFormat;
  String _defaultVideoQuality = '1080p';
  final CookieService _cookieService = CookieService();
  // 解析完成后缓存当前域名是否已有 Cookie，避免在格式列表中对每个 chip 反复异步查询
  bool _hasCookieForDomain = false;
  // 解析成功时锁定的 URL；下载时优先使用，避免用户清空输入框后变成 https://
  String? _parsedUrl;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final videoInfo = _videoInfo;
    final loc = AppLocalizations.of(context)!;
    final isGlass = AppTheme.isLiquidGlass(context);

    return AlertDialog(
      icon: isGlass ? const Icon(Icons.add_link_rounded) : null,
      title: Text(loc.addUrl),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _urlController,
                onChanged: (_) => _invalidateParsedResultIfNeeded(),
                decoration: InputDecoration(
                  hintText: loc.pasteUrl,
                  border: isGlass ? null : const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.link_outlined),
                ),
                autofocus: widget.initialUrl == null,
                maxLines: null,
                enabled: !_isLoading && !_isSubmitting,
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                title: Text(loc.audioOnly),
                value: _isAudioOnly,
                onChanged: _isLoading || _isSubmitting
                    ? null
                    : (value) {
                        setState(() {
                          _isAudioOnly = value;
                          _selectedFormat = _pickDefaultFormat();
                        });
                      },
              ),
              if (_isLoading) ...[
                const SizedBox(height: 16),
                Center(
                  child: Column(
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 8),
                      Text(loc.parsingVideo),
                    ],
                  ),
                ),
              ],
              if (videoInfo != null) ...[
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 16),
                _buildVideoPreview(videoInfo),
                const SizedBox(height: 16),
                _buildFormatSelector(videoInfo, _selectedFormat),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isLoading || _isSubmitting
              ? null
              : () => Navigator.of(context).pop(),
          child: Text(loc.cancel),
        ),
        if (videoInfo == null)
          FilledButton(
            onPressed: _isLoading ? null : _parseUrl,
            child: _isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(loc.parse),
          )
        else
          FilledButton(
            onPressed: _isLoading || _isSubmitting
                ? null
                : () => _startDownload(videoInfo, _selectedFormat),
            child: Text(loc.download),
          ),
      ],
    );
  }

  Widget _buildVideoPreview(VideoInfo videoInfo) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (videoInfo.thumbnail != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: CachedNetworkImage(
              imageUrl: videoInfo.thumbnail!,
              width: 120,
              height: 68,
              fit: BoxFit.cover,
              errorWidget: (context, url, error) => Container(
                width: 120,
                height: 68,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Icon(
                  Icons.videocam_outlined,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              placeholder: (context, url) => Container(
                width: 120,
                height: 68,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
              ),
            ),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                videoInfo.title,
                style: Theme.of(context).textTheme.titleSmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              if (videoInfo.uploader != null)
                Text(
                  videoInfo.uploader!,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (videoInfo.duration != null)
                Text(
                  videoInfo.durationFormatted,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFormatSelector(
    VideoInfo videoInfo,
    VideoFormat? selectedFormat,
  ) {
    final formats = _formatsForMode(videoInfo);

    if (formats.isEmpty) {
      return Text(AppLocalizations.of(context)!.noAvailableFormat);
    }

    final isBilibili = _isBilibili;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _isAudioOnly
              ? AppLocalizations.of(context)!.selectAudioQuality
              : AppLocalizations.of(context)!.selectVideoQuality,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: formats.asMap().entries.map((entry) {
            final index = entry.key;
            final format = entry.value;
            final isSelected = selectedFormat == format;
            // 对于 Bilibili，只有第一个（最高质量）格式需要登录
            final requiresLogin = isBilibili && index == 0;
            final isDisabled = requiresLogin && !_hasCookieForDomain;

            return FilterChip(
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_getFormatLabel(format)),
                  if (requiresLogin) ...[
                    const SizedBox(width: 4),
                    Icon(
                      _hasCookieForDomain ? Icons.verified : Icons.lock,
                      size: 14,
                      color: _hasCookieForDomain
                          ? Colors.green
                          : Theme.of(context).colorScheme.error,
                    ),
                  ],
                ],
              ),
              selected: isSelected,
              onSelected: isDisabled || _isSubmitting
                  ? null
                  : (selected) {
                      if (selected) {
                        setState(() => _selectedFormat = format);
                      }
                    },
            );
          }).toList(),
        ),
        if (!_hasCookieForDomain && isBilibili)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              AppLocalizations.of(context)!.highQualityRequiresLogin,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
      ],
    );
  }

  String _getFormatLabel(VideoFormat format) {
    final parts = <String>[];

    // 优先显示分辨率或码率
    if (!format.hasVideo) {
      // 音频格式：优先显示比特率
      if (format.tbr != null) {
        parts.add('${format.tbr}k');
      } else if (format.formatNote != null) {
        parts.add(format.formatNote!);
      } else {
        parts.add(AppLocalizations.of(context)!.audio);
      }
    } else {
      // 视频格式：显示分辨率和比特率
      if (format.height != null && format.height! > 0) {
        parts.add('${format.height}p');
      } else if (format.width != null &&
          format.height != null &&
          format.width! > 0 &&
          format.height! > 0) {
        parts.add('${format.width}x${format.height}');
      } else if (format.formatNote != null) {
        parts.add(format.formatNote!);
      }
      // 添加比特率
      if (format.tbr != null) {
        parts.add('${format.tbr}k');
      }
    }

    if (format.ext.isNotEmpty) {
      parts.add(format.ext.toUpperCase());
    }

    if (format.filesize != null) {
      parts.add(_formatFileSize(format.filesize!));
    } else if (format.filesizeApprox != null) {
      parts.add(_formatFileSize(format.filesizeApprox!));
    }

    return parts.isEmpty ? format.formatId : parts.join(' • ');
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  bool _canUseParsedUrl(String parsedUrl) {
    final inputUrl = normalizeVideoUrl(_urlController.text);
    return inputUrl.isEmpty || inputUrl == parsedUrl;
  }

  void _invalidateParsedResultIfNeeded() {
    final parsedUrl = _parsedUrl;
    if (parsedUrl != null && !_canUseParsedUrl(parsedUrl)) {
      setState(_clearParsedResult);
    }
  }

  void _clearParsedResult() {
    _videoInfo = null;
    _selectedFormat = null;
    _parsedUrl = null;
    _hasCookieForDomain = false;
  }

  Future<void> _parseUrl() async {
    var url = _urlController.text.trim();
    if (url.isEmpty) return;

    // 自动补全 URL
    url = normalizeVideoUrl(url);
    if (!isValidHttpUrl(url)) {
      AppLogger.error(
        '解析前 URL 无效: raw=${_urlController.text}, normalized=$url',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.parseFailedDefault),
          duration: const Duration(seconds: 5),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      return;
    }
    AppLogger.info('用户开始解析 URL: $url');

    setState(() {
      _isLoading = true;
      _clearParsedResult();
    });

    final ytDlpService = ref.read(ytDlpServiceProvider);
    // 获取自定义UA
    final prefs = await SharedPreferences.getInstance();
    final customUA = prefs.getString('custom_ua') ?? '';
    final defaultVideoQuality =
        prefs.getString('default_video_quality') ?? '1080p';
    final videoInfo = await ytDlpService.getVideoInfo(url, customUA: customUA);
    // 标准化为 Cookie 查找域名（如 youtu.be → youtube.com），保证后续
    // hasCookie 与错误提示分支都按同一域名判断
    final domain = _cookieService.cookieLookupDomain(
      _cookieService.extractDomain(url),
    );
    final domainHasCookie = await _cookieService.hasCookie(domain);
    if (videoInfo != null) {
      AppLogger.info(
        '用户解析成功: domain=$domain, hasCookie=$domainHasCookie, '
        'formats=${videoInfo.formats.length}, title=${videoInfo.title}',
      );
    }

    if (mounted) {
      if (!_canUseParsedUrl(url)) {
        setState(() => _isLoading = false);
        return;
      }
      setState(() {
        _isLoading = false;
        _videoInfo = videoInfo;
        _hasCookieForDomain = domainHasCookie;
        // 解析成功时锁定 URL；即使之后输入框被清空，下载仍用此 URL
        _parsedUrl = videoInfo != null ? url : null;
        _defaultVideoQuality = defaultVideoQuality;
        _selectedFormat = _pickDefaultFormat();
      });
      if (videoInfo == null) {
        final hasCookie = await _cookieService.hasCookie(domain);
        AppLogger.error(
          '用户解析失败: domain=$domain, hasCookie=$hasCookie, url=$url',
        );
        if (!mounted) return;
        final loc = AppLocalizations.of(context)!;

        String errorMessage;
        if (domain.contains('douyin.com') || domain.contains('youtube.com')) {
          if (hasCookie) {
            errorMessage = loc.parseFailedExpired;
          } else {
            errorMessage = loc.parseFailedFresh;
          }
        } else if (_cookieService.isBilibiliDomain(domain)) {
          errorMessage = loc.parseFailedBilibili;
        } else {
          errorMessage = loc.parseFailedDefault;
        }

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMessage),
            duration: const Duration(seconds: 8),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  bool get _isBilibili => _cookieService.isBilibiliDomain(
    _cookieService.extractDomain(_parsedUrl ?? ''),
  );

  List<VideoFormat> _formatsForMode(VideoInfo videoInfo) =>
      _isAudioOnly ? videoInfo.bestAudioFormats : videoInfo.bestVideoFormats;

  VideoFormat? _pickDefaultFormat() {
    final videoInfo = _videoInfo;
    if (videoInfo == null) return null;

    final formats = _formatsForMode(videoInfo);
    final selectableFormats = _isBilibili && !_hasCookieForDomain
        ? formats.skip(1).toList()
        : formats;
    if (selectableFormats.isEmpty) return null;

    return _isAudioOnly
        ? selectableFormats.first
        : _pickDefaultVideoFormat(selectableFormats, _defaultVideoQuality);
  }

  /// 根据默认视频质量设置，从已排序（从高到低）的格式列表中选择最合适的格式。
  /// 选择不超过目标高度的最高画质；若都高于目标，则退回到最低的一个，
  /// 'best' 或无法解析时直接用最高画质（列表首项）。
  VideoFormat _pickDefaultVideoFormat(
    List<VideoFormat> sortedFormats,
    String quality,
  ) {
    if (quality == 'best') return sortedFormats.first;

    final targetHeight = int.tryParse(quality.replaceAll('p', ''));
    if (targetHeight == null) return sortedFormats.first;

    // 列表已按高度从高到低排序，找到第一个 <= 目标高度的格式
    for (final format in sortedFormats) {
      final h = format.height;
      if (h != null && h > 0 && h <= targetHeight) {
        return format;
      }
    }

    // 没有任何格式 <= 目标高度，说明都是更高画质：选最低的那个（列表末项）
    return sortedFormats.last;
  }

  Future<void> _startDownload(
    VideoInfo videoInfo,
    VideoFormat? selectedFormat,
  ) async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);
    try {
      await _enqueueDownload(videoInfo, selectedFormat);
    } catch (error, stackTrace) {
      AppLogger.error('提交下载失败', error, stackTrace);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.downloadFailed)),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _enqueueDownload(
    VideoInfo videoInfo,
    VideoFormat? selectedFormat,
  ) async {
    final isAudioOnly = _isAudioOnly;
    // 先检查是否有管理存储权限
    final hasPermission =
        await PermissionHelper.checkManageExternalStoragePermission();
    if (!mounted ||
        _videoInfo != videoInfo ||
        _selectedFormat != selectedFormat ||
        _isAudioOnly != isAudioOnly) {
      return;
    }
    if (!hasPermission) {
      final loc = AppLocalizations.of(context)!;
      // 如果没有权限，提示用户去设置
      await PermissionHelper.showPermissionDialog(
        context,
        title: loc.needStoragePermission,
        message: loc.storagePermissionMessage,
        onGranted: () async {
          await PermissionHelper.openManageExternalStorageSettings();
        },
      );
      return;
    }

    // 优先使用解析时锁定的 URL，避免输入框被清空后变成 https://
    final url = resolveDownloadUrl(
      parsedUrl: _parsedUrl,
      webpageUrl: videoInfo.webpageUrl,
      inputText: _urlController.text,
    );
    if (!isValidHttpUrl(url)) {
      AppLogger.error(
        '下载前 URL 无效: parsed=$_parsedUrl, '
        'webpage=${videoInfo.webpageUrl}, input=${_urlController.text}',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.parseFailedDefault),
          duration: const Duration(seconds: 5),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      return;
    }
    AppLogger.debug('提交下载任务: $url');

    final downloadService = ref.read(downloadServiceProvider);
    final downloadPath = ref.read(downloadPathProvider);

    await downloadService.addTask(
      url: url,
      type: isAudioOnly ? DownloadType.audio : DownloadType.video,
      selectedFormat: selectedFormat,
      title: videoInfo.title,
      thumbnail: videoInfo.thumbnail,
      channel: videoInfo.uploader,
      duration: videoInfo.duration?.toString(),
      // filesize 常为空；优先 filesize，其次近似值，完成后再用落盘实测覆盖
      fileSize: selectedFormat?.filesize ?? selectedFormat?.filesizeApprox,
      downloadPath: downloadPath,
    );

    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      // 刷新任务列表
      ref.read(downloadTasksProvider.notifier).state = downloadService
          .getAllTasks();
      Navigator.of(context).pop();
    }
  }
}
