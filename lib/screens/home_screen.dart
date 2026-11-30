import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../widgets/flora_dock.dart';
import '../widgets/flora_page_route.dart';
import '../widgets/flora_app_bar.dart';
import '../widgets/flora_origin.dart';
import '../widgets/flora_glass.dart';

import '../widgets/diary_module_visual.dart';
import '../widgets/flora_icon.dart';
import '../widgets/flora_success_snackbar.dart';
import '../widgets/flora_skeleton.dart';

import '../models/default_tag_config.dart';
import '../models/diary_document.dart';
import '../models/diary_entry.dart';
import '../models/focus_timer.dart';
import '../models/habit_settings.dart';
import '../models/polish_result.dart';
import '../models/quick_capture_submission.dart';
import '../models/tag_config.dart';
import '../models/tag_settings.dart';
import '../screens/focus_timer_screen.dart';
import '../screens/quick_capture_screen.dart';
import '../services/ai_config_repository.dart';
import '../services/api_client.dart';
import '../services/failure_messages.dart';
import '../services/api_config.dart';
import '../services/entry_line_builder.dart';
import '../services/habit_settings_repository.dart';
import '../services/focus_timer_controller.dart';
import '../services/markdown_parser.dart';
import '../services/polisher_service.dart';
import '../services/tag_repository.dart';
import '../services/tag_settings_helper.dart';
import '../theme/app_theme.dart';
import '../widgets/diary_markdown_view.dart';
import '../widgets/diary_display_state.dart';
import '../widgets/tag_color_helper.dart';
import '../widgets/diary_date_title.dart';
import '../widgets/entry_type.dart';
import '../widgets/habit_card.dart';
import '../widgets/habit_icon.dart';
import '../widgets/quick_record_backdrop.dart';
import '../widgets/quick_record_menu.dart';
import '../widgets/reading_cache_status.dart';
import '../widgets/flora_error_state.dart';

typedef TodayImagePicker = QuickCaptureImagePicker;
typedef TodayImageCompressor = QuickCaptureImageCompressor;

class HomeScreen extends StatefulWidget {
  final ApiClient apiClient;
  final PolisherService? polisherService;
  final DateTime Function()? now;
  final HabitSettingsRepository? habitSettingsRepo;
  final TodayImagePicker? imagePicker;
  final TodayImageCompressor? imageCompressor;
  final ValueChanged<ApiConfig>? onApiConfigChanged;
  final bool active;
  final int settingsRevision;

  const HomeScreen({
    super.key,
    required this.apiClient,
    this.polisherService,
    this.now,
    this.habitSettingsRepo,
    this.imagePicker,
    this.imageCompressor,
    this.onApiConfigChanged,
    this.active = true,
    this.settingsRevision = 0,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

String buildCoachDiaryContext(String rawDiary) {
  final sections = <String>[];

  void addSection(String title, List<String> items) {
    if (items.isNotEmpty) {
      sections.addAll(['【$title】', ...items]);
    }
  }

  final document = const MarkdownParser().parse(rawDiary);
  for (final section in document.sections) {
    if (section is QuickNoteSection) {
      addSection('随手记', _recordCoachText(section.contents));
    } else if (section is HappinessSection) {
      addSection('小确幸', _recordCoachText(section.contents));
    } else if (section is AnxietySection) {
      addSection(
        '焦虑时刻',
        section.coachAnswers.where(_isUsableContextLine).toList(),
      );
    } else if (section is ReviewSection) {
      addSection('觉察', _recordCoachText(section.contents));
    }
  }

  return sections.isEmpty ? '今天暂无日记内容' : sections.join('\n');
}

List<String> _recordCoachText(List<DiaryContent> contents) => [
  for (final content in contents)
    if (content is TimelineContent && content.hasRealContent)
      '${content.time} ${content.text} ${content.tags.join(' ')}'.trim()
    else if (content is MarkdownContent && content.hasRealContent)
      content.text,
];

bool _isUsableContextLine(String line) {
  final trimmed = line.trim();
  return trimmed.isNotEmpty &&
      trimmed != '-' &&
      trimmed != '- ' &&
      !trimmed.contains('<!--');
}

class _CoachSaveFailure implements Exception {
  final String message;
  const _CoachSaveFailure(this.message);
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _diaryLoadTimeout = Duration(seconds: 12);
  static const _actionButtonSize = 48.0;

  /// 提示卡与加号之间、加号与 Dock 之间统一 12dp。
  static const _actionSpacing = 12.0;
  static const _viewportGap = 16.0;

  /// 提示卡显示时，操作区从 Dock 上沿到正文视口的总高度。
  static const _actionClearance =
      _actionSpacing + _actionButtonSize + _viewportGap;

  DiaryEntry? _diary;
  DateTime? _diaryDate;
  int _diaryRefreshSerial = 0;
  Future<void>? _latestDiaryRead;
  bool _loading = true;
  String? _error;
  bool _verified = false;
  String? _warmedConnection;
  TagConfig? _tagConfig;
  TagSettings? _tagSettings;
  final _scrollController = ScrollController();
  late final FocusTimerController _focusTimerController;
  bool _focusTimerOpen = false;
  bool _generatingCoach = false;
  String? _coachError;
  int _coachRun = 0;
  final _coachAnchor = GlobalKey();
  final _readingViewportKey = GlobalKey();
  final _homeBodyKey = GlobalKey();
  FloraOrigin? _coachOrigin;
  Rect? _coachTarget;
  int? _coachRevealRun;
  double? _coachScrollTarget;

  bool get _revealingCoach =>
      _coachOrigin != null && _coachRevealRun == _coachRun && widget.active;

  void _resetCoachReveal() {
    _coachOrigin = null;
    _coachTarget = null;
    _coachRevealRun = null;
    _coachScrollTarget = null;
  }

  void _onReadingScroll() {
    if (_coachTarget != null) setState(_resetCoachReveal);
  }

  bool _quickRecordExpanded = false;
  int _menuDismissRevision = 0;
  HabitSettings? _habitSettings;
  Set<String> _activeHabitKeys = const {
    'water',
    'steps',
    'reading',
    'language',
    'supplements',
  };

  /// 自定义 checkbox 习惯的当前状态。
  Map<String, bool> _customCheckboxStates = {};
  Map<String, int> _customDurationStates = {};

  /// 当前设备可用标签、name 替换为 displayName 的 TagConfig。
  /// 用于快速记录入口（新建记录不需要隐藏标签）。
  TagConfig get _effectiveTagConfig {
    final tagConfig = _tagConfig ?? DefaultTagConfig.value;
    if (_tagSettings == null) return tagConfig;
    return TagSettingsHelper.effectiveTagConfig(tagConfig, _tagSettings!);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onReadingScroll);
    _focusTimerController = FocusTimerController()
      ..onOpenRequested = ({required bool openFinish}) {
        if (!mounted || _focusTimerOpen) return;
        unawaited(_openFocusTimer(openFinishOnStart: openFinish));
      };
    unawaited(_focusTimerController.load());
    _loadDiary();
    _loadTagConfig();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_coachOrigin != null &&
        (MediaQuery.disableAnimationsOf(context) ||
            !TickerMode.valuesOf(context).enabled ||
            _coachOrigin!.viewport != MediaQuery.sizeOf(context))) {
      final scrollTarget = _coachScrollTarget;
      final run = _coachRun;
      _resetCoachReveal();
      if (scrollTarget != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.active &&
              run == _coachRun &&
              _scrollController.hasClients) {
            final position = _scrollController.position;
            position.jumpTo(
              scrollTarget.clamp(
                position.minScrollExtent,
                position.maxScrollExtent,
              ),
            );
          }
        });
      }
    }
    final revision = FloraDockScope.maybeOf(context)?.menuDismissRevision ?? 0;
    if (revision == _menuDismissRevision) return;
    _menuDismissRevision = revision;
    // Dock 已执行对应操作；这里只同步收起菜单，不重建首页。
    _quickRecordExpanded = false;
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) _resetCoachReveal();
    if (widget.settingsRevision != oldWidget.settingsRevision) {
      _loadTagConfig();
      _reloadHabitSettings();
    }
    if (!identical(oldWidget.apiClient, widget.apiClient)) {
      _diaryRefreshSerial++;
      _coachRun++;
      _resetCoachReveal();
      _generatingCoach = false;
      _coachError = null;
      _diary = null;
      _verified = false;
      _loadTagConfig();
      _loadDiary();
    } else if (widget.active && !oldWidget.active) {
      _loadDiary();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.active &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      _loadDiary();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusTimerController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadTagConfig() async {
    final client = widget.apiClient;
    try {
      final repo = TagRepository(apiClient: widget.apiClient);
      final config = await repo.loadTagConfig();
      final settings = TagSettings.fromTagConfig(config);
      if (!mounted || !identical(client, widget.apiClient)) return;
      setState(() {
        _tagConfig = config;
        _tagSettings = settings;
      });
    } catch (_) {
      if (!mounted || !identical(client, widget.apiClient)) return;
      setState(() {
        _tagConfig = DefaultTagConfig.value;
        _tagSettings = TagSettings.fromTagConfig(DefaultTagConfig.value);
      });
    }
  }

  Future<void> _loadDiary() {
    final read = _readTodayDiary();
    _latestDiaryRead = read;
    return read;
  }

  Future<void> _readTodayDiary() async {
    final requestId = ++_diaryRefreshSerial;
    final client = widget.apiClient;
    final date = _now;
    final hasVisibleContent =
        _diary != null &&
        _diaryDate != null &&
        ApiClient.formatDate(_diaryDate!) == ApiClient.formatDate(date);
    setState(() {
      if (_diaryDate != null &&
          ApiClient.formatDate(_diaryDate!) != ApiClient.formatDate(date)) {
        _coachRun++;
        _resetCoachReveal();
        _generatingCoach = false;
        _coachError = null;
        _diaryDate = date;
      }
      if (!hasVisibleContent) _diary = null;
      _loading = !hasVisibleContent;
      _error = null;
      _verified = false;
      _quickRecordExpanded = false;
    });

    try {
      final settingsRepo =
          widget.habitSettingsRepo ?? HabitSettingsRepository();
      final settings = await settingsRepo.load().timeout(
        const Duration(seconds: 1),
        onTimeout: () => HabitSettings.defaults,
      );
      var diary = await client
          .getDiary(
            date,
            onCached: (cached) {
              if (!mounted ||
                  requestId != _diaryRefreshSerial ||
                  hasVisibleContent) {
                return;
              }
              _showDiary(cached.value, date, settings, verified: false);
            },
          )
          .timeout(_diaryLoadTimeout);

      if (diary == null) {
        if (!mounted || requestId != _diaryRefreshSerial) return;
        diary = await _createConfirmedMissingDiary(client, date);
      }

      if (!mounted || requestId != _diaryRefreshSerial) return;
      _showDiary(diary, date, settings, verified: true);
      _warmReadingCache(client, date);
    } catch (e) {
      if (!mounted || requestId != _diaryRefreshSerial) return;
      _showDiaryLoadFailure(e);
    }
  }

  Future<DiaryEntry> _createConfirmedMissingDiary(
    ApiClient client,
    DateTime date,
  ) async {
    final created = await client.ensureDiary(date).timeout(_diaryLoadTimeout);
    if (!created) throw const ApiException('今日日记创建失败，请重试');
    final diary = await client.getDiary(date).timeout(_diaryLoadTimeout);
    if (diary == null) throw const ApiException('今日日记暂时无法读取，请重试');
    return diary;
  }

  void _showDiary(
    DiaryEntry? diary,
    DateTime date,
    HabitSettings settings, {
    required bool verified,
  }) {
    setState(() {
      _diary = diary;
      if (_diaryDate != null &&
          ApiClient.formatDate(_diaryDate!) != ApiClient.formatDate(date)) {
        _coachRun++;
        _resetCoachReveal();
        _generatingCoach = false;
        _coachError = null;
      }
      _diaryDate = date;
      _loading = false;
      _verified = verified && diary != null;
      _habitSettings = settings;
      _activeHabitKeys = settings.activeKeys.toSet();
      _customCheckboxStates = _readCustomCheckboxStates(diary, settings);
      _customDurationStates = _readCustomDurationStates(diary, settings);
      _endCoachRevealIfActionsHidden();
    });
  }

  bool _showsCoachActions(DiaryDisplayState display) =>
      !_loading &&
      _diary != null &&
      !display.hasOnlyHabits &&
      !display.hasCoach &&
      !_quickRecordExpanded;

  /// 提示卡隐藏会改变操作区占位与视口尺寸，
  /// 此时结束仍在播放的来源副本，由正文直接接管。
  void _endCoachRevealIfActionsHidden() {
    if (_coachOrigin == null) return;
    final display = DiaryDisplayState(_diary?.raw ?? '', habitFallback: true);
    if (!_showsCoachActions(display)) _resetCoachReveal();
  }

  void _showDiaryLoadFailure(Object error) {
    setState(() {
      if (error is ApiException && error.isAuthenticationFailure) {
        _diary = null;
        _error = '认证失败，请检查连接设置后重试';
      } else {
        _error = _diaryLoadFailureMessage(error);
      }
      _loading = false;
      _endCoachRevealIfActionsHidden();
    });
  }

  String _diaryLoadFailureMessage(Object error) => diaryReadFailureMessage(
    error,
    hasLocalContent: _diary != null,
    fallback: '今日日记加载失败，请重试',
  );

  void _warmReadingCache(ApiClient client, DateTime date) {
    if (_warmedConnection == client.readingCacheNamespace) return;
    _warmedConnection = client.readingCacheNamespace;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(client, widget.apiClient)) {
        unawaited(client.warmRecentDiaries(date));
      }
    });
  }

  Future<void> _reloadHabitSettings() async {
    try {
      final settingsRepo =
          widget.habitSettingsRepo ?? HabitSettingsRepository();
      final settings = await settingsRepo.load();
      if (!mounted) return;
      setState(() {
        _habitSettings = settings;
        _activeHabitKeys = settings.activeKeys.toSet();
      });
    } catch (_) {
      // 静默失败，保持现有过滤状态
    }
  }

  Map<String, bool> _readCustomCheckboxStates(
    DiaryEntry? diary,
    HabitSettings settings,
  ) {
    if (diary == null || diary.raw.isEmpty) return {};

    final document = const MarkdownParser().parse(diary.raw);
    HabitSection? habitSection;
    for (final section in document.sections) {
      if (section is HabitSection) {
        habitSection = section;
        break;
      }
    }
    if (habitSection == null) return {};

    final states = <String, bool>{};
    for (final item in habitSection.habits) {
      if (item.habitKey != null) continue;
      final key = settings.customHabitKeyForLabel(item.label);
      if (key != null) states[key] = item.checked;
    }
    return states;
  }

  Map<String, int> _readCustomDurationStates(
    DiaryEntry? diary,
    HabitSettings settings,
  ) {
    if (diary == null || diary.raw.isEmpty) return {};
    final document = const MarkdownParser().parse(diary.raw);
    for (final section in document.sections) {
      if (section is! HabitSection) continue;
      final states = <String, int>{};
      for (final item in section.habits) {
        if (item.habitKey != null || item.kind != HabitKind.duration) continue;
        final key = settings.customHabitKeyForLabel(item.label);
        if (key != null) states[key] = item.value ?? 0;
      }
      return states;
    }
    return {};
  }

  Future<void> _loadDiarySilently() {
    final read = _readDiarySilently();
    _latestDiaryRead = read;
    return read;
  }

  Future<void> _readDiarySilently() async {
    final requestId = ++_diaryRefreshSerial;
    try {
      final diary = await widget.apiClient.getDiary(_activeDate);
      if (!mounted || requestId != _diaryRefreshSerial) return;
      setState(() {
        _diary = diary;
        _verified = diary != null;
        _error = null;
        _endCoachRevealIfActionsHidden();
      });
    } catch (error) {
      if (!mounted || requestId != _diaryRefreshSerial) return;
      setState(() {
        _verified = false;
        if (error is ApiException && error.isAuthenticationFailure) {
          _diary = null;
          _error = '认证失败，请检查连接设置后重试';
        }
        _endCoachRevealIfActionsHidden();
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已保存，但刷新失败')));
    }
  }

  Future<bool> _appendEntry(
    EntryType type,
    DateTime date,
    String content,
    List<String> tags, {
    String? time,
    String? entryId,
    String? operationId,
  }) async {
    Future<bool> call() {
      switch (type) {
        case EntryType.quickNote:
          return widget.apiClient.appendQuickNote(
            date,
            content,
            tags: tags,
            time: time,
            entryId: entryId,
            operationId: operationId,
          );
        case EntryType.reflection:
          return widget.apiClient.appendReflection(
            date,
            content,
            tags: tags,
            time: time,
          );
        case EntryType.happiness:
          return widget.apiClient.appendHappiness(
            date,
            content,
            tags: tags,
            time: time,
            entryId: entryId,
            operationId: operationId,
          );
      }
    }

    try {
      return await call();
    } on ApiException catch (error) {
      if (error.statusCode != 404) rethrow;
      await widget.apiClient.ensureDiary(date);
      return call();
    }
  }

  Future<bool> _handleHabitUpdate(HabitStatus status) async {
    try {
      final ok = await _updateHabitsAPI(status);
      if (ok && mounted) _loadDiarySilently();
      return ok;
    } on ApiException {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _handleWaterQuickAmountsChanged(List<int> amounts) async {
    try {
      final values = [...amounts]..sort();
      if (values.length != 3 ||
          values.toSet().length != 3 ||
          values.any(
            (value) => value <= 0 || value > HabitSettings.maxCounterTarget,
          )) {
        return false;
      }
      final settings = (_habitSettings ?? HabitSettings.defaults).copyWith(
        waterQuickAmounts: values,
      );
      final repo = widget.habitSettingsRepo ?? HabitSettingsRepository();
      await repo.save(settings);
      if (!mounted) return true;
      setState(() => _habitSettings = settings);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _updateHabitsAPI(
    HabitStatus status, {
    Map<String, bool>? customStates,
    Map<String, int>? durationStates,
  }) async {
    if (!_verified) return false;
    return widget.apiClient.updateHabits(
      _activeDate,
      water: status.water,
      steps: status.steps,
      reading: status.reading,
      language: status.language,
      supplements: status.supplements,
      extraCheckboxes: _buildExtraCheckboxes(customStates),
      readingMinutes: status.readingMinutes > 0 ? status.readingMinutes : null,
      languageMinutes: status.languageMinutes > 0
          ? status.languageMinutes
          : null,
      extraDurations: _buildExtraDurations(durationStates),
    );
  }

  Future<bool> _handleCustomCheckboxToggle(
    HabitStatus status,
    Map<String, bool> states,
  ) async {
    try {
      final ok = await _updateHabitsAPI(status, customStates: states);
      if (ok) {
        _customCheckboxStates = Map.from(states);
        if (mounted) _loadDiarySilently();
      }
      return ok;
    } on ApiException {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _handleCustomDurationUpdate(
    HabitStatus status,
    Map<String, bool> checkboxStates,
    Map<String, int> durationStates,
  ) async {
    try {
      final ok = await _updateHabitsAPI(
        status,
        customStates: checkboxStates,
        durationStates: durationStates,
      );
      if (ok) {
        _customCheckboxStates = Map.from(checkboxStates);
        _customDurationStates = Map.from(durationStates);
        if (mounted) _loadDiarySilently();
      }
      return ok;
    } on ApiException {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _handleDurationUpdate(
    HabitTimerTarget target,
    int minutes,
    bool replace,
  ) async {
    if (!_verified) return false;
    try {
      final result = await widget.apiClient.updateHabitDuration(
        target.diaryDate,
        habitKey: target.habitKey,
        label: target.markdownLabel,
        rawLine: target.rawLine,
        minutes: minutes,
        replace: replace,
        dailyTargetMinutes: target.dailyTargetMinutes,
      );
      if (result == null) return false;
      if (mounted) _loadDiarySilently();
      return true;
    } on ApiException {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _handleStartDuration(HabitTimerTarget target) async {
    if (!_verified) return false;
    final current = _focusTimerController.session;
    if (current != null) {
      if (current.habitKey != target.habitKey) return false;
      await _openFocusTimer();
      return true;
    }
    final started = await _focusTimerController.start(target);
    if (!started) return false;
    await _openFocusTimer();
    return true;
  }

  Future<void> _openFocusTimer({bool openFinishOnStart = false}) async {
    if (!mounted || _focusTimerController.session == null || _focusTimerOpen) {
      return;
    }
    _focusTimerOpen = true;
    try {
      await Navigator.of(context).push<bool>(
        FloraPageRoute(
          builder: (_) => FocusTimerScreen(
            controller: _focusTimerController,
            onSave: _saveFocusDuration,
            onSaveNote: _saveFocusNote,
            openFinishOnStart: openFinishOnStart,
          ),
        ),
      );
    } finally {
      _focusTimerOpen = false;
    }
  }

  Future<bool> _saveFocusNote(FocusTimerSession session, String note) async {
    if (!_verified) return false;
    final tags = resolveFocusHabitAutoTags(
      session.habitKey,
      session.displayName,
      _effectiveTagConfig,
    );
    final ok = await widget.apiClient.appendQuickNote(
      session.diaryDate,
      note,
      tags: tags,
    );
    if (ok && mounted) _loadDiarySilently();
    return ok;
  }

  Future<bool> _saveFocusDuration(
    FocusTimerSession session,
    int minutes,
  ) async {
    if (!_verified) return false;
    final result = await widget.apiClient.updateHabitDuration(
      session.diaryDate,
      habitKey: session.habitKey,
      label: session.markdownLabel,
      rawLine: session.rawLine,
      minutes: minutes,
      replace: false,
      dailyTargetMinutes: session.dailyTargetMinutes,
      operationId: session.saveOperationId,
    );
    if (result == null) return false;
    if (mounted) _loadDiarySilently();
    return true;
  }

  Map<String, Map<String, dynamic>> _buildExtraCheckboxes(
    Map<String, bool>? customStates,
  ) {
    final settings = _habitSettings ?? HabitSettings.defaults;
    final states = customStates ?? _customCheckboxStates;
    final result = <String, Map<String, dynamic>>{};
    final rawLines = _customHabitRawLines(settings);
    for (final entry in settings.extraHabits.entries) {
      final key = entry.key;
      if (!settings.isActive(key) ||
          settings.trackingTypeFor(key) == HabitTrackingType.duration) {
        continue;
      }
      result[key] = {
        'checked': states[key] ?? false,
        'rawLine': rawLines[key] ?? '',
        'label': '📝 ${settings.displayNameFor(key)}',
      };
    }
    return result;
  }

  Map<String, Map<String, dynamic>> _buildExtraDurations(
    Map<String, int>? customStates,
  ) {
    final settings = _habitSettings ?? HabitSettings.defaults;
    final states = customStates ?? _customDurationStates;
    final result = <String, Map<String, dynamic>>{};
    final rawLines = _customHabitRawLines(settings);
    for (final entry in settings.extraHabits.entries) {
      final key = entry.key;
      if (!settings.isActive(key) ||
          settings.trackingTypeFor(key) != HabitTrackingType.duration) {
        continue;
      }
      final minutes = states[key] ?? 0;
      result[key] = {
        'minutes': minutes,
        'label': '📝 ${settings.displayNameFor(key)}',
        'rawLine': rawLines[key] ?? '',
        'checked': _durationIsComplete(settings, key, minutes),
      };
    }
    return result;
  }

  bool _durationIsComplete(HabitSettings settings, String key, int minutes) {
    final target = settings.durationDailyTargetFor(key);
    return target == null ? minutes > 0 : minutes >= target;
  }

  Map<String, String> _customHabitRawLines(HabitSettings settings) {
    final raw = _diary?.raw;
    if (raw == null) return {};
    final document = const MarkdownParser().parse(raw);
    final result = <String, String>{};
    for (final section in document.sections.whereType<HabitSection>()) {
      for (final item in section.habits) {
        if (item.habitKey != null) continue;
        final key = settings.customHabitKeyForLabel(item.label);
        if (key != null) result[key] = item.rawLine;
      }
    }
    return result;
  }

  Future<PolishResult> _handlePolish(
    String content,
    EntryType entryType,
  ) async {
    final aiRepo = AIConfigRepository();
    final aiConfig = await aiRepo.loadAIConfig();

    if (!aiConfig.isUsable) {
      throw Exception('润色功能尚未配置，请前往设置');
    }

    if (_tagConfig == null) {
      throw Exception('标签配置暂不可用');
    }

    final service = PolisherService();
    try {
      final result = await service.polish(
        content: content,
        entryType: entryType,
        tagConfig: _effectiveTagConfig,
        config: aiConfig,
        tagSettings: _tagSettings,
      );
      return result;
    } finally {
      service.dispose();
    }
  }

  Future<void> _handleEntryDelete(
    String sectionKey,
    String rawLine, {
    String? expectedRaw,
  }) async {
    final ok = await widget.apiClient.deleteEntry(
      _activeDate,
      section: sectionKey,
      line: rawLine,
      expectedRaw: expectedRaw,
    );
    if (!ok) throw Exception('删除失败');
    if (!mounted) return;
    showFloraSuccessSnackBar(context, '已删除');
    _loadDiarySilently();
  }

  Future<void> _handleEntryEdit(
    String sectionKey,
    String rawLine,
    String content,
    List<String> tags,
    String time, {
    String? entryId,
    String? expectedRaw,
  }) async {
    final replacement = rebuildTimelineLine(
      rawLine: rawLine,
      content: content,
      tags: tags,
      time: time,
    );
    final ok = await widget.apiClient.editEntry(
      _activeDate,
      section: sectionKey,
      target: rawLine,
      replacement: replacement,
      entryId: entryId,
      expectedRaw: expectedRaw,
    );
    if (!ok) throw Exception('更新失败');
    if (!mounted) return;
    showFloraSuccessSnackBar(context, '已更新');
    _loadDiarySilently();
  }

  Future<void> _handleQuickCaptureSave(
    EntryType type,
    QuickCaptureSubmission submission,
  ) async {
    final success = await _appendEntry(
      type,
      _activeDate,
      submission.content,
      submission.tags,
      time: submission.time,
      entryId: submission.entryId,
      operationId: submission.operationId,
    );
    if (!success) throw Exception('保存失败');
  }

  bool _isCoachCurrent(int run, ApiClient client, DateTime date) =>
      mounted &&
      run == _coachRun &&
      identical(client, widget.apiClient) &&
      ApiClient.formatDate(date) == ApiClient.formatDate(_activeDate);

  Future<void> _handleGenerateCoach() async {
    if (_generatingCoach || !_verified || _diary == null) return;
    final client = widget.apiClient;
    final date = _activeDate;
    final raw = _diary!.raw;
    final run = ++_coachRun;
    final initial = !DiaryDisplayState(raw, habitFallback: true).hasCoach;
    final origin =
        initial &&
            !MediaQuery.disableAnimationsOf(context) &&
            TickerMode.valuesOf(context).enabled
        ? FloraOrigin.current
        : null;
    setState(() {
      _coachOrigin = origin;
      _coachTarget = null;
      _coachRevealRun = run;
      _generatingCoach = true;
      _coachError = null;
    });
    if (initial) unawaited(_revealCoachFromOrigin(run));
    try {
      await _generateAndSaveCoach(client, date, raw, run);
      if (!_isCoachCurrent(run, client, date)) return;
      await _refreshCoach(client, date, run);
      if (!mounted || !_isCoachCurrent(run, client, date)) return;
      showFloraSuccessSnackBar(context, '今日回顾已保存');
    } catch (error) {
      if (!mounted || !_isCoachCurrent(run, client, date)) return;
      final message = error is _CoachSaveFailure
          ? error.message
          : PolisherService.readableCoachError(error);
      setState(() => _coachError = message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (_isCoachCurrent(run, client, date)) {
        setState(() => _generatingCoach = false);
      }
    }
  }

  Future<void> _generateAndSaveCoach(
    ApiClient client,
    DateTime date,
    String raw,
    int run,
  ) async {
    final config = await AIConfigRepository().loadAIConfig();
    if (!_isCoachCurrent(run, client, date)) return;
    if (!config.isUsable) throw Exception('今日回顾尚未配置，请前往设置');
    final service = widget.polisherService ?? PolisherService();
    try {
      final result = await service.generateCoach(
        diaryContext: buildCoachDiaryContext(raw),
        config: config,
      );
      if (!_isCoachCurrent(run, client, date)) return;
      final parts = PolisherService.splitCoachResultLikeWeb(result);
      if (parts.lizhiContent.isEmpty) throw Exception('生成结果为空，请重试');
      if (!await client.replaceLizhiSays(date, parts.lizhiContent)) {
        throw const _CoachSaveFailure('今日回顾保存失败，请重试');
      }
      if (parts.actionContent.isEmpty) return;
      try {
        if (!await client.replaceTomorrowSection(date, parts.actionContent)) {
          throw Exception('明日寄语保存失败');
        }
      } catch (_) {
        try {
          await _refreshCoach(client, date, run);
        } finally {
          throw const _CoachSaveFailure('今日回顾已保存，但明日寄语保存失败，请重试');
        }
      }
    } finally {
      if (widget.polisherService == null) service.dispose();
    }
  }

  Future<void> _refreshCoach(ApiClient client, DateTime date, int run) async {
    if (!_isCoachCurrent(run, client, date)) return;
    final serial = ++_diaryRefreshSerial;
    DiaryEntry? diary;
    Object? failure;
    try {
      diary = await client.getDiary(date);
    } catch (error) {
      failure = error;
    }
    if (!_isCoachCurrent(run, client, date)) return;
    if (serial != _diaryRefreshSerial) {
      await _waitForCoachRead(client, date, run);
      return;
    }
    if (failure != null || diary == null) {
      setState(() {
        _verified = false;
        if (failure is ApiException && failure.isAuthenticationFailure) {
          _diary = null;
          _error = '认证失败，请检查连接设置后重试';
        }
      });
      throw const _CoachSaveFailure('今日回顾已保存，但刷新失败，请下拉刷新');
    }
    setState(() {
      _diary = diary;
      _verified = true;
      _error = null;
      _endCoachRevealIfActionsHidden();
    });
  }

  Future<void> _waitForCoachRead(
    ApiClient client,
    DateTime date,
    int run,
  ) async {
    var read = _latestDiaryRead;
    while (read != null) {
      await read;
      if (!_isCoachCurrent(run, client, date)) return;
      if (identical(read, _latestDiaryRead)) break;
      read = _latestDiaryRead;
    }
    if (!_verified || !DiaryDisplayState(_diary?.raw ?? '').hasCoach) {
      throw const _CoachSaveFailure('今日回顾已保存，但刷新失败，请下拉刷新');
    }
  }

  Future<void> _revealCoachFromOrigin(int run) async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        run != _coachRun ||
        !widget.active ||
        !_scrollController.hasClients) {
      return;
    }
    final anchor = _coachAnchor.currentContext?.findRenderObject();
    final viewport = _readingViewportKey.currentContext?.findRenderObject();
    if (anchor is! RenderBox ||
        viewport is! RenderBox ||
        !anchor.hasSize ||
        !viewport.hasSize) {
      if (_revealingCoach) setState(_resetCoachReveal);
      return;
    }
    final top = anchor.localToGlobal(Offset.zero).dy;
    final bottom =
        viewport.localToGlobal(Offset.zero).dy + viewport.size.height - 16;
    final visibleTop = _headerInset + 16;
    final delta = top < visibleTop || anchor.size.height > bottom - visibleTop
        ? top - visibleTop
        : math.max(0.0, top + anchor.size.height - bottom);
    if (delta != 0) {
      final position = _scrollController.position;
      final targetOffset = (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (MediaQuery.disableAnimationsOf(context) ||
          !TickerMode.valuesOf(context).enabled) {
        _scrollController.jumpTo(targetOffset);
      } else {
        _coachScrollTarget = targetOffset;
        try {
          await _scrollController.animateTo(
            targetOffset,
            duration: FloraMotion.standard,
            curve: Curves.easeOutQuart,
          );
        } finally {
          if (run == _coachRun) _coachScrollTarget = null;
        }
      }
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || run != _coachRun || !_revealingCoach) return;
    final target = _coachAnchor.currentContext?.findRenderObject();
    final body = _homeBodyKey.currentContext?.findRenderObject();
    if (target is! RenderBox ||
        body is! RenderBox ||
        !target.attached ||
        !target.hasSize ||
        !body.hasSize) {
      setState(_resetCoachReveal);
      return;
    }
    final visible = Rect.fromLTRB(16, visibleTop, body.size.width - 16, bottom);
    final rect =
        target.localToGlobal(Offset.zero, ancestor: body) & target.size;
    final destination = rect.intersect(visible);
    if (destination.isEmpty) {
      setState(_resetCoachReveal);
      return;
    }
    setState(() => _coachTarget = destination);
  }

  Widget _buildCoachOriginOverlay(ThemeData theme) {
    final body = _homeBodyKey.currentContext?.findRenderObject();
    if (!_revealingCoach || body is! RenderBox || !body.hasSize) {
      return const SizedBox.shrink();
    }
    final source = _coachOrigin!
        .scaledRect(MediaQuery.sizeOf(context))
        .shift(-body.localToGlobal(Offset.zero));
    final run = _coachRevealRun;
    Widget frame(Rect rect) => Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: FloraGlassSurface(
            key: const Key('coach_origin_overlay'),
            borderRadius: BorderRadius.circular(12),
            tint: Color.alphaBlend(
              TodayRainbow.coach.withValues(alpha: .22),
              theme.colorScheme.surface,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: IconTheme.merge(
                data: IconThemeData(
                  color: moduleTextColor(TodayRainbow.coach, theme),
                ),
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    color: moduleTextColor(TodayRainbow.coach, theme),
                  ),
                  child: _buildCoachContents(theme, generating: true),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (_coachTarget == null) return frame(source);
    return TweenAnimationBuilder<Rect?>(
      key: ValueKey('coach-origin-$run'),
      tween: RectTween(begin: source, end: _coachTarget),
      duration: FloraMotion.standard,
      curve: Curves.easeOutQuart,
      builder: (context, rect, _) => frame(rect ?? source),
      onEnd: () {
        if (mounted && run == _coachRevealRun) setState(_resetCoachReveal);
      },
    );
  }

  DateTime get _now => widget.now?.call() ?? DateTime.now();
  DateTime get _activeDate => _diaryDate ?? _now;

  Widget _buildQuickRecordFab(ThemeData theme) {
    return Theme(
      data: theme.copyWith(
        floatingActionButtonTheme: theme.floatingActionButtonTheme.copyWith(
          elevation: 0,
          focusElevation: 0,
          hoverElevation: 0,
          highlightElevation: 0,
        ),
      ),
      child: QuickRecordMenu(
        expanded: _quickRecordExpanded,
        mainButtonSize: _actionButtonSize,
        mainButtonShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        expandFromButton: true,
        topInset: _headerInset,
        mainButtonKey: const Key('quick_record_fab'),
        tooltip: '快速记录',
        onExpandedChanged: (expanded) {
          setState(() {
            _quickRecordExpanded = expanded;
            if (expanded) _resetCoachReveal();
          });
        },
        actions: [
          QuickRecordMenuAction(
            icon: FloraIcon(
              DiaryModuleVisual.forType('happiness')!.icon,
              size: 28,
              color: DiaryModuleVisual.forType('happiness')!.color,
            ),
            title: '小确幸',
            key: const Key('quick_record_happiness'),
            onTap: () => _selectQuickEntry(EntryType.happiness),
          ),
          QuickRecordMenuAction(
            icon: FloraIcon(
              DiaryModuleVisual.forType('review')!.icon,
              size: 28,
              color: DiaryModuleVisual.forType('review')!.color,
            ),
            title: '觉察',
            key: const Key('quick_record_reflection'),
            onTap: () => _selectQuickEntry(EntryType.reflection),
          ),
          QuickRecordMenuAction(
            icon: FloraIcon(
              DiaryModuleVisual.forType('quickNote')!.icon,
              size: 28,
              color: DiaryModuleVisual.forType('quickNote')!.color,
            ),
            title: '随手记',
            key: const Key('quick_record_quick_note'),
            onTap: () => _selectQuickEntry(EntryType.quickNote),
          ),
        ],
      ),
    );
  }

  void _selectQuickEntry(EntryType type) {
    setState(() => _quickRecordExpanded = false);
    _openQuickCapture(type);
  }

  Future<void> _openQuickCapture(EntryType type) async {
    final result = await Navigator.of(context).push<QuickCaptureResult>(
      FloraPageRoute(
        builder: (_) => QuickCaptureScreen(
          entryType: type,
          openedAt: DateTime.now(),
          tagConfig: _effectiveTagConfig,
          apiClient: widget.apiClient,
          photoDate: _activeDate,
          imagePicker: widget.imagePicker,
          imageCompressor: widget.imageCompressor,
          onPolish: _handlePolish,
          onSave: (submission) {
            return _handleQuickCaptureSave(type, submission);
          },
        ),
      ),
    );

    if (!mounted || result == null || result == QuickCaptureResult.discarded) {
      return;
    }
    if (result == QuickCaptureResult.saved) {
      showFloraSuccessSnackBar(context, '已保存');
    }
    _loadDiarySilently();
  }

  Widget _buildFocusTimerStrip(ThemeData theme) {
    return AnimatedBuilder(
      animation: _focusTimerController,
      builder: (context, _) {
        final session = _focusTimerController.session;
        if (session == null) return const SizedBox.shrink();
        final color = Color(session.colorArgb);
        final seconds = _focusTimerController.elapsedSeconds();
        final hours = seconds ~/ 3600;
        final minutes = (seconds % 3600) ~/ 60;
        final rest = seconds % 60;
        final elapsed =
            '${hours.toString().padLeft(2, '0')}'
            ':${minutes.toString().padLeft(2, '0')}'
            ':${rest.toString().padLeft(2, '0')}';
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(
            button: true,
            label: '继续${session.displayName}专注，已计时 $elapsed',
            child: Material(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(FloraRadius.md),
              child: FloraInkWell(
                onTap: _openFocusTimer,
                borderRadius: BorderRadius.circular(FloraRadius.md),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      HabitIcon(session.icon, size: 19, color: color),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          session.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        elapsed,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 4),
                      FloraIcon(
                        FloraIcons.chevronRight,
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCoachCapsule(ThemeData theme) => FloraGlassSurface(
    borderRadius: BorderRadius.circular(12),
    tint: Color.alphaBlend(
      TodayRainbow.coach.withValues(alpha: .22),
      theme.colorScheme.surface,
    ),
    child: Builder(
      builder: (anchorContext) => TextButton(
        key: const ValueKey('generate_coach_capsule'),
        onPressed: _generatingCoach || _revealingCoach || !_verified
            ? null
            : () => FloraOrigin.run(anchorContext, _handleGenerateCoach),
        style: TextButton.styleFrom(
          foregroundColor: moduleTextColor(TodayRainbow.coach, theme),
          minimumSize: const Size(_actionButtonSize, _actionButtonSize),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: _buildCoachContents(theme),
      ),
    ),
  );

  Widget _buildCoachContents(ThemeData theme, {bool? generating}) => Row(
    children: [
      const FloraIcon(FloraIcons.coach, size: 24),
      const SizedBox(width: 8),
      Expanded(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                (generating ?? _generatingCoach) ? '正在回顾…' : '回顾今天',
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                '让小荔枝帮你整理这一天的点滴',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(width: 8),
      const FloraIcon(FloraIcons.chevronRight, size: 16),
    ],
  );

  Widget _buildHomeLoading() {
    return FloraSkeletonRegion(
      child: ListView(
        padding: EdgeInsets.fromLTRB(16, _headerInset + 16, 16, 96),
        children: [
          const FloraSkeletonBox(width: 180, height: 16),
          const SizedBox(height: 24),
          FloraSkeletonBox(
            width: double.infinity,
            height: 18,
            radius: FloraRadius.md,
          ),
          const SizedBox(height: 12),
          FloraSkeletonBox(
            width: double.infinity,
            height: 18,
            radius: FloraRadius.md,
          ),
          const SizedBox(height: 12),
          FloraSkeletonBox(
            width: MediaQuery.sizeOf(context).width * 0.68,
            height: 18,
            radius: FloraRadius.md,
          ),
          const SizedBox(height: 28),
          FloraSkeletonBox(
            width: double.infinity,
            height: 64,
            radius: FloraRadius.md,
          ),
          const SizedBox(height: 12),
          FloraSkeletonBox(
            width: double.infinity,
            height: 64,
            radius: FloraRadius.md,
          ),
        ],
      ),
    );
  }

  double get _headerInset =>
      CompactDiaryDateTitle.preferredToolbarHeight(context, _activeDate) +
      MediaQuery.paddingOf(context).top;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sourceRaw = _diary?.raw;
    final display = DiaryDisplayState(sourceRaw ?? '', habitFallback: true);
    final footerBottom =
        FloraDockScope.maybeOf(context)?.fabBottom ??
        MediaQuery.paddingOf(context).bottom + 16;
    final showCoach = _showsCoachActions(display);
    return PopScope<void>(
      canPop: !_quickRecordExpanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _quickRecordExpanded) {
          setState(() => _quickRecordExpanded = false);
        }
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: FloraAppBar(
          glassBackground: true,
          toolbarHeight: CompactDiaryDateTitle.preferredToolbarHeight(
            context,
            _activeDate,
          ),
          centerTitle: false,
          backgroundColor: theme.scaffoldBackgroundColor,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: CompactDiaryDateTitle(date: _activeDate),
        ),
        backgroundColor: theme.scaffoldBackgroundColor,
        floatingActionButton: ExcludeSemantics(
          excluding: !_verified,
          child: IgnorePointer(
            ignoring: !_verified,
            child: _buildQuickRecordFab(theme),
          ),
        ),
        floatingActionButtonAnimator: FloatingActionButtonAnimator.noAnimation,
        floatingActionButtonLocation: FloraDockScope.maybeOf(context) == null
            ? FloraDockFabLocation(MediaQuery.paddingOf(context).bottom + 16)
            : FloraDockFabLocation(FloraDockScope.maybeOf(context)!.fabBottom),
        body: Stack(
          key: _homeBodyKey,
          children: [
            Positioned.fill(
              bottom: footerBottom - _actionSpacing,
              child: QuickRecordBackdrop(
                expanded: _quickRecordExpanded,
                bannerBottom: _headerInset,
                onDismiss: () => setState(() => _quickRecordExpanded = false),
                child: Stack(
                  children: [
                    // 模糊层覆盖到 Dock 上沿；阅读视口单独裁切。
                    Positioned.fill(
                      bottom: showCoach ? _actionClearance : 0,
                      child: ClipRect(
                        key: const Key('home_reading_viewport'),
                        child: KeyedSubtree(
                          key: _readingViewportKey,
                          child: SafeArea(
                            top: false,
                            bottom: false,
                            child: _loading
                                ? _buildHomeLoading()
                                : Theme(
                                    data: theme.copyWith(
                                      canvasColor:
                                          theme.scaffoldBackgroundColor,
                                    ),
                                    child: RefreshIndicator(
                                      onRefresh: _loadDiary,
                                      edgeOffset: _headerInset,
                                      child: ListView(
                                        physics:
                                            const AlwaysScrollableScrollPhysics(),
                                        controller: _scrollController,
                                        // 提示卡隐藏时视口多出 _actionClearance，
                                        // 尾部同步增加等量留白以保持滚动位置。
                                        padding: EdgeInsets.fromLTRB(
                                          16,
                                          _headerInset,
                                          16,
                                          showCoach
                                              ? 16
                                              : 16 + _actionClearance,
                                        ),
                                        children: [
                                          const SizedBox(height: 16),
                                          // 固定缓存提示的子项位置，避免刷新时重新估算正文滚动偏移。
                                          if (!_verified &&
                                              _diary != null &&
                                              _error != null)
                                            ReadingCacheStatus(message: _error)
                                          else
                                            const SizedBox.shrink(),
                                          _buildFocusTimerStrip(theme),
                                          if (_diary != null) ...[
                                            DiaryMarkdownView(
                                              displayState: display,
                                              showInitialCoachAction: false,
                                              hideCoachDuringTransition:
                                                  _revealingCoach,
                                              coachError: _coachError,
                                              coachAnchor: _coachAnchor,
                                              onOpenQuickRecord: () => setState(
                                                () =>
                                                    _quickRecordExpanded = true,
                                              ),
                                              readOnly: !_verified,
                                              showTodayPlaceholders: true,
                                              markdown: _diary?.raw ?? '',
                                              onHabitUpdate: _handleHabitUpdate,
                                              onEntryDelete: _verified
                                                  ? (section, line) =>
                                                        _handleEntryDelete(
                                                          section,
                                                          line,
                                                          expectedRaw:
                                                              sourceRaw,
                                                        )
                                                  : null,
                                              onEntryEdit: !_verified
                                                  ? null
                                                  : (
                                                      section,
                                                      line,
                                                      content,
                                                      tags,
                                                      time,
                                                    ) => _handleEntryEdit(
                                                      section,
                                                      line,
                                                      content,
                                                      tags,
                                                      time,
                                                      expectedRaw: sourceRaw,
                                                    ),
                                              onEntryEditWithEntryId: !_verified
                                                  ? null
                                                  : (
                                                      section,
                                                      rawLine,
                                                      content,
                                                      tags,
                                                      time,
                                                      id,
                                                    ) => _handleEntryEdit(
                                                      section,
                                                      rawLine,
                                                      content,
                                                      tags,
                                                      time,
                                                      entryId: id,
                                                      expectedRaw: sourceRaw,
                                                    ),
                                              onEntryEditCompleted: (_) =>
                                                  _loadDiarySilently(),
                                              onEntryPolish: _verified
                                                  ? _handlePolish
                                                  : null,
                                              tagConfig: _tagConfig,
                                              tagSettings: _tagSettings,
                                              apiClient: widget.apiClient,
                                              date: _activeDate,
                                              onGenerateCoach:
                                                  _handleGenerateCoach,
                                              generatingCoach: _generatingCoach,
                                              activeHabitKeys: _activeHabitKeys,
                                              habitSettings:
                                                  _habitSettings ??
                                                  HabitSettings.defaults,
                                              onCustomCheckboxToggle:
                                                  _handleCustomCheckboxToggle,
                                              onWaterQuickAmountsChanged:
                                                  _handleWaterQuickAmountsChanged,
                                              onStartDuration:
                                                  _handleStartDuration,
                                              onDurationUpdate:
                                                  _handleDurationUpdate,
                                              onCustomDurationUpdate:
                                                  _handleCustomDurationUpdate,
                                              imagePicker: widget.imagePicker,
                                              imageCompressor:
                                                  widget.imageCompressor,
                                            ),
                                          ] else if (_error != null) ...[
                                            FloraErrorState(
                                              message: _error!,
                                              onRetry: _loadDiary,
                                            ),
                                          ] else ...[
                                            Text(
                                              '今日还没有日记内容',
                                              style: TextStyle(
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                            const SizedBox(height: 16),
                                            HabitCard(
                                              readOnly: !_verified,
                                              key: const ValueKey('habit_card'),
                                              section: HabitSection.empty(),
                                              onUpdate: _handleHabitUpdate,
                                              activeHabitKeys: _activeHabitKeys,
                                              habitSettings:
                                                  _habitSettings ??
                                                  HabitSettings.defaults,
                                              onCustomCheckboxToggle:
                                                  _handleCustomCheckboxToggle,
                                              onWaterQuickAmountsChanged:
                                                  _handleWaterQuickAmountsChanged,
                                              onStartDuration:
                                                  _handleStartDuration,
                                              onDurationUpdate:
                                                  _handleDurationUpdate,
                                              onCustomDurationUpdate:
                                                  _handleCustomDurationUpdate,
                                              diaryDate: _activeDate,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (showCoach)
              Positioned(
                left: 16,
                right: 16 + _actionButtonSize + _actionSpacing,
                bottom: footerBottom,
                height: _actionButtonSize,
                child: ExcludeSemantics(
                  excluding: _revealingCoach,
                  child: Opacity(
                    opacity: _revealingCoach ? 0 : 1,
                    child: _buildCoachCapsule(theme),
                  ),
                ),
              ),
            if (_revealingCoach) _buildCoachOriginOverlay(theme),
          ],
        ),
      ),
    );
  }
}
