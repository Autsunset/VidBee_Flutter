import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vidbee_flutter/core/models/download_task.dart';
import 'package:vidbee_flutter/core/models/video_info.dart';
import 'package:vidbee_flutter/core/services/ytdlp_service.dart';
import 'package:vidbee_flutter/core/utils/app_logger.dart';
import 'package:vidbee_flutter/core/utils/download_filename.dart';

void main() {
  group('YtDlpService.createDownloadRequest', () {
    test('视频任务禁用嵌入缩略图并强制 mp4 合并以防止画面拉伸变扁', () {
      final task = const DownloadTask(
        id: 'task_video_1',
        url: 'https://www.bilibili.com/video/BV1xx411c7mD',
        title: '测试视频',
        type: DownloadType.video,
        status: DownloadStatus.pending,
        createdAt: 1000,
      );

      final request = YtDlpService.createDownloadRequest(
        task: task,
        downloadUrl: task.url,
        downloadPath: '/storage/emulated/0/Download',
        outputTemplate: 'VidBee_%(title)s.%(ext)s',
        configuredAudioQuality: 3,
        customOptions: {'--referer': 'https://www.bilibili.com'},
      );

      // 核心防拉伸断言：视频必须为 false，绝不能在 MP4 中生成 attached_pic 视频流
      expect(request.embedThumbnail, isFalse);
      expect(request.embedMetadata, isTrue);
      expect(request.extractAudio, isFalse);
      expect(request.audioFormat, isNull);
      expect(request.audioQuality, isNull);
      expect(request.format, 'bestvideo+bestaudio/best');
      expect(request.customOptions?['--merge-output-format'], 'mp4');
      expect(request.customOptions?['--referer'], 'https://www.bilibili.com');
    });

    test('指定清晰度的视频任务保持防拉伸配置并正确合并音频流', () {
      final task = const DownloadTask(
        id: 'task_video_2',
        url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        title: 'YouTube Clip',
        type: DownloadType.video,
        status: DownloadStatus.pending,
        selectedFormat: VideoFormat(formatId: '137', ext: 'mp4', height: 1080),
        createdAt: 2000,
      );

      final request = YtDlpService.createDownloadRequest(
        task: task,
        downloadUrl: task.url,
        downloadPath: '/storage/emulated/0/Download',
        outputTemplate: 'VidBee_%(title)s.%(ext)s',
        configuredAudioQuality: 3,
      );

      expect(request.embedThumbnail, isFalse);
      expect(request.format, '137+bestaudio/best');
      expect(request.customOptions?['--merge-output-format'], 'mp4');
    });

    test('音视频合一的清晰度不要再拼接独立音轨', () {
      const task = DownloadTask(
        id: 'muxed',
        url: 'https://example.com/muxed',
        type: DownloadType.video,
        status: DownloadStatus.pending,
        selectedFormat: VideoFormat(
          formatId: '22',
          ext: 'mp4',
          height: 720,
          acodec: 'aac',
        ),
        createdAt: 1000,
      );
      final request = YtDlpService.createDownloadRequest(
        task: task,
        downloadUrl: task.url,
        downloadPath: '/downloads',
        outputTemplate: 'VidBee_%(title)s.%(ext)s',
        configuredAudioQuality: 3,
      );
      expect(request.format, '22/best');
    });

    test('纯音频任务保持开启嵌入封面与提取配置', () {
      final task = const DownloadTask(
        id: 'task_audio_1',
        url: 'https://www.bilibili.com/video/BV1xx411c7mD',
        title: '测试音频',
        type: DownloadType.audio,
        status: DownloadStatus.pending,
        createdAt: 3000,
      );

      final request = YtDlpService.createDownloadRequest(
        task: task,
        downloadUrl: task.url,
        downloadPath: '/storage/emulated/0/Download',
        outputTemplate: 'VidBee_%(title)s.%(ext)s',
        configuredAudioQuality: 2,
      );

      // 音频需要封面
      expect(request.embedThumbnail, isTrue);
      expect(request.extractAudio, isTrue);
      expect(request.audioFormat, 'mp3');
      expect(request.audioQuality, 2);
      expect(request.format, 'bestaudio/best');
      expect(request.customOptions?['--merge-output-format'], isNull);
    });

    test('纯音频优先使用用户选中的音轨，旧任务中的视频格式不能当成音轨', () {
      String? formatFor(VideoFormat format) {
        final task = DownloadTask(
          id: 'audio-selection',
          url: 'https://example.com/audio',
          type: DownloadType.audio,
          status: DownloadStatus.pending,
          selectedFormat: format,
          createdAt: 1000,
        );
        return YtDlpService.createDownloadRequest(
          task: task,
          downloadUrl: task.url,
          downloadPath: '/downloads',
          outputTemplate: 'VidBee_%(title)s.%(ext)s',
          configuredAudioQuality: 2,
        ).format;
      }

      expect(
        formatFor(const VideoFormat(formatId: '140', ext: 'm4a', tbr: 128)),
        '140/bestaudio/best',
      );
      expect(
        formatFor(const VideoFormat(formatId: '137', ext: 'mp4', height: 1080)),
        'bestaudio/best',
      );
      expect(
        formatFor(const VideoFormat(formatId: '', ext: 'mp3')),
        'bestaudio/best',
      );
    });
  });

  test('按任务类型解析同名产物，忽略封面、空文件与未完成文件', () async {
    final directory = await Directory.systemTemp.createTemp('vidbee_output_');
    addTearDown(() => directory.delete(recursive: true));
    await AppLogger.resetForTesting(logDirectoryPath: directory.path);
    addTearDown(() => AppLogger.resetForTesting());
    const task = DownloadTask(
      id: 'clip',
      url: 'https://example.com/clip',
      title: 'Clip',
      type: DownloadType.video,
      status: DownloadStatus.pending,
      createdAt: 1000,
    );

    final stem = downloadOutputStem(task.id, task.title);
    File output(String extension) => File('${directory.path}/$stem.$extension');
    final video = output('mp4');
    final audio = output('mp3');
    await video.create();
    await audio.writeAsBytes([1]);
    await output('webp').writeAsBytes([1]);
    await output('mp4.part').writeAsBytes([1]);
    expect(
      await YtDlpService.resolveOutputPath(video.path, directory.path, task),
      isNull,
    );

    await video.writeAsBytes([1]);
    final template = '$stem.%(ext)s';
    final other = task.copyWith(id: 'other');
    expect(
      await YtDlpService.resolveOutputPath(video.path, directory.path, other),
      isNull,
    );
    final otherFile = File(
      '${directory.path}/${downloadOutputStem(other.id, other.title)}.mp4',
    );
    await otherFile.writeAsBytes([2]);
    expect(
      await YtDlpService.resolveOutputPath(template, directory.path, other),
      otherFile.path,
    );
    expect(
      await YtDlpService.resolveOutputPath(template, directory.path, task),
      video.path,
    );
    expect(
      await YtDlpService.resolveOutputPath(
        template,
        directory.path,
        task.copyWith(type: DownloadType.audio),
      ),
      audio.path,
    );
  });
}
