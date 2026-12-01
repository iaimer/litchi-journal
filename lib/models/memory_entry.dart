class MemoryEntry {
  final DateTime date;
  final String displayDate;
  final String weekday;
  final List<String> imageNames;
  final int imageCount;
  final String? joyText;
  final String? reviewText;
  final String? quickNoteText;
  final String? growthText;
  final String? coachSummary;
  final bool hasAnyContent;

  const MemoryEntry({
    required this.date,
    required this.displayDate,
    required this.weekday,
    this.imageNames = const [],
    this.imageCount = 0,
    this.joyText,
    this.reviewText,
    this.quickNoteText,
    this.growthText,
    this.coachSummary,
    this.hasAnyContent = false,
  });

  /// 优先级：小确幸 → 觉察 → 随手记，不使用当日回顾。
  String? get walkSnippet => joyText ?? reviewText ?? quickNoteText;

  bool get isEligibleForRandomWalk =>
      imageNames.isNotEmpty && walkSnippet != null;
}
