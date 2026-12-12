import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vidbee_flutter/core/utils/download_filename.dart';

void main() {
  test('任务文件名稳定唯一，限制 UTF-8 长度且不引入额外模板', () {
    const id = '1fa721eb-bef9-467a-bd7e-60939b293520';
    final title = '标题/%(ext)s😀' * 100;
    final stem = downloadOutputStem(id, title);
    expect(stem, endsWith(id));
    expect(stem, downloadOutputStem(id, title));
    expect(stem, isNot(downloadOutputStem('other', title)));
    expect(utf8.encode(stem).length, lessThan(200));
    expect(stem, isNot(contains('/')));
    expect(isYtDlpTemplatePath(stem), isFalse);
  });

  group('isYtDlpTemplatePath', () {
    test('识别未展开模板', () {
      expect(isYtDlpTemplatePath('VidBee_%(title)s.%(ext)s'), isTrue);
      expect(
        isYtDlpTemplatePath(
          '/storage/emulated/0/Download/VidBee_%(title)s.%(ext)s',
        ),
        isTrue,
      );
      expect(isYtDlpTemplatePath(null), isFalse);
      expect(isYtDlpTemplatePath(''), isFalse);
      expect(isYtDlpTemplatePath('/a/VidBee_clip.mp4'), isFalse);
    });
  });

  group('sanitizeFilenameComponent', () {
    test('移除非法字符并保留其余内容', () {
      expect(
        sanitizeFilenameComponent('"我邻居可太可爱了"😂穿着I love bad boys'),
        '我邻居可太可爱了😂穿着I love bad boys',
      );
      expect(sanitizeFilenameComponent(r'a\b/c:d*e?f"g<h>i|j'), 'abcdefghij');
    });
  });

  group('matchDownloadedFileByTitle', () {
    test('匹配含引号/emoji 的 B 站标题（旧前缀截断会失败）', () {
      const title = '"我邻居可太可爱了"😂穿着I love bad boys送男友进警车这也太剧本了';
      // yt-dlp 去掉引号后的典型落盘名
      const real =
          '/storage/emulated/0/Download/VidBee_我邻居可太可爱了😂穿着I love bad boys送男友进警车这也太剧本了.mp4';
      final matched = matchDownloadedFileByTitle(
        candidatePaths: [
          '/storage/emulated/0/Download/other.mp4',
          real,
          '/storage/emulated/0/Download/VidBee_%(title)s.%(ext)s',
        ],
        title: title,
      );
      expect(matched, real);
    });

    test('忽略 .part 以外的无关文件与模板路径', () {
      final matched = matchDownloadedFileByTitle(
        candidatePaths: [
          '/d/VidBee_%(title)s.%(ext)s',
          '/d/readme.txt',
          '/d/VidBee_Hello World.mp4',
        ],
        title: 'Hello World',
      );
      expect(matched, '/d/VidBee_Hello World.mp4');
    });

    test('标题被 yt-dlp 截断时仍可匹配公共前缀', () {
      final matched = matchDownloadedFileByTitle(
        candidatePaths: ['/d/VidBee_这是一段很长的视频标题会被截断.mp4'],
        title: '这是一段很长的视频标题会被截断并且后面还有更多文字',
      );
      expect(matched, '/d/VidBee_这是一段很长的视频标题会被截断.mp4');
    });

    test('多匹配时取修改时间最新的', () {
      final matched = matchDownloadedFileByTitle(
        candidatePaths: ['/d/VidBee_clip.mp4', '/d/VidBee_clip.webm'],
        title: 'clip',
        modifiedMsByPath: {
          '/d/VidBee_clip.mp4': 100,
          '/d/VidBee_clip.webm': 200,
        },
      );
      expect(matched, '/d/VidBee_clip.webm');
    });

    test('同系列的较新文件不能覆盖精确匹配的标题', () {
      const paths = {
        '/d/VidBee_Lecture 1.mp4': 100,
        '/d/VidBee_Lecture 10.mp4': 200,
        '/d/VidBee_Lecture 2.mp4': 300,
      };
      expect(
        matchDownloadedFileByTitle(
          candidatePaths: paths.keys.toList(),
          title: 'Lecture 1',
          modifiedMsByPath: paths,
        ),
        '/d/VidBee_Lecture 1.mp4',
      );
    });

    test('仅有公共前缀或多出后缀时不应误认成下载产物', () {
      expect(
        matchDownloadedFileByTitle(
          candidatePaths: [
            '/d/VidBee_Lecture 10.mp4',
            '/d/VidBee_Lecture 2.mp4',
            '/d/VidBee_Lecture 1.f137.mp4',
            '/d/VidBee_L.mp4',
          ],
          title: 'Lecture 1',
        ),
        isNull,
      );
      expect(
        matchDownloadedFileByTitle(
          candidatePaths: ['/d/VidBee_Lecture 1.mp4'],
          title: 'Lecture 10',
        ),
        isNull,
      );
    });

    test('精确匹配优先于更新的截断标题', () {
      const paths = {
        '/d/VidBee_Long lecture title.mp4': 100,
        '/d/VidBee_Long lecture.mp4': 200,
      };
      expect(
        matchDownloadedFileByTitle(
          candidatePaths: paths.keys.toList(),
          title: 'Long lecture title',
          modifiedMsByPath: paths,
        ),
        '/d/VidBee_Long lecture title.mp4',
      );
    });

    test('标题对不上时回退到最新 VidBee 文件（相册扫描兜底）', () {
      final matched = matchDownloadedFileByTitle(
        candidatePaths: [
          '/d/VidBee_%(title)s.%(ext)s',
          '/d/other.mp4',
          '/d/VidBee_实际落盘名.mp4',
        ],
        title: '完全不同的标题XYZ',
        modifiedMsByPath: {'/d/VidBee_实际落盘名.mp4': 999},
        allowNewestFallback: true,
      );
      expect(matched, '/d/VidBee_实际落盘名.mp4');
    });

    test('allowNewestFallback=false 时标题对不上返回 null', () {
      expect(
        matchDownloadedFileByTitle(
          candidatePaths: ['/d/VidBee_a.mp4'],
          title: 'bbb',
          allowNewestFallback: false,
        ),
        isNull,
      );
    });

    test('空标题时回退最新 VidBee 文件', () {
      expect(
        matchDownloadedFileByTitle(
          candidatePaths: ['/d/VidBee_old.mp4', '/d/VidBee_new.mp4'],
          title: null,
          modifiedMsByPath: {'/d/VidBee_old.mp4': 1, '/d/VidBee_new.mp4': 2},
          allowNewestFallback: true,
        ),
        '/d/VidBee_new.mp4',
      );
    });
  });

  group('fileNameFromPath / stripFileExtension', () {
    test('提取文件名与去扩展名', () {
      expect(fileNameFromPath(r'C:\Download\VidBee_a.mp4'), 'VidBee_a.mp4');
      expect(stripFileExtension('VidBee_a.b.mp4'), 'VidBee_a.b');
      expect(stripFileExtension('noext'), 'noext');
    });
  });
}
