import 'dart:math';

import '../models/diary_document.dart';
import '../models/gallery_result.dart';
import '../models/memory_entry.dart';
import '../services/api_client.dart';
import '../services/markdown_parser.dart';

class PastMemoryService {
  final ApiClient _apiClient;

  /// 缓存：key = 'YYYY-MM'，value = 该月有内容的日期列表（已解析的 DiaryDocument）
  final Map<String, _CachedMonth> _monthCache = {};

  /// 缓存：key = 'YYYY-MM-DD'，value = MemoryEntry（已计算的卡片数据）
  final Map<String, MemoryEntry> _entryCache = {};

  int? _generation;
  DateTime? _cachedAt;
  PastMemoryService(this._apiClient);

  void _checkCache() {
    final now = _apiClient.readingCache.now();
    if (_generation != _apiClient.readingCache.dataGeneration ||
        _cachedAt == null ||
        now.difference(_cachedAt!) >= const Duration(minutes: 5)) {
      _monthCache.clear();
      _entryCache.clear();
      _generation = _apiClient.readingCache.dataGeneration;
      _cachedAt = now;
    }
  }

  // ── 公开方法 ──

  /// 获取「今天曾经发生过」的候选记忆。
  /// 候选顺序：去年同月同日 → 上个月同日 → 7 天前。
  /// 返回第一个真实有内容的条目，或 null。
  Future<MemoryEntry?> getTodayHistory({
    bool requireRandomWalkEligible = false,
  }) async {
    _checkCache();
    final generation = _apiClient.readingCache.dataGeneration;
    final now = DateTime.now();
    final candidates = <DateTime>[
      _safeDate(now.year - 1, now.month, now.day),
      _safeDate(now.year, now.month - 1, now.day),
      now.subtract(const Duration(days: 7)),
    ];

    for (final candidate in candidates) {
      if (generation != _apiClient.readingCache.dataGeneration) return null;
      if (candidate.isAfter(now) || _isSameDay(candidate, now)) continue;
      final dateKey = _dateKey(candidate);
      final cached = _entryCache[dateKey];
      final entry = cached ?? await _loadMemoryEntry(candidate);
      if (generation != _apiClient.readingCache.dataGeneration) return null;
      if (entry == null) continue;
      final accepted = requireRandomWalkEligible
          ? entry.isEligibleForRandomWalk
          : entry.hasAnyContent;
      if (accepted) return entry;
    }
    return null;
  }

  /// 从最近 2 个月有内容的日期中随机抽取一条记忆。
  /// [excludeDateKeys] 为已显示过的日期 key（'YYYY-MM-DD'），避免重复。
  Future<MemoryEntry?> getRandomMemory({Set<String>? excludeDateKeys}) async {
    _checkCache();
    final now = DateTime.now();
    final candidates = <DateTime>[];

    // 收集最近 2 个月的有内容日期
    for (var offset = 0; offset >= -1; offset--) {
      final targetMonth = DateTime(now.year, now.month + offset, 1);
      final monthKey = _monthKey(targetMonth);

      if (_monthCache.containsKey(monthKey)) {
        candidates.addAll(_monthCache[monthKey]!.datesWithContent);
      } else {
        await _loadMonth(targetMonth);
        if (_monthCache.containsKey(monthKey)) {
          candidates.addAll(_monthCache[monthKey]!.datesWithContent);
        }
      }
    }

    // 过滤今天和已排除的日期
    final available = candidates
        .where(
          (d) =>
              !_isSameDay(d, now) &&
              (excludeDateKeys == null ||
                  !excludeDateKeys.contains(_dateKey(d))),
        )
        .toList();

    if (available.isEmpty) return null;

    // 随机抽取（使用当前时间戳种子）
    available.shuffle();
    final picked = available.first;

    // 尝试从缓存或加载
    if (_entryCache.containsKey(_dateKey(picked))) {
      return _entryCache[_dateKey(picked)];
    }
    return _loadMemoryEntry(picked);
  }

  /// 从已加载的有图日期中随机抽取一条有图有文（小确幸/觉察/随手记）的漫步记忆。
  /// 优先从尚未在 [excludeDateKeys] 中的日期挑选；若全部无效或已看尽，再回退到除
  /// [currentDateKey] 外的其余有图日期。
  Future<MemoryEntry?> pickRandomWalkEntry({
    required List<GalleryDay> galleryDays,
    Set<String> excludeDateKeys = const {},
    String? currentDateKey,
    Random? random,
  }) async {
    _checkCache();
    final generation = _apiClient.readingCache.dataGeneration;
    final photoDays = galleryDays
        .where((day) => day.images.isNotEmpty)
        .toList(growable: false);
    if (photoDays.isEmpty) return null;

    final rng = random ?? Random();
    final primary = photoDays
        .where(
          (day) => day.date != currentDateKey && !excludeDateKeys.contains(day.date),
        )
        .toList(growable: true);
    final pickedPrimary = await _findEligibleInDays(primary, generation, rng);
    if (pickedPrimary != null ||
        generation != _apiClient.readingCache.dataGeneration) {
      return pickedPrimary;
    }

    final fallback = photoDays
        .where(
          (day) => day.date != currentDateKey && excludeDateKeys.contains(day.date),
        )
        .toList(growable: true);
    return _findEligibleInDays(fallback, generation, rng);
  }

  Future<MemoryEntry?> _findEligibleInDays(
    List<GalleryDay> days,
    int generation,
    Random random,
  ) async {
    if (days.isEmpty) return null;
    days.shuffle(random);
    const maxFetchAttempts = 30;
    var fetches = 0;

    for (final day in days) {
      if (generation != _apiClient.readingCache.dataGeneration) return null;
      final parsedDate = DateTime.tryParse(day.date);
      if (parsedDate == null) continue;
      final cached = _entryCache[day.date];
      if (cached != null) {
        final merged = _withVerifiedImages(cached, day.images);
        if (merged.isEligibleForRandomWalk) return merged;
        continue;
      }
      if (fetches >= maxFetchAttempts) break;
      fetches++;
      final date = DateTime(parsedDate.year, parsedDate.month, parsedDate.day);
      final entry = await _loadMemoryEntry(date, verifiedImages: day.images);
      if (generation != _apiClient.readingCache.dataGeneration) return null;
      if (entry != null && entry.isEligibleForRandomWalk) return entry;
    }
    return null;
  }

  // ── 内部方法 ──

  MemoryEntry _withVerifiedImages(
    MemoryEntry entry,
    List<String> verifiedImages,
  ) {
    if (verifiedImages.isEmpty) return entry;
    return MemoryEntry(
      date: entry.date,
      displayDate: entry.displayDate,
      weekday: entry.weekday,
      imageNames: List<String>.unmodifiable(verifiedImages),
      imageCount: verifiedImages.length,
      joyText: entry.joyText,
      reviewText: entry.reviewText,
      quickNoteText: entry.quickNoteText,
      growthText: entry.growthText,
      coachSummary: entry.coachSummary,
      hasAnyContent: true,
    );
  }

  Future<MemoryEntry?> _loadMemoryEntry(
    DateTime date, {
    List<String>? verifiedImages,
  }) async {
    final generation = _apiClient.readingCache.dataGeneration;
    try {
      final diary = await _apiClient.getDiary(date, allowCachedFallback: true);
      if (generation != _apiClient.readingCache.dataGeneration ||
          diary == null ||
          diary.raw.isEmpty) {
        return null;
      }
      final document = const MarkdownParser().parse(diary.raw);
      final entry = _buildMemoryEntry(
        date,
        document,
        verifiedImages: verifiedImages,
      );
      _entryCache[_dateKey(date)] = entry;
      return entry;
    } catch (_) {
      return null;
    }
  }

  MemoryEntry _buildMemoryEntry(
    DateTime date,
    DiaryDocument document, {
    List<String>? verifiedImages,
  }) {
    final imageNames = <String>[];
    final seenImages = <String>{};
    String? joyText;
    String? reviewText;
    String? quickNoteText;
    String? coachSummary;

    for (final section in document.sections) {
      _collectSectionImages(section, imageNames, seenImages);
      switch (section) {
        case HappinessSection():
          joyText ??= _firstSectionText(section);
        case ReviewSection():
          reviewText ??= _firstSectionText(section);
        case QuickNoteSection():
          quickNoteText ??= _firstQuickNoteText(section);
        case CoachSection():
          coachSummary ??= _firstRealMarkdownText(section);
        default:
          break;
      }
    }

    final effectiveImages = (verifiedImages != null && verifiedImages.isNotEmpty)
        ? List<String>.unmodifiable(verifiedImages)
        : List<String>.unmodifiable(imageNames);
    final growthText = reviewText ?? quickNoteText;
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    final hasAny =
        effectiveImages.isNotEmpty ||
        joyText != null ||
        reviewText != null ||
        quickNoteText != null ||
        coachSummary != null;

    return MemoryEntry(
      date: date,
      displayDate: '${date.month}月${date.day}日',
      weekday: '星期${weekdays[date.weekday - 1]}',
      imageNames: effectiveImages,
      imageCount: effectiveImages.length,
      joyText: joyText,
      reviewText: reviewText,
      quickNoteText: quickNoteText,
      growthText: growthText,
      coachSummary: hasAny ? coachSummary : null,
      hasAnyContent: hasAny,
    );
  }

  void _collectSectionImages(
    DiarySection section,
    List<String> imageNames,
    Set<String> seenImages,
  ) {
    void addAllPhotos(Iterable<DiaryPhoto> photos) {
      for (final photo in photos) {
        if (photo.filename.isNotEmpty && seenImages.add(photo.filename)) {
          imageNames.add(photo.filename);
        }
      }
    }

    if (section is MediaSection) {
      addAllPhotos(section.photos);
    } else if (section is HappinessSection) {
      for (final content in section.contents.whereType<TimelineContent>()) {
        addAllPhotos(content.photos);
      }
    } else if (section is QuickNoteSection) {
      for (final note in section.notes) {
        addAllPhotos(note.photos);
      }
    }
  }

  Future<void> _loadMonth(DateTime month) async {
    final key = _monthKey(month);
    if (_monthCache.containsKey(key)) return;

    final generation = _apiClient.readingCache.dataGeneration;
    try {
      final result = await _apiClient.fetchHistoryMonth(
        month.year,
        month.month,
      );
      if (generation != _apiClient.readingCache.dataGeneration) return;
      final datesWithContent = <DateTime>[];
      for (final day in result.diaries) {
        if (day.hasContent) {
          final parts = day.date.split('-');
          if (parts.length == 3) {
            final d = DateTime(
              int.parse(parts[0]),
              int.parse(parts[1]),
              int.parse(parts[2]),
            );
            datesWithContent.add(d);
          }
        }
      }
      _monthCache[key] = _CachedMonth(datesWithContent: datesWithContent);
    } catch (_) {
      _monthCache.remove(key);
    }
  }

  // ── 辅助 ──

  /// 安全构造日期，处理月底/闰年溢出。
  DateTime _safeDate(int year, int month, int day) {
    // 先用原始值构造，如果 day 被自动调整说明溢出了
    final raw = DateTime(year, month, day);
    if (raw.day != day) {
      // 溢出：使用该月最后一天
      return DateTime(year, month + 1, 0);
    }
    return raw;
  }

  static String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _monthKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}';

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String? _firstSectionText(DiarySection section) {
    for (final content in section.contents) {
      if (content is TimelineContent && _isRealContent(content.text)) {
        final cleaned = _cleanForCard(content.text);
        if (cleaned != null) return cleaned;
      }
    }
    return _firstMarkdownSnippet(section);
  }

  static String? _firstQuickNoteText(QuickNoteSection section) {
    for (final note in section.notes) {
      if (_isRealContent(note.content)) {
        final cleaned = _cleanForCard(note.content);
        if (cleaned != null) return cleaned;
      }
    }
    return _firstMarkdownSnippet(section);
  }

  static String? _firstMarkdownSnippet(DiarySection section) {
    for (final content in section.contents) {
      if (content is MarkdownContent &&
          content.hasRealContent &&
          _isRealContent(content.text)) {
        final cleaned = _cleanForCard(content.text);
        if (cleaned != null) return cleaned;
      }
    }
    return null;
  }

  static String? _firstRealMarkdownText(DiarySection section) {
    for (final content in section.contents) {
      if (content is MarkdownContent) {
        final text = content.text.trim();
        if (text.isNotEmpty && !text.startsWith('<!--') && text != '-') {
          return _truncate(text, 100);
        }
      }
    }
    return null;
  }

  static bool _isRealContent(String text) {
    final trimmed = text.trim();
    return trimmed.isNotEmpty &&
        trimmed != '内容 #标签' &&
        trimmed != '-' &&
        !trimmed.startsWith('<!--');
  }

  static String? _cleanForCard(String text) {
    var cleaned = text.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    cleaned = cleaned.replaceAll(RegExp(r'!\[\[[^\]]*\]\]'), '');
    cleaned = cleaned.replaceFirst(RegExp(r'^\s*-\s+'), '');
    cleaned = cleaned.replaceFirst(RegExp(r'^\s*\*\*\d{2}:\d{2}\*\*\s*'), '');
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty || cleaned == '-' || cleaned == '内容 #标签') {
      return null;
    }
    return _truncate(cleaned, 140);
  }

  static String _truncate(String text, int maxLen) {
    if (text.length <= maxLen) return text;
    return '${text.substring(0, maxLen)}…';
  }
}

class _CachedMonth {
  final List<DateTime> datesWithContent;
  const _CachedMonth({required this.datesWithContent});
}
