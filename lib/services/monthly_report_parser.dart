import '../models/monthly_report.dart';

/// AI 月度洞察输出解析器与 Obsidian Markdown 序列化器。
class MonthlyReportParser {
  static const sectionTitles = <String>[
    '悄悄发生的变化',
    '反复出现的模式',
    '正在起作用的支点',
    '下个月，可以轻轻试一试',
  ];

  const MonthlyReportParser();

  /// 将 AI 返回的结构化文本解析为月报数据并过滤无效照片引用。
  MonthlyReportData parseAIResponse({
    required String rawResponse,
    required MonthlyReportSource source,
    DateTime? now,
  }) {
    final normalized = rawResponse.replaceAll('\r\n', '\n').trim();
    final buckets = _splitIntoTagBuckets(normalized);

    var theme = _cleanSingleLine(buckets['主题'] ?? '');
    if (theme.isEmpty) theme = _fallbackTheme(source.yearMonth);

    var quote = _cleanQuote(_cleanSingleLine(buckets['引语'] ?? ''));

    final allowedByFilename = <String, MonthlyPhotoCandidate>{
      for (final item in source.photoCandidates) item.filename: item,
    };
    final moments = _parseMoments(
      buckets['留存瞬间'] ?? '',
      allowedByFilename: allowedByFilename,
    );

    final sections = <MonthlyInsightSection>[];
    for (final title in sectionTitles) {
      final rawSection = (buckets[title] ?? '').trim();
      if (rawSection.isEmpty) continue;
      sections.add(_parseSection(title, rawSection));
    }

    if (sections.isEmpty && normalized.isNotEmpty) {
      sections.add(
        MonthlyInsightSection(title: sectionTitles.first, content: normalized),
      );
    }

    if (quote.isEmpty && sections.isNotEmpty) {
      final firstSentence = sections.first.content
          .split(RegExp(r'[。！？\n]'))
          .first
          .trim();
      if (firstSentence.isNotEmpty) {
        quote = firstSentence;
      }
    }

    final cover = moments.isNotEmpty ? moments.first.filename : '';
    final updatedAt = (now ?? DateTime.now()).toUtc().toIso8601String();

    final rawMarkdown = serializeToMarkdown(
      yearMonth: source.yearMonth,
      theme: theme,
      quote: quote,
      cover: cover,
      moments: moments,
      sections: sections,
      habitSummary: source.habitSummary,
      updatedAt: updatedAt,
    );

    return MonthlyReportData(
      yearMonth: source.yearMonth,
      theme: theme,
      quote: quote,
      cover: cover,
      moments: moments,
      sections: sections,
      updatedAt: updatedAt,
      rawMarkdown: rawMarkdown,
    );
  }

  /// 将月报数据序列化为标准 Obsidian Markdown（与服务端解析格式对称）。
  String serializeToMarkdown({
    required String yearMonth,
    required String theme,
    required String quote,
    required String cover,
    required List<MonthlyMoment> moments,
    required List<MonthlyInsightSection> sections,
    required List<MonthlyHabitStat> habitSummary,
    required String updatedAt,
  }) {
    final parts = yearMonth.split('-');
    final year = parts.first;
    final monthNum = int.tryParse(parts.last) ?? 1;
    final buf = StringBuffer();

    buf.writeln('---');
    buf.writeln('type: monthly-report');
    buf.writeln('month: ${_quoteYaml(yearMonth)}');
    buf.writeln('theme: ${_quoteYaml(theme)}');
    buf.writeln('quote: ${_quoteYaml(quote)}');
    buf.writeln('cover: ${_quoteYaml(cover)}');
    buf.writeln('updatedAt: ${_quoteYaml(updatedAt)}');
    buf.writeln('---');
    buf.writeln();
    buf.writeln('# $year 年 $monthNum 月 · 月度洞察');
    buf.writeln();
    if (theme.isNotEmpty || quote.isNotEmpty) {
      if (theme.isNotEmpty) buf.writeln('> **$theme**');
      if (quote.isNotEmpty) buf.writeln('> $quote');
      buf.writeln();
    }

    if (habitSummary.isNotEmpty) {
      buf.writeln('## ⏱️ 习惯累计时长');
      for (final habit in habitSummary) {
        final deltaText = _formatDeltaLabel(habit.deltaMinutes);
        buf.writeln('- ${habit.name}：${habit.totalMinutes} 分钟$deltaText');
      }
      buf.writeln();
    }

    if (moments.isNotEmpty) {
      buf.writeln('## 📸 留存的瞬间');
      for (final m in moments) {
        final safeTitle = _stripHeadingPrefixes(m.title);
        final heading = m.dateLabel.isNotEmpty
            ? '${m.dateLabel} · $safeTitle'
            : safeTitle;
        buf.writeln('### $heading');
        buf.writeln('![[${m.filename}]]');
        final safeStory = _stripHeadingPrefixes(m.story);
        if (safeStory.isNotEmpty) {
          buf.writeln(safeStory);
        }
        buf.writeln();
      }
    }

    if (sections.isNotEmpty) {
      buf.writeln('## ✨ 月度洞察');
      for (final section in sections) {
        buf.writeln('### ${_stripHeadingPrefixes(section.title)}');
        final safeContent = _stripHeadingPrefixes(section.content);
        if (safeContent.isNotEmpty) {
          buf.writeln(safeContent);
        }
        if (safeContent.isNotEmpty && section.bullets.isNotEmpty) {
          buf.writeln();
        }
        for (var i = 0; i < section.bullets.length; i++) {
          buf.writeln('${i + 1}. ${_stripHeadingPrefixes(section.bullets[i])}');
        }
        buf.writeln();
      }
    }

    return '${buf.toString().trimRight()}\n';
  }

  Map<String, String> _splitIntoTagBuckets(String text) {
    final buckets = <String, String>{};
    final lines = text.split('\n');
    String? currentTag;
    final buffer = <String>[];

    void flush() {
      final tag = currentTag;
      if (tag != null) {
        buckets[tag] = buffer.join('\n').trim();
      }
      buffer.clear();
    }

    for (final rawLine in lines) {
      final matched = _matchSectionHeader(rawLine);
      if (matched != null) {
        flush();
        currentTag = matched.tag;
        if (matched.inlineBody.isNotEmpty) {
          buffer.add(matched.inlineBody);
        }
      } else if (currentTag != null) {
        buffer.add(rawLine);
      }
    }
    flush();
    return buckets;
  }

  ({String tag, String inlineBody})? _matchSectionHeader(String rawLine) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) return null;

    final cleaned = trimmed
        .replaceAll('**', '')
        .replaceFirst(RegExp(r'^#{1,4}\s*'), '')
        .trim();

    // 匹配 [标签] 或 【标签】
    final bracketMatch = RegExp(
      r'^(?:\[|【)([^\]】]+)(?:\]|】)\s*(.*)$',
    ).firstMatch(cleaned);
    if (bracketMatch != null) {
      final key = _canonicalTag(bracketMatch.group(1)!.trim());
      if (key != null) {
        return (tag: key, inlineBody: bracketMatch.group(2)!.trim());
      }
    }

    // 兼容无方括号的章节小标题（如 "### 悄悄发生的变化"）
    for (final title in sectionTitles) {
      if (cleaned == title || cleaned.startsWith('$title：') || cleaned.startsWith('$title:')) {
        final rest = cleaned.substring(title.length).replaceFirst(RegExp(r'^[：:\s]+'), '');
        return (tag: title, inlineBody: rest.trim());
      }
    }
    return null;
  }

  String? _canonicalTag(String raw) {
    switch (raw) {
      case '主题':
      case '引语':
      case '留存瞬间':
      case '悄悄发生的变化':
      case '反复出现的模式':
      case '正在起作用的支点':
      case '下个月，可以轻轻试一试':
        return raw;
      case '下个月可以轻轻试一试':
        return '下个月，可以轻轻试一试';
      default:
        return null;
    }
  }

  List<MonthlyMoment> _parseMoments(
    String block, {
    required Map<String, MonthlyPhotoCandidate> allowedByFilename,
  }) {
    if (block.isEmpty || allowedByFilename.isEmpty) return const [];
    final moments = <MonthlyMoment>[];
    final seen = <String>{};

    for (final rawLine in block.split('\n')) {
      final line = rawLine.trim().replaceFirst(RegExp(r'^[-•*]\s*'), '');
      if (line.isEmpty) continue;
      final parts = line
          .split(RegExp(r'\s*[|｜]\s*'))
          .map((e) => e.trim())
          .toList();
      if (parts.length < 3) continue;

      final filename = parts[0]
          .replaceAll('![[', '')
          .replaceAll(']]', '')
          .trim();
      final candidate = allowedByFilename[filename];
      if (candidate == null || !seen.add(filename)) continue;

      var dateLabel = _normalizeMomentDateLabel(parts[1]);
      if (dateLabel.isEmpty) {
        final candidateDate = candidate.date.split('-');
        if (candidateDate.length == 3) {
          dateLabel = '${candidateDate[1]} · ${candidateDate[2]}';
        }
      }
      final title = _stripHeadingPrefixes(parts[2]).trim();
      final rawStory = parts.length >= 4
          ? parts.sublist(3).join(' | ').trim()
          : candidate.snippet;
      final story = _stripHeadingPrefixes(rawStory).trim();
      if (title.isEmpty) continue;

      moments.add(
        MonthlyMoment(
          filename: filename,
          dateLabel: dateLabel,
          title: title,
          story: story,
        ),
      );
      if (moments.length >= 3) break;
    }
    return moments;
  }

  MonthlyInsightSection _parseSection(String title, String raw) {
    final paragraphs = <String>[];
    final currentParagraph = <String>[];
    final bullets = <String>[];

    void flushParagraph() {
      if (currentParagraph.isNotEmpty) {
        paragraphs.add(currentParagraph.join('\n'));
        currentParagraph.clear();
      }
    }

    for (final rawLine in raw.split('\n')) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) {
        flushParagraph();
        continue;
      }
      final bulletMatch = RegExp(r'^(?:[-•*]|\d+\.)\s+(.+)$').firstMatch(trimmed);
      if (bulletMatch != null) {
        flushParagraph();
        bullets.add(bulletMatch.group(1)!.trim());
      } else {
        currentParagraph.add(trimmed);
      }
    }
    flushParagraph();

    return MonthlyInsightSection(
      title: title,
      content: paragraphs.join('\n\n'),
      bullets: bullets,
    );
  }

  String _normalizeMomentDateLabel(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final fullMatch = RegExp(
      r'^(\d{4})\s*[-/·.]\s*(\d{1,2})\s*[-/·.]\s*(\d{1,2})$',
    ).firstMatch(trimmed);
    if (fullMatch != null) {
      final mm = fullMatch.group(2)!.padLeft(2, '0');
      final dd = fullMatch.group(3)!.padLeft(2, '0');
      return '$mm · $dd';
    }
    return trimmed
        .replaceAll(RegExp(r'\s*[-/.·]\s*'), ' · ')
        .trim();
  }

  String _stripHeadingPrefixes(String text) {
    return text
        .split('\n')
        .map((line) => line.replaceFirst(RegExp(r'^\s*#{1,6}\s+'), ''))
        .join('\n')
        .trim();
  }

  String _cleanSingleLine(String text) {
    return text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .join(' ')
        .replaceAll('**', '')
        .trim();
  }

  String _cleanQuote(String text) {
    return text
        .replaceFirst(RegExp(r'^[“"「『]+'), '')
        .replaceFirst(RegExp(r'[”"」』]+$'), '')
        .trim();
  }

  String _fallbackTheme(String yearMonth) {
    final m = int.tryParse(yearMonth.split('-').last) ?? 1;
    return '$m 月的一次回望';
  }

  String _formatDeltaLabel(int? delta) {
    if (delta == null || delta == 0) return '';
    return delta > 0 ? '（较上月 +$delta 分钟）' : '（较上月 $delta 分钟）';
  }

  String _quoteYaml(String value) {
    final clean = value.replaceAll(RegExp(r'\r?\n'), ' ').trim();
    final escaped = clean.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    return '"$escaped"';
  }
}
