import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/habit_settings.dart';
import '../models/habit_visual_config.dart';
import '../models/monthly_report.dart';
import '../services/ai_config_repository.dart';
import '../services/api_client.dart';
import '../services/api_config.dart';
import '../services/habit_settings_repository.dart';
import '../services/monthly_accent_color.dart';
import '../services/polisher_service.dart';
import '../theme/app_theme.dart';
import '../theme/diary_reading_style.dart';
import '../widgets/flora_dialog.dart';
import '../widgets/flora_error_state.dart';
import '../widgets/flora_icon.dart';
import '../widgets/flora_origin.dart';
import '../widgets/flora_page_route.dart';
import '../widgets/flora_sheet.dart';
import '../widgets/flora_skeleton.dart';
import '../widgets/flora_success_snackbar.dart';
import '../widgets/habit_icon.dart';
import 'ai_settings_screen.dart';

const _serifFallback = <String>[
  'Songti SC',
  'Noto Serif SC',
  'STSong',
  'Source Han Serif SC',
  'Georgia',
  'serif',
];

/// 杂志风月度洞察专刊页：顶部暖意画报瞬间卡、中间纯分钟习惯本色数据、底部 AI 温柔长文。
class MonthlyReportScreen extends StatefulWidget {
  final ApiClient apiClient;
  final String? initialYearMonth;
  final AIConfigRepository? aiConfigRepo;
  final HabitSettingsRepository? habitSettingsRepo;
  final PolisherService? polisherService;

  const MonthlyReportScreen({
    super.key,
    required this.apiClient,
    this.initialYearMonth,
    this.aiConfigRepo,
    this.habitSettingsRepo,
    this.polisherService,
  });

  @override
  State<MonthlyReportScreen> createState() => _MonthlyReportScreenState();
}

class _MonthlyReportScreenState extends State<MonthlyReportScreen> {
  static const _chineseMonths = <String>[
    '一月',
    '二月',
    '三月',
    '四月',
    '五月',
    '六月',
    '七月',
    '八月',
    '九月',
    '十月',
    '十一月',
    '十二月',
  ];

  late final AIConfigRepository _aiConfigRepo;
  late final HabitSettingsRepository _habitSettingsRepo;
  late final PolisherService _polisherService;
  late String _currentYearMonth;

  final ScrollController _momentsScrollController = ScrollController();
  final Map<String, Future<Uint8List>> _imageFutures = {};

  MonthlyReportResponse? _response;
  HabitSettings _habitSettings = HabitSettings.defaults;
  Color? _accentColor;
  String? _expandedMomentFilename;
  int _activeMomentIndex = 0;

  bool _loading = true;
  bool _generating = false;
  bool _updatingCover = false;
  String? _loadError;
  int _loadSerial = 0;
  int _accentSerial = 0;

  @override
  void initState() {
    super.initState();
    _aiConfigRepo = widget.aiConfigRepo ?? AIConfigRepository();
    _habitSettingsRepo = widget.habitSettingsRepo ?? HabitSettingsRepository();
    _polisherService = widget.polisherService ?? PolisherService();
    _currentYearMonth = widget.initialYearMonth ?? _defaultYearMonth();
    _momentsScrollController.addListener(_onMomentsScroll);
    _initLoad();
  }

  @override
  void dispose() {
    _loadSerial++;
    _accentSerial++;
    _momentsScrollController
      ..removeListener(_onMomentsScroll)
      ..dispose();
    if (widget.polisherService == null) {
      _polisherService.dispose();
    }
    super.dispose();
  }

  static String _defaultYearMonth() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}';
  }

  static String _shiftYearMonth(String yearMonth, int deltaMonths) {
    final parts = yearMonth.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final shifted = DateTime(year, month + deltaMonths, 1);
    return '${shifted.year}-${shifted.month.toString().padLeft(2, '0')}';
  }

  bool get _canGoNextMonth {
    final maxYm = _defaultYearMonth();
    return _currentYearMonth.compareTo(maxYm) < 0;
  }

  Future<void> _initLoad() async {
    final habitSettings = await _habitSettingsRepo.load();
    if (!mounted) return;
    _habitSettings = habitSettings;
    await _loadMonth(_currentYearMonth);
  }

  Future<void> _loadMonth(String yearMonth) async {
    final serial = ++_loadSerial;
    _accentSerial++;
    final brightness = Theme.of(context).brightness;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;

    setState(() {
      _currentYearMonth = yearMonth;
      _response = null;
      _loading = true;
      _loadError = null;
      _expandedMomentFilename = null;
      _activeMomentIndex = 0;
      _imageFutures.clear();
      _accentColor = MonthlyAccentColor.fallbackFor(brightness);
    });

    try {
      final res = await widget.apiClient.getMonthlyReport(yearMonth);
      if (!mounted || serial != _loadSerial) return;
      setState(() {
        _response = res;
        _loading = false;
      });
      if (_momentsScrollController.hasClients) {
        _momentsScrollController.jumpTo(0);
      }
      _refreshAccentFromCover(
        res.report,
        brightness: brightness,
        background: scaffoldBg,
      );
    } on ApiException catch (e) {
      if (!mounted || serial != _loadSerial) return;
      setState(() {
        _loading = false;
        _loadError = e.message;
      });
    } catch (_) {
      if (!mounted || serial != _loadSerial) return;
      setState(() {
        _loading = false;
        _loadError = '月度洞察加载失败，请重试';
      });
    }
  }

  Future<void> _refreshAccentFromCover(
    MonthlyReportData? report, {
    required Brightness brightness,
    required Color background,
  }) async {
    final accentSerial = ++_accentSerial;
    final fallback = MonthlyAccentColor.fallbackFor(brightness);
    if (report == null || report.moments.isEmpty) {
      if (mounted && accentSerial == _accentSerial) {
        setState(() => _accentColor = fallback);
      }
      return;
    }

    final coverName = report.cover.isNotEmpty
        ? report.cover
        : report.moments.first.filename;
    try {
      final bytes = await _imageFutureFor(coverName);
      final extracted = await MonthlyAccentColor.extractFromImageBytes(
        bytes,
        brightness: brightness,
        background: background,
      );
      if (!mounted || accentSerial != _accentSerial) return;
      setState(() => _accentColor = extracted);
    } catch (_) {
      if (!mounted || accentSerial != _accentSerial) return;
      setState(() => _accentColor = fallback);
    }
  }

  Future<Uint8List> _imageFutureFor(String filename) {
    final parts = _currentYearMonth.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final cacheKey = '$year-$month/$filename';
    return _imageFutures.putIfAbsent(
      cacheKey,
      () => widget.apiClient
          .fetchRenderedDiaryImage(
            year: year,
            month: month,
            imageName: filename,
            maxWidth: 480,
          )
          .catchError((Object error, StackTrace stack) {
        _imageFutures.remove(cacheKey);
        Error.throwWithStackTrace(error, stack);
      }),
    );
  }

  void _onMomentsScroll() {
    final report = _response?.report;
    if (report == null || report.moments.isEmpty) return;
    if (!_momentsScrollController.hasClients) return;
    const step = 154.0 + 12.0;
    final nextIdx = (_momentsScrollController.offset / step)
        .round()
        .clamp(0, report.moments.length - 1);
    if (nextIdx != _activeMomentIndex) {
      setState(() => _activeMomentIndex = nextIdx);
    }
  }

  Future<void> _generateOrRefreshReport() async {
    if (_generating || _updatingCover) return;
    final aiConfig = await _aiConfigRepo.loadAIConfig();
    if (!mounted) return;
    if (!aiConfig.isUsable) {
      _promptConfigureAI();
      return;
    }

    if (_response?.exists == true && _response?.report != null) {
      final confirmed = await showFloraDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('重新整理本月洞察？'),
          content: const Text('将基于本月日记重新生成并覆盖当前的月度洞察与留存瞬间。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('重新整理'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    final targetMonth = _currentYearMonth;
    final serial = _loadSerial;
    setState(() => _generating = true);

    try {
      final source = await widget.apiClient.getMonthlyReportSource(targetMonth);
      if (!mounted || serial != _loadSerial) return;
      if (source.entriesText.trim().isEmpty && source.photoCandidates.isEmpty) {
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(const SnackBar(content: Text('本月尚无足够记录可供整理')));
        return;
      }

      final generated = await _polisherService.generateMonthlyInsight(
        config: aiConfig,
        source: source,
      );
      if (!mounted || serial != _loadSerial) return;

      final saved = await widget.apiClient.saveMonthlyReport(
        targetMonth,
        generated.rawMarkdown,
      );
      if (!mounted || serial != _loadSerial) return;

      MonthlyReportResponse nextResponse;
      try {
        nextResponse = await widget.apiClient.getMonthlyReport(targetMonth);
      } catch (_) {
        final prev = _response;
        final nextYears = <String>{
          ...(prev?.yearlyReportMonths ?? const <String>[]),
          targetMonth,
        }.toList()
          ..sort();
        nextResponse = MonthlyReportResponse(
          yearMonth: targetMonth,
          exists: true,
          diaryCount: source.diaryCount,
          availableMonths: prev?.availableMonths ?? [targetMonth],
          yearlyReportMonths: nextYears,
          habitSummary: source.habitSummary,
          report: saved,
        );
      }
      if (!mounted || serial != _loadSerial) return;

      setState(() {
        _response = nextResponse;
        _activeMomentIndex = 0;
        _expandedMomentFilename = null;
      });
      if (_momentsScrollController.hasClients) {
        _momentsScrollController.jumpTo(0);
      }
      _refreshAccentFromCover(
        saved,
        brightness: Theme.of(context).brightness,
        background: Theme.of(context).scaffoldBackgroundColor,
      );
      showFloraSuccessSnackBar(context, '月度洞察已保存');
    } catch (error) {
      if (!mounted || serial != _loadSerial) return;
      final message = error is ApiException
          ? error.message
          : PolisherService.readableMonthlyError(error);
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _setCoverMoment(MonthlyMoment moment) async {
    if (_updatingCover || _generating) return;
    final report = _response?.report;
    if (report == null) return;
    final currentCover = report.cover.isNotEmpty
        ? report.cover
        : (report.moments.isNotEmpty ? report.moments.first.filename : '');
    if (moment.filename == currentCover) return;

    final targetMonth = _currentYearMonth;
    final serial = _loadSerial;
    setState(() => _updatingCover = true);
    try {
      final updated = await widget.apiClient.updateMonthlyReportCover(
        targetMonth,
        moment.filename,
      );
      if (!mounted || serial != _loadSerial) return;
      final prev = _response!;
      setState(() {
        _response = MonthlyReportResponse(
          yearMonth: prev.yearMonth,
          exists: true,
          diaryCount: prev.diaryCount,
          availableMonths: prev.availableMonths,
          yearlyReportMonths: prev.yearlyReportMonths,
          habitSummary: prev.habitSummary,
          report: updated,
        );
        _activeMomentIndex = 0;
      });
      if (_momentsScrollController.hasClients) {
        final duration = FloraMotion.fastFor(MediaQuery.of(context));
        if (duration == Duration.zero) {
          _momentsScrollController.jumpTo(0);
        } else {
          unawaited(
            _momentsScrollController.animateTo(
              0,
              duration: duration,
              curve: Curves.easeOutCubic,
            ),
          );
        }
      }
      _refreshAccentFromCover(
        updated,
        brightness: Theme.of(context).brightness,
        background: Theme.of(context).scaffoldBackgroundColor,
      );
    } catch (error) {
      if (!mounted || serial != _loadSerial) return;
      final message = error is ApiException ? error.message : '主图更新失败，请重试';
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _updatingCover = false);
    }
  }

  Future<void> _promptConfigureAI() async {
    final goSettings = await showFloraDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('尚未配置 AI 服务'),
        content: const Text('前往设置开启并配置 AI 服务后，即可为你整理月度洞察。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('前往设置'),
          ),
        ],
      ),
    );
    if (goSettings != true || !mounted) return;
    await Navigator.of(context).push(
      FloraPageRoute(
        builder: (_) => AiSettingsScreen(
          apiConfig: ApiConfig(baseUrl: widget.apiClient.baseUrl, token: ''),
        ),
      ),
    );
  }

  Future<void> _openYearlyOverviewSheet() async {
    final response = _response;
    if (response == null) return;
    final year = response.year;
    final generatedSet = response.yearlyReportMonths.toSet();
    final theme = Theme.of(context);
    final accent =
        _accentColor ?? MonthlyAccentColor.fallbackFor(theme.brightness);

    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final cellExtent = 48.0 + (textScale - 1.0).clamp(0.0, 3.0) * 16.0;

    await showFloraSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: LayoutBuilder(
                    builder: (context, constraints) => Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$year · 这一年',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontFamilyFallback: _serifFallback,
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * 0.35,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              '${generatedSet.length} / 12',
                              maxLines: 1,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(20),
                    gridDelegate:
                        SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      mainAxisExtent: cellExtent,
                    ),
                    itemCount: 12,
                    itemBuilder: (_, idx) {
                      final m = idx + 1;
                      final ym = '$year-${m.toString().padLeft(2, '0')}';
                      final hasReport = generatedSet.contains(ym);
                      final isCurrent = ym == _currentYearMonth;
                      final isFuture = ym.compareTo(_defaultYearMonth()) > 0;
                      final disabled =
                          isFuture || _generating || _updatingCover;
                      return Material(
                        color: isCurrent
                            ? AppColors.primary.withValues(alpha: 0.25)
                            : theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: hasReport ? 0.85 : 0.35),
                        borderRadius: BorderRadius.circular(FloraRadius.md),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(FloraRadius.md),
                          onTap: disabled
                              ? null
                              : () {
                                  Navigator.of(ctx).pop();
                                  if (ym != _currentYearMonth) {
                                    _loadMonth(ym);
                                  }
                                },
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (hasReport) ...[
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: accent,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    Text(
                                      '$m月',
                                      maxLines: 1,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                        fontWeight: isCurrent || hasReport
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: isFuture
                                            ? theme.colorScheme.onSurfaceVariant
                                                .withValues(alpha: 0.45)
                                            : theme.colorScheme.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent =
        _accentColor ?? MonthlyAccentColor.fallbackFor(theme.brightness);
    final report = _response?.report;
    final monthNum = int.tryParse(_currentYearMonth.split('-').last) ?? 1;
    final monthTitle = _chineseMonths[(monthNum - 1).clamp(0, 11)];

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopNav(
              theme,
              hasReport: !_loading && _loadError == null && report != null,
            ),
            Expanded(
              child: _loading
                  ? _buildLoadingSkeleton()
                  : _loadError != null
                  ? Center(
                      child: FloraErrorState(
                        message: _loadError!,
                        onRetry: () => _loadMonth(_currentYearMonth),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.only(bottom: 44),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildTitleBlock(theme, monthTitle, report, accent),
                          if (report != null && report.moments.isNotEmpty)
                            _buildMomentsStage(theme, report),
                          if ((_response?.habitSummary ?? const []).isNotEmpty)
                            _buildHabitsBand(
                              theme,
                              _response!.habitSummary,
                            ),
                          _buildBodySection(theme, accent),
                          if (_response != null)
                            _buildYearlyEntryRow(theme, accent),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopNav(ThemeData theme, {required bool hasReport}) {
    final parts = _currentYearMonth.split('-');
    final label = '${parts[0]} · ${int.tryParse(parts[1]) ?? parts[1]}';
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 48,
              child: FloraOriginIconButton(
                button: IconButton(
                  key: const Key('monthly_report_back'),
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const FloraIcon(FloraIcons.back, size: 20),
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('monthly_prev_month'),
                      tooltip: '上个月',
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                      onPressed: _generating
                          ? null
                          : () => _loadMonth(
                              _shiftYearMonth(_currentYearMonth, -1),
                            ),
                      icon: const FloraIcon(FloraIcons.chevronLeft, size: 18),
                    ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          maxLines: 1,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontFamilyFallback: _serifFallback,
                            fontSize: 15,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.8,
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('monthly_next_month'),
                      tooltip: '下个月',
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                      onPressed: !_canGoNextMonth || _generating
                          ? null
                          : () => _loadMonth(
                              _shiftYearMonth(_currentYearMonth, 1),
                            ),
                      icon: const FloraIcon(FloraIcons.chevronRight, size: 18),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox.square(
              dimension: 48,
              child: hasReport
                  ? IconButton(
                      key: const Key('monthly_regenerate_button'),
                      tooltip: _generating ? '正在整理' : '重新整理',
                      onPressed: _generating ? null : _generateOrRefreshReport,
                      icon: _generating
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.colorScheme.onSurface,
                              ),
                            )
                          : const FloraIcon(FloraIcons.refresh, size: 18),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTitleBlock(
    ThemeData theme,
    String monthTitle,
    MonthlyReportData? report,
    Color accent,
  ) {
    final duration = FloraMotion.standardFor(MediaQuery.of(context));
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 8, 26, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            monthTitle,
            style: theme.textTheme.headlineLarge?.copyWith(
              fontFamilyFallback: _serifFallback,
              fontSize: 34,
              fontWeight: FontWeight.w500,
              height: 1.15,
              letterSpacing: 0.5,
            ),
          ),
          if (report != null && report.theme.isNotEmpty) ...[
            const SizedBox(height: 6),
            AnimatedDefaultTextStyle(
              duration: duration,
              style: TextStyle(
                fontFamilyFallback: _serifFallback,
                fontSize: 16.5,
                fontWeight: FontWeight.w400,
                height: 1.35,
                color: accent,
                letterSpacing: 0.4,
              ),
              child: Text(report.theme),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMomentsStage(ThemeData theme, MonthlyReportData report) {
    final moments = report.moments;
    final coverFilename = report.cover.isNotEmpty
        ? report.cover
        : moments.first.filename;
    final bgColor = theme.scaffoldBackgroundColor;
    final total = moments.length;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final extraCardHeight = (textScale - 1.0).clamp(0.0, 3.0) * 38.0;
    final cardHeight = 178.0 + extraCardHeight;

    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 18),
      child: SizedBox(
        height: 276.0 + extraCardHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 主图作为柔光羽化背景铺在底层
            FutureBuilder<Uint8List>(
              future: _imageFutureFor(coverFilename),
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes == null) {
                  return ColoredBox(color: bgColor);
                }
                return Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => ColoredBox(color: bgColor),
                );
              },
            ),
            // 上下双羽化渐变，融入页面背景色
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.16, 0.36, 0.66, 0.91, 1.0],
                    colors: [
                      bgColor,
                      bgColor.withValues(alpha: 0.72),
                      bgColor.withValues(alpha: 0.14),
                      bgColor.withValues(alpha: 0.06),
                      bgColor.withValues(alpha: 0.84),
                      bgColor,
                    ],
                  ),
                ),
              ),
            ),
            // 右上方细线进度条与计数
            Positioned(
              top: 30,
              right: 26,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 84,
                    height: 2,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.42),
                        borderRadius: BorderRadius.circular(FloraRadius.pill),
                      ),
                      child: Align(
                        alignment: total <= 1
                            ? Alignment.centerLeft
                            : Alignment(
                                -1 + 2 * (_activeMomentIndex / (total - 1)),
                                0,
                              ),
                        child: FractionallySizedBox(
                          widthFactor: 1 / total,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(
                                FloraRadius.pill,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${_activeMomentIndex + 1} / $total',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                      shadows: [
                        Shadow(blurRadius: 4, color: Color(0x55000000)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // 底部悬浮横向卡片轨道
            Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              height: cardHeight + 6,
              child: ListView.separated(
                controller: _momentsScrollController,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 26),
                itemCount: moments.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final moment = moments[index];
                  final isPrimary = moment.filename == coverFilename;
                  final isExpanded = _expandedMomentFilename == moment.filename;
                  return _MomentPosterCard(
                    key: ValueKey('moment_card_${moment.filename}'),
                    moment: moment,
                    height: cardHeight,
                    imageFuture: _imageFutureFor(moment.filename),
                    isPrimary: isPrimary,
                    isExpanded: isExpanded,
                    onTapCard: () {
                      setState(() {
                        _expandedMomentFilename =
                            isExpanded ? null : moment.filename;
                      });
                    },
                    onTapStar: () => _setCoverMoment(moment),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHabitsBand(
    ThemeData theme,
    List<MonthlyHabitStat> stats,
  ) {
    final hairline = theme.dividerColor.withValues(alpha: 0.45);
    final rows = <List<MonthlyHabitStat>>[];
    for (var i = 0; i < stats.length; i += 2) {
      rows.add(stats.sublist(i, (i + 2).clamp(0, stats.length)));
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(26, 0, 26, 26),
      padding: const EdgeInsets.symmetric(vertical: 24),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: hairline, width: 1),
          bottom: BorderSide(color: hairline, width: 1),
        ),
      ),
      child: Column(
        children: [
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < rows[r].length; c++) ...[
                  if (c > 0) const SizedBox(width: 24),
                  Expanded(child: _buildHabitMetricCell(theme, rows[r][c])),
                ],
                if (rows[r].length == 1) const Expanded(child: SizedBox()),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHabitMetricCell(ThemeData theme, MonthlyHabitStat stat) {
    final resolved = _resolveHabitVisual(stat);
    final foreground = MonthlyAccentColor.habitForeground(
      resolved.color,
      background: theme.scaffoldBackgroundColor,
      brightness: theme.brightness,
    );
    final delta = stat.deltaMinutes;
    final calloutColors = theme.extension<AppCalloutColors>();
    final positiveDeltaColor =
        calloutColors?.success ??
        (theme.brightness == Brightness.dark
            ? AppCalloutColors.dark.success
            : AppCalloutColors.light.success);
    final deltaColor = delta == null || delta == 0
        ? null
        : delta > 0
            ? positiveDeltaColor
            : theme.colorScheme.onSurfaceVariant;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${stat.totalMinutes}',
                style: TextStyle(
                  fontFamilyFallback: _serifFallback,
                  fontSize: 38,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                  letterSpacing: -0.5,
                  color: theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '分钟',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w400,
                  height: 1.0,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (delta != null && delta != 0) ...[
                const SizedBox(width: 6),
                Text(
                  delta > 0 ? '+$delta' : '$delta',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.0,
                    color: deltaColor,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            HabitIcon(resolved.icon, size: 15, color: foreground),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                resolved.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamilyFallback: _serifFallback,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: foreground,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  ({String icon, Color color, String name}) _resolveHabitVisual(
    MonthlyHabitStat stat,
  ) {
    if (stat.id == 'language' || stat.id == 'reading') {
      return (
        icon: _habitSettings.iconFor(stat.id),
        color: Color(_habitSettings.colorFor(stat.id)),
        name: _habitSettings.displayNameFor(stat.id),
      );
    }
    final customKey = _habitSettings.customHabitKeyForLabel(stat.id);
    if (customKey != null) {
      return (
        icon: _habitSettings.iconFor(customKey),
        color: Color(_habitSettings.colorFor(customKey)),
        name: _habitSettings.displayNameFor(customKey),
      );
    }
    final fallback = HabitVisualConfig.of(stat.id);
    return (icon: fallback.icon, color: fallback.color, name: stat.name);
  }

  Widget _buildBodySection(ThemeData theme, Color accent) {
    final response = _response;
    final report = response?.report;
    if (response == null) return const SizedBox.shrink();

    if (!response.exists || report == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(26, 8, 26, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (response.diaryCount == 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Text(
                  '这个月还没有日记记录',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              const SizedBox(height: 16),
              ElevatedButton.icon(
                key: const Key('monthly_generate_button'),
                onPressed: _generating ? null : _generateOrRefreshReport,
                icon: _generating
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: theme.colorScheme.onPrimary,
                        ),
                      )
                    : const FloraIcon(FloraIcons.coach, size: 18),
                label: Text(_generating ? '正在整理本月洞察…' : '整理本月洞察'),
              ),
            ],
          ],
        ),
      );
    }

    final readingStyle = DiaryReadingStyle.of(context);
    final bodyStyle = readingStyle.body(theme).copyWith(height: 1.85);
    final headingColor = theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 4, 26, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FloraIcon(FloraIcons.coach, size: 17, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '月度洞察',
                  style: TextStyle(
                    fontFamilyFallback: _serifFallback,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: headingColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (report.quote.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.fromLTRB(14, 2, 0, 2),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: accent, width: 2),
                ),
              ),
              child: Text(
                '“${report.quote}”',
                style: TextStyle(
                  fontFamilyFallback: _serifFallback,
                  fontSize: readingStyle.fontSize,
                  height: 1.75,
                  color: headingColor,
                ),
              ),
            ),
            const SizedBox(height: 26),
          ],
          for (final section in report.sections)
            _buildInsightSection(
              section: section,
              bodyStyle: bodyStyle,
              headingColor: headingColor,
              accent: accent,
            ),
        ],
      ),
    );
  }

  Widget _buildInsightSection({
    required MonthlyInsightSection section,
    required TextStyle bodyStyle,
    required Color headingColor,
    required Color accent,
  }) {
    final paragraphs = _splitParagraphs(section.content);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  section.title,
                  style: TextStyle(
                    fontFamilyFallback: _serifFallback,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                    color: headingColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var p = 0; p < paragraphs.length; p++) ...[
            if (p > 0) const SizedBox(height: 12),
            Text(
              paragraphs[p],
              textAlign: TextAlign.justify,
              style: bodyStyle,
            ),
          ],
          if (section.bullets.isNotEmpty) ...[
            if (paragraphs.isNotEmpty) const SizedBox(height: 10),
            for (var i = 0; i < section.bullets.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 22),
                      child: Text(
                        '${i + 1}.',
                        style: bodyStyle.copyWith(
                          fontFamilyFallback: _serifFallback,
                          fontWeight: FontWeight.w600,
                          color: accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _buildBulletRichText(
                        section.bullets[i],
                        bodyStyle,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  List<String> _splitParagraphs(String raw) {
    return raw
        .split(RegExp(r'\n+'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
  }

  Widget _buildBulletRichText(String raw, TextStyle baseStyle) {
    final boldMatch = RegExp(r'^\*\*(.+?)\*\*(.*)$').firstMatch(raw.trim());
    if (boldMatch == null) {
      return Text(raw, style: baseStyle);
    }
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          TextSpan(
            text: boldMatch.group(1),
            style: baseStyle.copyWith(fontWeight: FontWeight.w600),
          ),
          TextSpan(text: boldMatch.group(2)),
        ],
      ),
    );
  }

  Widget _buildYearlyEntryRow(ThemeData theme, Color accent) {
    final response = _response!;
    final year = response.year;
    final count = response.yearlyReportMonths.length;
    final hairline = theme.dividerColor.withValues(alpha: 0.45);

    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 12, 26, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: hairline, width: 1)),
        ),
        child: InkWell(
          key: const Key('monthly_yearly_entry'),
          borderRadius: BorderRadius.circular(FloraRadius.md),
          onTap: _openYearlyOverviewSheet,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 6,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FloraIcon(
                            FloraIcons.candidateBooks,
                            size: 16,
                            color: accent,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '$year · 这一年',
                              style: TextStyle(
                                fontFamilyFallback: _serifFallback,
                                fontSize: 14.5,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '$count / 12',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: accent,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          FloraIcon(
                            FloraIcons.chevronRight,
                            size: 16,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingSkeleton() {
    return FloraSkeletonRegion(
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            FloraSkeletonBox(width: 120, height: 34),
            SizedBox(height: 10),
            FloraSkeletonBox(width: 160, height: 18),
            SizedBox(height: 24),
            FloraSkeletonBox(width: double.infinity, height: 196, radius: 16),
            SizedBox(height: 28),
            FloraSkeletonBox(width: 220, height: 42),
            SizedBox(height: 28),
            FloraSkeletonBox(width: double.infinity, height: 110),
          ],
        ),
      ),
    );
  }
}

class _MomentPosterCard extends StatelessWidget {
  final MonthlyMoment moment;
  final double height;
  final Future<Uint8List> imageFuture;
  final bool isPrimary;
  final bool isExpanded;
  final VoidCallback onTapCard;
  final VoidCallback onTapStar;

  const _MomentPosterCard({
    super.key,
    required this.moment,
    required this.height,
    required this.imageFuture,
    required this.isPrimary,
    required this.isExpanded,
    required this.onTapCard,
    required this.onTapStar,
  });

  @override
  Widget build(BuildContext context) {
    final duration = FloraMotion.fastFor(MediaQuery.of(context));
    return GestureDetector(
      onTap: onTapCard,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        width: isExpanded ? 218 : 154,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(FloraRadius.lg),
          boxShadow: const [
            BoxShadow(
              blurRadius: 18,
              offset: Offset(0, 8),
              color: Color(0x280F0D0A),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<Uint8List>(
              future: imageFuture,
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes == null) {
                  return const ColoredBox(color: Color(0xFF3A3530));
                }
                return Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) =>
                      const ColoredBox(color: Color(0xFF3A3530)),
                );
              },
            ),
            // 温润暖棕遮罩
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.36, 0.64, 1.0],
                  colors: [
                    Color(0x1E1A1410),
                    Color(0x001A1410),
                    Color(0x571A1410),
                    Color(0xCC1A1410),
                  ],
                ),
              ),
            ),
            // 右上角星标主图切换按钮（保留 48dp 可点击热区）
            Positioned(
              top: 0,
              right: 0,
              child: Semantics(
                button: true,
                label: isPrimary ? '当前主图' : '设为主图',
                child: InkResponse(
                  key: ValueKey('moment_star_${moment.filename}'),
                  onTap: onTapStar,
                  radius: 24,
                  child: SizedBox.square(
                    dimension: 48,
                    child: Center(
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isPrimary
                              ? AppColors.primary
                              : const Color(0x4D141210),
                          border: isPrimary
                              ? null
                              : Border.all(
                                  color: Colors.white.withValues(alpha: 0.34),
                                ),
                        ),
                        child: Center(
                          child: FloraIcon(
                            FloraIcons.candidateStar,
                            size: 13,
                            color: isPrimary
                                ? AppColors.textPrimary
                                : Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 底部温润暖白衬线文案（约束高度避免超大字体缩放溢出）
            Positioned(
              left: 13,
              right: 13,
              top: 44,
              bottom: 13,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      moment.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamilyFallback: _serifFallback,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                        letterSpacing: 0.5,
                        color: Color(0xF5FFFAF4),
                        shadows: [
                          Shadow(blurRadius: 6, color: Color(0x59140E0A)),
                        ],
                      ),
                    ),
                    if (moment.dateLabel.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        moment.dateLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamilyFallback: _serifFallback,
                          fontSize: 11,
                          letterSpacing: 0.8,
                          color: Color(0xC7FFF6EC),
                        ),
                      ),
                    ],
                    if (isExpanded && moment.story.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Flexible(
                        child: SingleChildScrollView(
                          physics: const ClampingScrollPhysics(),
                          child: Text(
                            moment.story,
                            style: const TextStyle(
                              fontFamilyFallback: _serifFallback,
                              fontSize: 12,
                              height: 1.6,
                              letterSpacing: 0.3,
                              color: Color(0xE6FFFAF4),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
