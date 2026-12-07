import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:litchi_journal_flutter/models/monthly_report.dart';
import 'package:litchi_journal_flutter/services/monthly_accent_color.dart';
import 'package:litchi_journal_flutter/services/monthly_report_parser.dart';
import 'package:litchi_journal_flutter/theme/app_theme.dart';

Uint8List _solidPng(int r, int g, int b) {
  final image = img.Image(width: 16, height: 16);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('MonthlyReportParser', () {
    const parser = MonthlyReportParser();

    final source = MonthlyReportSource(
      yearMonth: '2026-11',
      diaryCount: 14,
      habitSummary: const [
        MonthlyHabitStat(
          id: 'language',
          name: '学语言',
          totalMinutes: 174,
          deltaMinutes: 26,
          isBuiltIn: true,
        ),
        MonthlyHabitStat(
          id: 'reading',
          name: '阅读 / 共读',
          totalMinutes: 7,
          deltaMinutes: null,
          isBuiltIn: true,
        ),
      ],
      entriesText: '[2026-11-29]\n带两个孩子去湿地公园散步。',
      photoCandidates: const [
        MonthlyPhotoCandidate(
          date: '2026-11-29',
          filename: 'Image-20261129-001.jpg',
          snippet: '湿地公园散步',
        ),
        MonthlyPhotoCandidate(
          date: '2026-11-01',
          filename: 'Image-20261101-001.jpg',
          snippet: '客厅小剧场',
        ),
      ],
      previousReports: const [],
    );

    test('parses AI output sections, filters hallucinated filenames, and serializes cleanly', () {
      const aiOutput = '''
[主题]
慢慢拿回节奏

[引语]
“不需要每天满分，能随时接回来就是很好的节奏。”

[留存瞬间]
Image-20261129-001.jpg | 11 · 29 | 长广溪湿地公园 | 暖阳下带两个孩子散步两小时，画面惬意又踏实。
Hallucinated-999.jpg | 11 · 15 | 假照片 | AI 编造的文件名必须被过滤。
Image-20261101-001.jpg | 11 · 01 | 客厅小剧场 | 姐弟俩拉着爸妈当观众。

[悄悄发生的变化]
前半月被额度与失眠拉扯，后半月把工具握回手里。

也干脆放下了熬夜游戏，睡眠慢慢稳了下来。

[反复出现的模式]
擅长优化外部摩擦，却习惯先撑住身体的疲惫；面对孩子则很有耐心。

[正在起作用的支点]
能随时接回来的语言学习节奏与清晰的 AI 使用边界。

[下个月，可以轻轻试一试]
1. **把多邻国往前挪一小段**：让省出来的时间留给睡眠。
2. **给晚间折腾留一个收口**：到点存个档，明天接着来。
''';

      final parsed = parser.parseAIResponse(
        rawResponse: aiOutput,
        source: source,
        now: DateTime.utc(2026, 12, 7, 1, 0, 0),
      );

      expect(parsed.yearMonth, '2026-11');
      expect(parsed.theme, '慢慢拿回节奏');
      expect(parsed.quote, '不需要每天满分，能随时接回来就是很好的节奏。');
      expect(parsed.cover, 'Image-20261129-001.jpg');
      expect(parsed.moments.map((m) => m.filename).toList(), [
        'Image-20261129-001.jpg',
        'Image-20261101-001.jpg',
      ]);
      expect(parsed.sections.map((s) => s.title).toList(), [
        '悄悄发生的变化',
        '反复出现的模式',
        '正在起作用的支点',
        '下个月，可以轻轻试一试',
      ]);
      expect(
        parsed.sections.first.content,
        '前半月被额度与失眠拉扯，后半月把工具握回手里。\n\n也干脆放下了熬夜游戏，睡眠慢慢稳了下来。',
      );
      expect(parsed.sections.last.bullets, hasLength(2));

      expect(parsed.rawMarkdown, contains('type: monthly-report'));
      expect(parsed.rawMarkdown, contains('cover: "Image-20261129-001.jpg"'));
      expect(parsed.rawMarkdown, contains('![[Image-20261129-001.jpg]]'));
      expect(parsed.rawMarkdown, isNot(contains('Hallucinated-999.jpg')));
      expect(
        parsed.rawMarkdown,
        contains('1. **把多邻国往前挪一小段**：让省出来的时间留给睡眠。'),
      );
      expect(
        parsed.rawMarkdown,
        contains('2. **给晚间折腾留一个收口**：到点存个档，明天接着来。'),
      );
    });

    test('normalizes YYYY-MM-DD moment dates and strips heading prefixes from body text', () {
      const messyOutput = '''
[主题]
稳住脚步

[引语]
慢慢来比较快

[留存瞬间]
Image-20261129-001.jpg | 2026-11-29 | 湿地散步 | ### 暖阳下的散步

[悄悄发生的变化]
## 意外出现的小标题
平静的一周。
''';
      final parsed = parser.parseAIResponse(
        rawResponse: messyOutput,
        source: source,
        now: DateTime.utc(2026, 12, 7, 1, 0, 0),
      );

      expect(parsed.moments.single.dateLabel, '11 · 29');
      expect(parsed.moments.single.story, '暖阳下的散步');
      expect(parsed.rawMarkdown, isNot(contains('\n## 意外出现的小标题')));
      expect(parsed.rawMarkdown, isNot(contains('\n### 暖阳下的散步')));
    });
  });

  group('MonthlyAccentColor', () {
    test('enforces >= 4.5 contrast on light and dark backgrounds for extreme hues', () {
      const extremes = <Color>[
        Color(0xFFFFFF00), // 极亮黄
        Color(0xFF00FFAA), // 高亮青绿
        Color(0xFF141428), // 极暗靛蓝
        Color(0xFFFFB2C5), // 浅桃粉
      ];

      for (final raw in extremes) {
        final lightFg = MonthlyAccentColor.normalizeExtractedAccent(
          raw,
          brightness: Brightness.light,
          background: AppColors.background,
        );
        expect(
          MonthlyAccentColor.contrastRatio(lightFg, AppColors.background),
          greaterThanOrEqualTo(4.5),
        );

        final darkFg = MonthlyAccentColor.normalizeExtractedAccent(
          raw,
          brightness: Brightness.dark,
          background: AppColors.darkBackground,
        );
        expect(
          MonthlyAccentColor.contrastRatio(darkFg, AppColors.darkBackground),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    test('falls back to warm lychee terracotta on near-gray images and extracts readable hue from colorful PNG', () async {
      final grayPng = _solidPng(140, 140, 140);
      final grayColor = await MonthlyAccentColor.extractFromImageBytes(
        grayPng,
        brightness: Brightness.light,
        background: AppColors.background,
      );
      expect(
        MonthlyAccentColor.contrastRatio(grayColor, AppColors.background),
        greaterThanOrEqualTo(4.5),
      );
      expect(grayColor.toARGB32(), MonthlyAccentColor.fallbackLight.toARGB32());

      final oceanBluePng = _solidPng(40, 120, 210);
      final extractedDark = await MonthlyAccentColor.extractFromImageBytes(
        oceanBluePng,
        brightness: Brightness.dark,
        background: AppColors.darkBackground,
      );
      expect(
        MonthlyAccentColor.contrastRatio(extractedDark, AppColors.darkBackground),
        greaterThanOrEqualTo(4.5),
      );
      // 保留蓝色色相而非直接回退暖棕
      final extractedHue = HSLColor.fromColor(extractedDark).hue;
      expect(extractedHue, inInclusiveRange(180, 240));
    });
  });
}
