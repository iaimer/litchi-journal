import 'dart:async';

import 'package:flutter/material.dart';
import '../widgets/flora_page_route.dart';
import '../widgets/flora_origin.dart';

import '../widgets/flora_icon.dart';
import '../widgets/flora_page_scaffold.dart';
import '../widgets/flora_app_bar.dart';
import '../widgets/flora_dock.dart';

import '../models/default_tag_config.dart';
import '../models/tag_settings.dart';
import '../services/ai_config_repository.dart';
import '../services/api_config.dart';
import '../services/api_client.dart';
import '../services/appearance_settings_repository.dart';
import '../services/habit_settings_repository.dart';
import '../services/tag_repository.dart';
import 'about_page.dart';
import 'appearance_settings_page.dart';
import 'ai_settings_screen.dart';
import 'habit_settings_screen.dart';
import 'tag_settings_page.dart';
import 'image_compress_page.dart';
import 'polish_prompt_page.dart';
import 'remote_api_page.dart';
import 'reading_cache_page.dart';

/// 设置页主框架。
class SettingsPage extends StatefulWidget {
  final bool primary;
  final VoidCallback? onPreferencesChanged;
  final ApiConfig apiConfig;
  final ApiClient? apiClient;
  final bool tokenConfigured;
  final ValueChanged<ApiConfig>? onApiConfigChanged;

  const SettingsPage({
    super.key,
    this.primary = false,
    this.onPreferencesChanged,
    required this.apiConfig,
    this.apiClient,
    this.tokenConfigured = true,
    this.onApiConfigChanged,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String? _appearanceSummary;
  String? _habitSummary;
  String? _tagSummary;
  String? _aiSummary;
  String? _cacheSummary;
  ApiClient? _ownedClient;

  ApiClient get _apiClient =>
      widget.apiClient ?? (_ownedClient ??= ApiClient(widget.apiConfig));

  @override
  void initState() {
    super.initState();
    unawaited(_loadSummaries());
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.apiClient != widget.apiClient ||
        oldWidget.apiConfig.baseUrl != widget.apiConfig.baseUrl ||
        oldWidget.apiConfig.token != widget.apiConfig.token ||
        oldWidget.tokenConfigured != widget.tokenConfigured) {
      _ownedClient = null;
      unawaited(_loadSummaries());
    }
  }

  Future<void> _loadSummaries() async {
    String? appearance;
    String? habits;
    String? tags;
    String? ai;
    String? cache;

    try {
      final settings = await AppearanceSettingsRepository().load();
      appearance = switch (settings.themeMode) {
        ThemeMode.light => '浅色',
        ThemeMode.dark => '深色',
        ThemeMode.system => '跟随系统',
      };
    } catch (_) {}

    try {
      final habitSettings = await HabitSettingsRepository().load();
      habits = '${habitSettings.activeCount} 项';
    } catch (_) {}

    try {
      final tagRepo = TagRepository(apiClient: _apiClient);
      final config = await tagRepo.cachedTagConfig() ?? DefaultTagConfig.value;
      tags = '${config.domains.length} 领域';
    } catch (_) {}

    try {
      final aiConfig = await AIConfigRepository().loadAIConfig();
      ai = aiConfig.enabled
          ? (aiConfig.name.isNotEmpty ? aiConfig.name : '已启用')
          : '未启用';
    } catch (_) {}

    try {
      final usage = await _apiClient.readingCache.usage();
      if (usage.totalBytes > 0) {
        cache = _formatBytes(usage.totalBytes);
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _appearanceSummary = appearance;
      _habitSummary = habits;
      _tagSummary = tags;
      _aiSummary = ai;
      _cacheSummary = cache;
    });
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _openTagSettings(BuildContext context) async {
    try {
      final tagRepo = TagRepository(apiClient: _apiClient);
      final tagConfig = await tagRepo.loadTagConfig();
      final tagSettings = TagSettings.fromTagConfig(tagConfig);
      if (!context.mounted) return;
      await Navigator.of(context).push(
        FloraPageRoute(
          builder: (_) => TagSettingsPage(
            initialSettings: tagSettings,
            tagConfig: tagConfig,
            tagRepository: tagRepo,
          ),
        ),
      );
      widget.onPreferencesChanged?.call();
      unawaited(_loadSummaries());
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('标签设置未能打开，请重试')));
      }
    }
  }

  Future<void> _openHabitSettings(BuildContext context) =>
      _push(context, const HabitSettingsScreen());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final headerHeight = MediaQuery.textScalerOf(context).scale(24) * 1.25 + 16;
    final toolbarHeight = headerHeight.clamp(64.0, double.infinity).toDouble();
    final content = ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        widget.primary ? MediaQuery.paddingOf(context).top + toolbarHeight : 0,
        16,
        widget.primary
            ? (FloraDockScope.maybeOf(context)?.fabBottom ?? 28) + 4
            : 32,
      ),
      children: _menuSections(context, theme),
    );
    if (widget.primary) {
      return Scaffold(
        extendBodyBehindAppBar: true,
        appBar: FloraAppBar(
          glassBackground: true,
          toolbarHeight: toolbarHeight,
          title: Text('设置', style: theme.textTheme.headlineLarge),
        ),
        body: content,
      );
    }
    return FloraPageScaffold(
      title: '设置',
      leading: IconButton(
        icon: const FloraIcon(FloraIcons.back),
        onPressed: () => Navigator.of(context).pop(),
      ),
      body: content,
    );
  }

  List<Widget> _menuSections(BuildContext context, ThemeData theme) {
    final serverSummary =
        widget.tokenConfigured && widget.apiConfig.baseUrl.trim().isNotEmpty
        ? '已配置'
        : '未配置';
    return [
      _buildSectionHeader(theme, '常用'),
      _buildMenuGroup(context, [
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingAppearance, size: 22),
          title: '外观',
          summary: _appearanceSummary,
          onTap: () => _push(context, const AppearanceSettingsPage()),
        ),
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingHabits, size: 22),
          title: '习惯设置',
          summary: _habitSummary,
          onTap: () => _openHabitSettings(context),
        ),
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingTags, size: 22),
          title: '标签设置',
          summary: _tagSummary,
          onTap: () => _openTagSettings(context),
        ),
      ]),
      _buildSectionHeader(theme, '连接与智能'),
      _buildMenuGroup(context, [
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingCloud, size: 22),
          title: '服务器连接',
          summary: serverSummary,
          onTap: () => _push(
            context,
            RemoteApiPage(
              apiConfig: widget.apiConfig,
              apiClient: widget.apiClient,
              tokenConfigured: widget.tokenConfigured,
              onConfigChanged: widget.onApiConfigChanged,
            ),
          ),
        ),
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingAi, size: 22),
          title: 'AI 服务配置',
          summary: _aiSummary,
          onTap: () =>
              _push(context, AiSettingsScreen(apiConfig: widget.apiConfig)),
        ),
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingPrompt, size: 22),
          title: '润色提示词',
          onTap: () => _push(context, const PolishPromptPage()),
        ),
      ]),
      _buildSectionHeader(theme, '媒体与应用'),
      _buildMenuGroup(context, [
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingImage, size: 22),
          title: '图片设置',
          onTap: () => _push(context, const ImageCompressPage()),
        ),
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingCache, size: 22),
          title: '本地缓存',
          summary: _cacheSummary,
          onTap: () => _push(
            context,
            ReadingCachePage(repository: _apiClient.readingCache),
          ),
        ),
        _SettingsMenuItem(
          icon: const FloraIcon(FloraIcons.settingAbout, size: 22),
          title: '关于',
          onTap: () => _push(context, const AboutPage()),
        ),
      ]),
    ];
  }

  Future<void> _push(BuildContext context, Widget page) {
    return Navigator.of(context)
        .push(FloraPageRoute(builder: (_) => page))
        .whenComplete(() {
          widget.onPreferencesChanged?.call();
          unawaited(_loadSummaries());
        });
  }

  Widget _buildSectionHeader(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildMenuGroup(BuildContext context, List<_SettingsMenuItem> items) {
    final theme = Theme.of(context);

    return Card(
      margin: EdgeInsets.zero,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var index = 0; index < items.length; index++) ...[
            _buildMenuItem(context, item: items[index]),
            if (index < items.length - 1)
              Divider(
                height: 1,
                thickness: 0.5,
                indent: 52,
                endIndent: 16,
                color: theme.colorScheme.onSurface.withAlpha(28),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildMenuItem(
    BuildContext context, {
    required _SettingsMenuItem item,
  }) {
    final theme = Theme.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final showInlineSummary =
        item.summary != null &&
        item.summary!.isNotEmpty &&
        MediaQuery.textScalerOf(context).scale(1) < 1.8;
    final summaryColor = highContrast
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.onSurfaceVariant.withAlpha(155);

    return Semantics(
      button: true,
      label: item.title,
      value: item.summary,
      child: ConstrainedBox(
        key: ValueKey('settings-item-${item.title}'),
        constraints: const BoxConstraints(minHeight: 56),
        child: FloraInkWell(
          onTap: item.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                SizedBox(width: 22, height: 22, child: item.icon),
                const SizedBox(width: 14),
                if (showInlineSummary) ...[
                  Flexible(
                    flex: 0,
                    child: Text(
                      item.title,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      item.summary!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: summaryColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ] else
                  Expanded(
                    child: Text(
                      item.title,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                FloraIcon(
                  FloraIcons.chevronRight,
                  size: 22,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsMenuItem {
  final Widget icon;
  final String title;
  final String? summary;
  final VoidCallback onTap;

  const _SettingsMenuItem({
    required this.icon,
    required this.title,
    this.summary,
    required this.onTap,
  });
}
