import 'diary_module_visual.dart';
import 'markdown_image_boundary.dart';
import 'package:flutter/material.dart';
import 'flora_dialog.dart';
import 'flora_page_route.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../models/diary_document.dart';
import '../models/polish_result.dart';
import '../models/tag_config.dart';
import '../models/tag_settings.dart';
import '../services/failure_messages.dart';
import '../services/api_client.dart';
import '../screens/quick_capture_screen.dart';
import '../theme/app_theme.dart';
import '../theme/diary_reading_style.dart';
import 'entry_type.dart';
import 'diary_section_title.dart';
import 'flora_icon.dart';
import 'journal_section.dart';
import 'section_card.dart';
import 'tag_color_helper.dart';
import 'timeline_action_sheet.dart';
import 'entry_photo_grid.dart';

final _questionHint = RegExp(r'[？?]$|吗[？?]?$');

class GenericSectionCard extends StatelessWidget {
  final bool preserveActionSpace;
  final DiarySection section;
  final Color? accentColor;
  final Future<void> Function(String rawLine)? onTimelineDelete;
  final Future<void> Function(
    String rawLine,
    String content,
    List<String> tags,
    String time,
  )?
  onTimelineEdit;
  final Future<void> Function(
    String rawLine,
    String content,
    List<String> tags,
    String time,
    String? entryId,
  )?
  onTimelineEditWithEntryId;
  final Future<void> Function(QuickCaptureResult result)?
  onTimelineEditCompleted;
  final TagConfig? tagConfig;
  final TagSettings? tagSettings;
  final DateTime? recordDate;
  final Future<PolishResult> Function(String content, EntryType entryType)?
  onPolish;
  final ApiClient? apiClient;
  final QuickCaptureImagePicker? imagePicker;
  final QuickCaptureImageCompressor? imageCompressor;

  const GenericSectionCard({
    super.key,
    required this.section,
    this.preserveActionSpace = false,
    this.accentColor,
    this.onTimelineDelete,
    this.onTimelineEdit,
    this.onTimelineEditWithEntryId,
    this.onTimelineEditCompleted,
    this.tagConfig,
    this.tagSettings,
    this.recordDate,
    this.onPolish,
    this.apiClient,
    this.imagePicker,
    this.imageCompressor,
  });

  @override
  Widget build(BuildContext context) {
    if (section.isEmpty) return const SizedBox.shrink();

    final journalLayout =
        section is ReviewSection || section is HappinessSection;
    final children = _buildSectionContents(context, journalLayout);
    final effectiveAccent =
        accentColor ?? Theme.of(context).colorScheme.primary;
    final displayTitle = diarySectionDisplayTitle(section);
    if (journalLayout) {
      return JournalSection(
        title: displayTitle,
        icon: DiaryModuleVisual.forType(section.sectionType)?.icon,
        accentColor: effectiveAccent,
        children: children,
      );
    }
    return SectionCard(
      title: displayTitle.isEmpty ? null : displayTitle,
      titleStyle: DiaryReadingStyle.of(context).heading(Theme.of(context)),
      accentColor: effectiveAccent,
      children: children,
    );
  }

  List<Widget> _buildSectionContents(BuildContext context, bool journalLayout) {
    if (_hasCollapsibleCallout(section)) {
      return [_buildCollapsedCallout(context, section)];
    }
    final children = <Widget>[];
    for (int i = 0; i < section.contents.length; i++) {
      final content = section.contents[i];
      if (content is SubSectionContent) {
        if (_subSectionHasContent(section.contents, i)) {
          children.add(_buildSubSectionHeader(context, content.title));
        }
        continue;
      }
      if (_isHappinessSlogan(section, content)) continue;
      _buildContent(
        context,
        content,
        children,
        journalLayout: journalLayout,
        isFirst: i == 0 || section.contents[i - 1] is! TimelineContent,
        isLast:
            i == section.contents.length - 1 ||
            section.contents[i + 1] is! TimelineContent,
      );
    }

    return children;
  }

  static bool _subSectionHasContent(List<DiaryContent> contents, int from) {
    for (int i = from + 1; i < contents.length; i++) {
      final next = contents[i];
      if (next is SubSectionContent) break;
      if (next.hasRealContent) return true;
    }
    return false;
  }

  static bool _hasCollapsibleCallout(DiarySection section) {
    if (section.contents.length != 1) return false;
    final content = section.contents.first;
    if (content is! CalloutContent) return false;
    if (content.body.isNotEmpty) return false;
    return _questionHint.hasMatch(content.title);
  }

  static bool _isHappinessSlogan(DiarySection section, DiaryContent content) {
    if (section is! HappinessSection) return false;
    if (content is! CalloutContent) return false;
    if (content.body.isNotEmpty) return false;
    if (content.type != 'success') return false;
    return content.title.contains('值得感恩');
  }

  void _buildContent(
    BuildContext context,
    DiaryContent content,
    List<Widget> widgets, {
    required bool journalLayout,
    required bool isFirst,
    required bool isLast,
  }) {
    switch (content) {
      case CalloutContent():
        widgets.add(_buildCallout(context, content));
      case CheckboxContent():
        widgets.add(_buildCheckbox(context, content));
      case TimelineContent():
        widgets.add(_buildEntryRow(content, journalLayout, isFirst, isLast));
      case MarkdownContent():
        widgets.add(
          MarkdownBody(
            sizedImageBuilder: (config) => markdownImageBoundary(
              config.uri,
              config.title,
              config.alt,
              apiClient,
            ),
            onTapLink: ignoreMarkdownLink,
            data: content.text,
            selectable: true,
            styleSheet: _baseStyleSheet(context),
          ),
        );
      case SubSectionContent():
        break;
      default:
        break;
    }
  }

  Widget _buildEntryRow(
    TimelineContent content,
    bool journalLayout,
    bool isFirst,
    bool isLast,
  ) => _EditableEntryRow(
    content: content,
    preserveActionSpace: preserveActionSpace,
    onDelete: onTimelineDelete,
    onEdit: onTimelineEdit,
    onEditWithEntryId: onTimelineEditWithEntryId,
    onEditCompleted: onTimelineEditCompleted,
    tagConfig: tagConfig,
    tagSettings: tagSettings,
    accentColor: accentColor,
    recordDate: recordDate,
    entryType: _entryTypeForSection(section),
    onPolish: onPolish,
    apiClient: apiClient,
    imagePicker: imagePicker,
    imageCompressor: imageCompressor,
    journalLayout: journalLayout,
    isFirst: isFirst,
    isLast: isLast,
  );

  EntryType? _entryTypeForSection(DiarySection section) {
    if (section is ReviewSection) return EntryType.reflection;
    if (section is HappinessSection) return EntryType.happiness;
    return null;
  }

  MarkdownStyleSheet _baseStyleSheet(BuildContext context, {Color? textColor}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final quoteAccentColor = accentColor ?? theme.colorScheme.primary;
    final quoteTextColor =
        textColor ?? _readableAccentText(quoteAccentColor, isDark);
    final quoteBackground = quoteAccentColor.withAlpha(isDark ? 26 : 18);
    final quoteBorderColor = quoteAccentColor.withAlpha(isDark ? 120 : 92);
    var sheet = DiaryReadingStyle.of(context)
        .markdown(theme)
        .copyWith(
          blockquote: DiaryReadingStyle.of(
            context,
          ).body(theme).copyWith(color: quoteTextColor),
          blockquotePadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          blockquoteDecoration: BoxDecoration(
            color: quoteBackground,
            borderRadius: BorderRadius.circular(FloraRadius.sm),
            border: Border(left: BorderSide(color: quoteBorderColor, width: 1)),
          ),
          horizontalRuleDecoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: theme.dividerColor, width: 1),
            ),
          ),
        );
    if (textColor != null) {
      sheet = sheet.copyWith(
        p: sheet.p?.copyWith(color: textColor),
        h1: sheet.h1?.copyWith(color: textColor),
        h2: sheet.h2?.copyWith(color: textColor),
        h3: sheet.h3?.copyWith(color: textColor),
      );
    }
    return sheet;
  }

  Color _readableAccentText(Color color, bool isDark) {
    final hsl = HSLColor.fromColor(color);
    final lightness = isDark
        ? hsl.lightness.clamp(0.72, 0.86).toDouble()
        : hsl.lightness.clamp(0.26, 0.36).toDouble();
    return hsl.withLightness(lightness).toColor();
  }

  Widget _buildSubSectionHeader(BuildContext context, String title) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(title, style: DiaryReadingStyle.of(context).heading(theme)),
    );
  }

  Widget _buildCallout(BuildContext context, CalloutContent content) {
    final theme = Theme.of(context);
    final (icon, color, bgColor) = _calloutStyle(theme, content.type);

    final bodyText = content.body.join('\n');
    final hasBody = bodyText.trim().isNotEmpty;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(FloraRadius.sm),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (content.title.isNotEmpty)
            Row(
              children: [
                FloraIcon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: MarkdownBody(
                    sizedImageBuilder: (config) => markdownImageBoundary(
                      config.uri,
                      config.title,
                      config.alt,
                      apiClient,
                    ),
                    onTapLink: ignoreMarkdownLink,
                    data: content.title,
                    selectable: true,
                    styleSheet: DiaryReadingStyle.of(context)
                        .markdown(theme)
                        .copyWith(
                          blockSpacing: 0,
                          p: DiaryReadingStyle.of(
                            context,
                          ).heading(theme).copyWith(color: color),
                          strong: DiaryReadingStyle.of(context)
                              .heading(theme)
                              .copyWith(
                                fontWeight: FontWeight.bold,
                                color: color,
                              ),
                        ),
                  ),
                ),
              ],
            ),
          if (hasBody) ...[
            if (content.title.isNotEmpty) const SizedBox(height: 4),
            MarkdownBody(
              sizedImageBuilder: (config) => markdownImageBoundary(
                config.uri,
                config.title,
                config.alt,
                apiClient,
              ),
              onTapLink: ignoreMarkdownLink,
              data: bodyText,
              selectable: true,
              styleSheet: _baseStyleSheet(context, textColor: color),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCollapsedCallout(BuildContext context, DiarySection section) {
    final content = section.contents.first as CalloutContent;
    final theme = Theme.of(context);
    final (icon, color, bgColor) = _calloutStyle(theme, content.type);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(FloraRadius.sm),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        children: [
          FloraIcon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: MarkdownBody(
              sizedImageBuilder: (config) => markdownImageBoundary(
                config.uri,
                config.title,
                config.alt,
                apiClient,
              ),
              onTapLink: ignoreMarkdownLink,
              data: content.title,
              selectable: true,
              styleSheet: DiaryReadingStyle.of(context)
                  .markdown(theme)
                  .copyWith(
                    blockSpacing: 0,
                    p: DiaryReadingStyle.of(context)
                        .body(theme)
                        .copyWith(color: color, fontStyle: FontStyle.italic),
                    strong: DiaryReadingStyle.of(context)
                        .body(theme)
                        .copyWith(
                          color: color,
                          fontStyle: FontStyle.italic,
                          fontWeight: FontWeight.bold,
                        ),
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCheckbox(BuildContext context, CheckboxContent content) {
    return _buildCheckRow(context, content.checked, content.text);
  }

  Widget _buildCheckRow(BuildContext context, bool checked, String text) {
    final theme = Theme.of(context);
    final icon = checked
        ? FloraIcons.checkboxChecked
        : FloraIcons.checkboxUnchecked;
    final color = checked ? AppColors.success : theme.disabledColor;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          FloraIcon(icon, size: 20, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: DiaryReadingStyle.of(context).body(theme)),
          ),
        ],
      ),
    );
  }

  (String, Color, Color) _calloutStyle(ThemeData theme, String type) {
    final isDark = theme.brightness == Brightness.dark;
    Color softBackground(Color color) {
      return Color.alphaBlend(
        color.withAlpha(isDark ? 42 : 24),
        theme.colorScheme.surfaceContainerHighest,
      );
    }

    final calloutColors =
        theme.extension<AppCalloutColors>() ??
        (isDark ? AppCalloutColors.dark : AppCalloutColors.light);

    switch (type) {
      case 'quote':
        final color = theme.colorScheme.onSurfaceVariant;
        return (FloraIcons.calloutQuote, color, softBackground(color));
      case 'tip':
        final color = theme.colorScheme.primary;
        return (FloraIcons.calloutTip, color, softBackground(color));
      case 'note':
      case 'info':
        return (
          FloraIcons.calloutInfo,
          calloutColors.info,
          softBackground(calloutColors.info),
        );
      case 'warning':
      case 'caution':
        return (
          FloraIcons.calloutWarning,
          calloutColors.warning,
          softBackground(calloutColors.warning),
        );
      case 'danger':
      case 'error':
        return (
          FloraIcons.calloutError,
          theme.colorScheme.error,
          softBackground(theme.colorScheme.error),
        );
      case 'success':
      case 'done':
        return (
          FloraIcons.calloutSuccess,
          calloutColors.success,
          softBackground(calloutColors.success),
        );
      case 'example':
        return (
          FloraIcons.calloutCode,
          calloutColors.example,
          softBackground(calloutColors.example),
        );
      default:
        return (
          FloraIcons.calloutInfo,
          calloutColors.info,
          softBackground(calloutColors.info),
        );
    }
  }
}

class _EditableEntryRow extends StatefulWidget {
  final bool preserveActionSpace;
  final TimelineContent content;
  final Future<void> Function(String rawLine)? onDelete;
  final Future<void> Function(
    String rawLine,
    String content,
    List<String> tags,
    String time,
  )?
  onEdit;
  final Future<void> Function(
    String rawLine,
    String content,
    List<String> tags,
    String time,
    String? entryId,
  )?
  onEditWithEntryId;
  final Future<void> Function(QuickCaptureResult result)? onEditCompleted;
  final TagConfig? tagConfig;
  final TagSettings? tagSettings;
  final Color? accentColor;
  final DateTime? recordDate;
  final EntryType? entryType;
  final Future<PolishResult> Function(String content, EntryType entryType)?
  onPolish;
  final bool journalLayout;
  final bool isFirst;
  final bool isLast;
  final ApiClient? apiClient;
  final QuickCaptureImagePicker? imagePicker;
  final QuickCaptureImageCompressor? imageCompressor;

  const _EditableEntryRow({
    required this.content,
    this.preserveActionSpace = false,
    this.onDelete,
    this.onEdit,
    this.onEditWithEntryId,
    this.onEditCompleted,
    this.tagConfig,
    this.tagSettings,
    this.accentColor,
    this.recordDate,
    this.entryType,
    this.onPolish,
    this.journalLayout = false,
    this.isFirst = false,
    this.isLast = false,
    this.apiClient,
    this.imagePicker,
    this.imageCompressor,
  });

  @override
  State<_EditableEntryRow> createState() => _EditableEntryRowState();
}

class _EditableEntryRowState extends State<_EditableEntryRow> {
  bool _busy = false;

  bool get _showActions =>
      (widget.onEdit != null ||
          widget.onEditWithEntryId != null ||
          widget.onDelete != null) &&
      !_busy;

  Future<void> _confirmDelete() async {
    final source = widget;
    final confirmed = await showFloraDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text(
          widget.content.photos.isEmpty
              ? '确定删除这条记录吗？'
              : '同时删除关联的 ${widget.content.photos.length} 张照片，确定继续吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    if (!mounted || source.onDelete == null) return;

    setState(() => _busy = true);
    try {
      await source.onDelete!(source.content.rawLine);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(writeFailureMessage(error, fallback: '删除失败，请稍后重试')),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openEdit() async {
    final entryType = widget.entryType;
    final source = widget;
    if ((widget.onEdit == null && widget.onEditWithEntryId == null) ||
        entryType == null) {
      return;
    }
    final result = await Navigator.of(context).push<QuickCaptureResult>(
      FloraPageRoute(
        builder: (_) => QuickCaptureScreen(
          entryType: entryType,
          openedAt: DateTime.now(),
          recordDate: widget.recordDate,
          initialContent: widget.content.text,
          initialTime: widget.content.time,
          initialTags: widget.content.tags,
          initialEntryId: widget.content.entryId,
          initialPhotos: widget.content.photos,
          apiClient: widget.apiClient,
          photoDate: widget.recordDate,
          imagePicker: widget.imagePicker,
          imageCompressor: widget.imageCompressor,
          tagConfig: widget.tagConfig,
          tagSettings: widget.tagSettings,
          onPolish: widget.onPolish,
          onSave: (submission) {
            final save = source.onEditWithEntryId;
            if (save != null) {
              return save(
                source.content.rawLine,
                submission.content,
                submission.tags,
                submission.time,
                submission.entryId,
              );
            }
            return source.onEdit!(
              source.content.rawLine,
              submission.content,
              submission.tags,
              submission.time,
            );
          },
        ),
      ),
    );
    if (!mounted || result == null || result == QuickCaptureResult.discarded) {
      return;
    }
    await widget.onEditCompleted?.call(result);
  }

  Future<void> _openActions() async {
    if (!_showActions) return;
    final action = await showTimelineActionSheet(
      context,
      showEdit: widget.onEdit != null || widget.onEditWithEntryId != null,
      showDelete: widget.onDelete != null,
    );
    if (!mounted) return;
    switch (action) {
      case TimelineAction.edit:
        _openEdit();
      case TimelineAction.delete:
        _confirmDelete();
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accentColor = widget.accentColor ?? theme.colorScheme.primary;

    if (widget.journalLayout) {
      return JournalTimelineRow(
        time: widget.content.time,
        content: widget.content.text,
        tags: widget.content.tags,
        accentColor: accentColor,
        tagConfig: widget.tagConfig,
        isFirst: widget.isFirst,
        isLast: widget.isLast,
        trailing: _buildJournalTrailing(),
        attachment: _buildPhotoGrid(),
      );
    }

    final trailing = _buildJournalTrailing();
    final attachment = _buildPhotoGrid();
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 4, bottom: 4),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: journalTimeColumnWidth(context),
              child: Text(
                widget.content.time,
                style: journalTimeStyle(
                  context,
                ).copyWith(color: moduleTextColor(accentColor, theme)),
              ),
            ),
            _TimelineMarker(color: accentColor),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.content.text,
                    style: DiaryReadingStyle.of(context).body(theme),
                  ),
                  if (attachment != null) ...[
                    const SizedBox(height: FloraSpacing.sm),
                    attachment,
                    if (widget.content.tags.isNotEmpty || trailing != null)
                      const SizedBox(height: FloraSpacing.md),
                  ],
                  if (widget.content.tags.isNotEmpty || trailing != null)
                    Row(
                      children: [
                        if (widget.content.tags.isNotEmpty)
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(
                                top: attachment == null ? FloraSpacing.md : 0,
                              ),
                              child: TagChipList(
                                tags: widget.content.tags,
                                tagConfig: widget.tagConfig,
                                moduleAccentColor: widget.accentColor,
                              ),
                            ),
                          ),
                        ?trailing,
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _buildPhotoGrid() {
    final apiClient = widget.apiClient;
    final date = widget.recordDate;
    if (widget.content.photos.isEmpty || apiClient == null || date == null) {
      return null;
    }
    return EntryPhotoGrid(
      photos: widget.content.photos,
      uploads: const [],
      removedPhotoNames: const {},
      apiClient: apiClient,
      date: date,
    );
  }

  Widget? _buildJournalTrailing() {
    if (!_showActions && !_busy) {
      return widget.preserveActionSpace
          ? const SizedBox.square(dimension: 48)
          : null;
    }
    return JournalEntryActionSlot(
      alignToTags: widget.content.tags.isNotEmpty,
      attachmentAboveTags:
          widget.content.photos.isNotEmpty &&
          widget.apiClient != null &&
          widget.recordDate != null,
      busy: _busy,
      onPressed: _showActions ? _openActions : null,
    );
  }
}

class _TimelineMarker extends StatelessWidget {
  final Color color;

  const _TimelineMarker({required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 2,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: 4,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color.withAlpha(88),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
          Positioned(
            top: 3,
            left: -3,
            child: DecoratedBox(
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: const SizedBox(width: 8, height: 8),
            ),
          ),
        ],
      ),
    );
  }
}
