/// 单项计时习惯的月度累计时长统计（纯分钟）。
class MonthlyHabitStat {
  final String id;
  final String name;
  final int totalMinutes;
  final int? deltaMinutes;
  final bool isBuiltIn;

  const MonthlyHabitStat({
    required this.id,
    required this.name,
    required this.totalMinutes,
    required this.deltaMinutes,
    required this.isBuiltIn,
  });

  factory MonthlyHabitStat.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    final total = json['totalMinutes'];
    final delta = json['deltaMinutes'];
    final builtIn = json['isBuiltIn'];
    if (id is! String ||
        name is! String ||
        total is! num ||
        builtIn is! bool) {
      throw const FormatException('月度习惯统计字段无效');
    }
    return MonthlyHabitStat(
      id: id,
      name: name,
      totalMinutes: total.toInt(),
      deltaMinutes: delta is num ? delta.toInt() : null,
      isBuiltIn: builtIn,
    );
  }
}

/// 月报中留存的一条带图记忆瞬间。
class MonthlyMoment {
  final String filename;
  final String dateLabel;
  final String title;
  final String story;

  const MonthlyMoment({
    required this.filename,
    required this.dateLabel,
    required this.title,
    required this.story,
  });

  factory MonthlyMoment.fromJson(Map<String, dynamic> json) {
    final filename = json['filename'];
    final dateLabel = json['dateLabel'];
    final title = json['title'];
    final story = json['story'];
    if (filename is! String || title is! String) {
      throw const FormatException('月度瞬间字段无效');
    }
    return MonthlyMoment(
      filename: filename,
      dateLabel: dateLabel is String ? dateLabel : '',
      title: title,
      story: story is String ? story : '',
    );
  }
}

/// 月度洞察的一个章节。
class MonthlyInsightSection {
  final String title;
  final String content;
  final List<String> bullets;

  const MonthlyInsightSection({
    required this.title,
    required this.content,
    this.bullets = const [],
  });

  factory MonthlyInsightSection.fromJson(Map<String, dynamic> json) {
    final title = json['title'];
    final content = json['content'];
    final bulletsRaw = json['bullets'];
    if (title is! String) {
      throw const FormatException('月度洞察章节字段无效');
    }
    return MonthlyInsightSection(
      title: title,
      content: content is String ? content : '',
      bullets: bulletsRaw is List
          ? bulletsRaw.whereType<String>().toList(growable: false)
          : const [],
    );
  }
}

/// 已保存或刚生成的月报实体。
class MonthlyReportData {
  final String yearMonth;
  final String theme;
  final String quote;
  final String cover;
  final List<MonthlyMoment> moments;
  final List<MonthlyInsightSection> sections;
  final String updatedAt;
  final String rawMarkdown;

  const MonthlyReportData({
    required this.yearMonth,
    required this.theme,
    required this.quote,
    required this.cover,
    required this.moments,
    required this.sections,
    required this.updatedAt,
    required this.rawMarkdown,
  });

  factory MonthlyReportData.fromJson(Map<String, dynamic> json) {
    final yearMonth = json['yearMonth'];
    if (yearMonth is! String) {
      throw const FormatException('月报数据缺少 yearMonth');
    }
    final momentsRaw = json['moments'] as List? ?? const [];
    final sectionsRaw = json['sections'] as List? ?? const [];
    return MonthlyReportData(
      yearMonth: yearMonth,
      theme: json['theme'] as String? ?? '',
      quote: json['quote'] as String? ?? '',
      cover: json['cover'] as String? ?? '',
      moments: momentsRaw
          .whereType<Map<String, dynamic>>()
          .map(MonthlyMoment.fromJson)
          .toList(growable: false),
      sections: sectionsRaw
          .whereType<Map<String, dynamic>>()
          .map(MonthlyInsightSection.fromJson)
          .toList(growable: false),
      updatedAt: json['updatedAt'] as String? ?? '',
      rawMarkdown: json['rawMarkdown'] as String? ?? '',
    );
  }
}

/// `/api/v1/reports/monthly/:yearMonth` 响应。
class MonthlyReportResponse {
  final String yearMonth;
  final bool exists;
  final int diaryCount;
  final List<String> availableMonths;
  final List<String> yearlyReportMonths;
  final List<MonthlyHabitStat> habitSummary;
  final MonthlyReportData? report;

  const MonthlyReportResponse({
    required this.yearMonth,
    required this.exists,
    required this.diaryCount,
    required this.availableMonths,
    required this.yearlyReportMonths,
    required this.habitSummary,
    required this.report,
  });

  int get year => int.parse(yearMonth.split('-').first);
  int get month => int.parse(yearMonth.split('-').last);

  factory MonthlyReportResponse.fromJson(Map<String, dynamic> json) {
    final yearMonth = json['yearMonth'];
    final exists = json['exists'];
    final diaryCount = json['diaryCount'];
    if (yearMonth is! String || exists is! bool || diaryCount is! num) {
      throw const FormatException('月报响应格式无效');
    }
    final availableRaw = json['availableMonths'] as List? ?? const [];
    final yearlyRaw = json['yearlyReportMonths'] as List? ?? const [];
    final habitRaw = json['habitSummary'] as List? ?? const [];
    final reportRaw = json['report'];
    return MonthlyReportResponse(
      yearMonth: yearMonth,
      exists: exists,
      diaryCount: diaryCount.toInt(),
      availableMonths: availableRaw.whereType<String>().toList(growable: false),
      yearlyReportMonths: yearlyRaw.whereType<String>().toList(growable: false),
      habitSummary: habitRaw
          .whereType<Map<String, dynamic>>()
          .map(MonthlyHabitStat.fromJson)
          .toList(growable: false),
      report: reportRaw is Map<String, dynamic>
          ? MonthlyReportData.fromJson(reportRaw)
          : null,
    );
  }
}

/// 带图瞬间候选素材。
class MonthlyPhotoCandidate {
  final String date;
  final String filename;
  final String snippet;

  const MonthlyPhotoCandidate({
    required this.date,
    required this.filename,
    required this.snippet,
  });

  factory MonthlyPhotoCandidate.fromJson(Map<String, dynamic> json) {
    final date = json['date'];
    final filename = json['filename'];
    final snippet = json['snippet'];
    if (date is! String || filename is! String) {
      throw const FormatException('图片候选字段无效');
    }
    return MonthlyPhotoCandidate(
      date: date,
      filename: filename,
      snippet: snippet is String ? snippet : '',
    );
  }
}

/// 前序月份已存月报摘要。
class PreviousMonthlyReportSummary {
  final String yearMonth;
  final String content;

  const PreviousMonthlyReportSummary({
    required this.yearMonth,
    required this.content,
  });

  factory PreviousMonthlyReportSummary.fromJson(Map<String, dynamic> json) {
    final ym = json['yearMonth'];
    final content = json['content'];
    if (ym is! String || content is! String) {
      throw const FormatException('前序月报摘要字段无效');
    }
    return PreviousMonthlyReportSummary(yearMonth: ym, content: content);
  }
}

/// AI 生成月度洞察的聚合素材包。
class MonthlyReportSource {
  final String yearMonth;
  final int diaryCount;
  final List<MonthlyHabitStat> habitSummary;
  final String entriesText;
  final List<MonthlyPhotoCandidate> photoCandidates;
  final List<PreviousMonthlyReportSummary> previousReports;

  const MonthlyReportSource({
    required this.yearMonth,
    required this.diaryCount,
    required this.habitSummary,
    required this.entriesText,
    required this.photoCandidates,
    required this.previousReports,
  });

  factory MonthlyReportSource.fromJson(Map<String, dynamic> json) {
    final yearMonth = json['yearMonth'];
    final diaryCount = json['diaryCount'];
    if (yearMonth is! String || diaryCount is! num) {
      throw const FormatException('月报素材响应无效');
    }
    final habitRaw = json['habitSummary'] as List? ?? const [];
    final photoRaw = json['photoCandidates'] as List? ?? const [];
    final prevRaw = json['previousReports'] as List? ?? const [];
    return MonthlyReportSource(
      yearMonth: yearMonth,
      diaryCount: diaryCount.toInt(),
      habitSummary: habitRaw
          .whereType<Map<String, dynamic>>()
          .map(MonthlyHabitStat.fromJson)
          .toList(growable: false),
      entriesText: json['entriesText'] as String? ?? '',
      photoCandidates: photoRaw
          .whereType<Map<String, dynamic>>()
          .map(MonthlyPhotoCandidate.fromJson)
          .toList(growable: false),
      previousReports: prevRaw
          .whereType<Map<String, dynamic>>()
          .map(PreviousMonthlyReportSummary.fromJson)
          .toList(growable: false),
    );
  }
}
