import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../widgets/flora_origin.dart';
import '../widgets/flora_sheet.dart';
import '../widgets/flora_app_bar.dart';

import '../models/focus_timer.dart';
import '../models/tag_config.dart';
import '../services/focus_timer_controller.dart';
import '../services/failure_messages.dart';
import '../widgets/habit_icon.dart';
import '../widgets/flora_icon.dart';

typedef SaveFocusDuration =
    Future<bool> Function(FocusTimerSession session, int minutes);

typedef SaveFocusNote =
    Future<bool> Function(FocusTimerSession session, String note);

/// 根据专注习惯匹配当前有效标签配置中的默认标签，未命中则不强塞无效标签。
List<String> resolveFocusHabitAutoTags(
  String habitKey,
  String displayName,
  TagConfig tagConfig,
) {
  final available = <String>{
    for (final domain in tagConfig.domains) ...[
      domain.name,
      for (final topic in domain.topics) topic.name,
    ],
    for (final method in tagConfig.methods) method.name,
  };
  final preferred = switch (habitKey) {
    'reading' => '阅读笔记',
    'language' => '语言学习',
    _ => displayName.trim(),
  };
  if (preferred.isNotEmpty && available.contains(preferred)) {
    return [preferred];
  }
  return const [];
}

class FocusTimerScreen extends StatefulWidget {
  final FocusTimerController controller;
  final SaveFocusDuration onSave;
  final SaveFocusNote? onSaveNote;
  final VoidCallback? onPositiveFeedback;
  final bool openFinishOnStart;

  const FocusTimerScreen({
    super.key,
    required this.controller,
    required this.onSave,
    this.onSaveNote,
    this.onPositiveFeedback,
    this.openFinishOnStart = false,
  });

  @override
  State<FocusTimerScreen> createState() => _FocusTimerScreenState();
}

class _FocusTimerScreenState extends State<FocusTimerScreen> {
  bool _saving = false;
  bool _finishSheetOpen = false;
  bool _didTriggerAutoFinish = false;
  late int _handledFinishVersion;

  @override
  void initState() {
    super.initState();
    _handledFinishVersion = widget.controller.finishRequestVersion;
    widget.controller.addListener(_onControllerChanged);
    if (widget.openFinishOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _didTriggerAutoFinish) return;
        final session = widget.controller.session;
        if (session != null && !_saving && !_finishSheetOpen) {
          _didTriggerAutoFinish = true;
          _finish(session);
        }
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final version = widget.controller.finishRequestVersion;
    if (version == _handledFinishVersion) return;
    _handledFinishVersion = version;
    final session = widget.controller.session;
    if (!mounted || session == null || _saving || _finishSheetOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final latest = widget.controller.session;
      if (!mounted || latest == null || _saving || _finishSheetOpen) return;
      _finish(latest);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final session = widget.controller.session;
        if (session == null) {
          if (_saving) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          return const Scaffold(body: Center(child: Text('没有正在进行的专注计时')));
        }
        final seconds = widget.controller.elapsedSeconds();
        final color = Color(session.colorArgb);
        return Scaffold(
          appBar: FloraAppBar(title: const Text('专注计时')),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final diameter = math.min(292.0, constraints.maxWidth - 48);
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(0, constraints.maxHeight - 32),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                HabitIcon(session.icon, size: 22, color: color),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    session.displayName,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 28),
                            Semantics(
                              label:
                                  '${session.displayName}，已专注 ${_formatDuration(seconds)}',
                              value: session.isRunning ? '专注中' : '已暂停',
                              child: SizedBox(
                                width: diameter,
                                height: diameter,
                                child: CustomPaint(
                                  painter: _FocusTimerRingPainter(
                                    progress:
                                        (seconds %
                                            const Duration(
                                              hours: 1,
                                            ).inSeconds) /
                                        const Duration(hours: 1).inSeconds,
                                    color: color,
                                    trackColor: Theme.of(context).dividerColor,
                                    strokeWidth: 12,
                                  ),
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _formatDuration(seconds),
                                          style: Theme.of(context)
                                              .textTheme
                                              .displaySmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          session.isRunning ? '专注中' : '已暂停',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                color: color,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              session.dailyTargetMinutes == null
                                  ? '今天已记录 ${session.currentMinutes} 分钟'
                                  : '今天已记录 ${session.currentMinutes} / ${session.dailyTargetMinutes} 分钟',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 32),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed:
                                    widget.controller.isBusy ||
                                        _saving ||
                                        session.hasPendingSave
                                    ? null
                                    : session.isRunning
                                    ? widget.controller.pause
                                    : widget.controller.resume,
                                icon: FloraIcon(
                                  session.isRunning
                                      ? FloraIcons.pause
                                      : FloraIcons.play,
                                  size: 20,
                                ),
                                label: Text(session.isRunning ? '暂停' : '继续'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Builder(
                                builder: (anchorContext) => FilledButton.icon(
                                  onPressed: widget.controller.isBusy || _saving
                                      ? null
                                      : () => FloraOrigin.run(
                                          anchorContext,
                                          () => _finish(session),
                                        ),
                                  icon: const FloraIcon(FloraIcons.check),
                                  label: Text(
                                    session.hasPendingSave ? '重试保存' : '完成',
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _finish(FocusTimerSession session) async {
    if (_finishSheetOpen) return;
    _finishSheetOpen = true;
    final seconds = widget.controller.elapsedSeconds();
    final minutes = session.pendingSaveMinutes ?? seconds ~/ 60;
    final showNoteField = minutes > 0 && widget.onSaveNote != null;
    _FinishResult? result;
    try {
      result = await showFloraSheet<_FinishResult>(
        context: context,
        slideFromBottom: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) => _FinishFocusSheet(
          minutes: minutes,
          showNoteField: showNoteField,
        ),
      );
    } finally {
      _finishSheetOpen = false;
    }
    if (!mounted || result == null) return;

    if (result.action == _FinishAction.discard) {
      final ok = await widget.controller.discard();
      if (ok && mounted) Navigator.pop(context, false);
      return;
    }

    setState(() => _saving = true);
    final ok = await widget.controller.save(widget.onSave, minutes: minutes);
    if (!mounted) return;
    if (!ok) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            writeFailureMessage(
              widget.controller.saveError,
              fallback: '保存失败，计时仍保留',
            ),
          ),
        ),
      );
      return;
    }
    var noteFailed = false;
    final note = result.note;
    if (note.isNotEmpty && widget.onSaveNote != null) {
      try {
        noteFailed = !await widget.onSaveNote!(session, note);
      } catch (_) {
        noteFailed = true;
      }
      if (!mounted) return;
    }
    if (noteFailed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('时长已保存，但顺手记发送失败，可稍后补记')),
      );
    } else if (widget.controller.saveCleanupFailed) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已保存，但本地计时状态清理失败，本次不会重复保存')));
    }
    widget.onPositiveFeedback?.call();
    if (mounted) Navigator.pop(context, true);
  }

  static String _formatDuration(int totalSeconds) {
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    return '${hours.toString().padLeft(2, '0')}'
        ':${minutes.toString().padLeft(2, '0')}'
        ':${seconds.toString().padLeft(2, '0')}';
  }
}

enum _FinishAction { save, discard }

class _FinishResult {
  final _FinishAction action;
  final String note;

  const _FinishResult(this.action, {this.note = ''});
}

class _FinishFocusSheet extends StatefulWidget {
  final int minutes;
  final bool showNoteField;

  const _FinishFocusSheet({
    required this.minutes,
    required this.showNoteField,
  });

  @override
  State<_FinishFocusSheet> createState() => _FinishFocusSheetState();
}

class _FinishFocusSheetState extends State<_FinishFocusSheet> {
  final _noteController = TextEditingController();

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final minutes = widget.minutes;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('结束这次专注？', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              minutes > 0 ? '本次可保存 $minutes 分钟' : '本次不足 1 分钟，不会写入日记',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (widget.showNoteField) ...[
              const SizedBox(height: 14),
              TextField(
                key: const Key('focus_finish_note_field'),
                controller: _noteController,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  hintText: '顺手记一句今天的收获？（可选）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(
                      context,
                      const _FinishResult(_FinishAction.discard),
                    ),
                    child: const Text('放弃本次'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: minutes == 0
                        ? null
                        : () => Navigator.pop(
                            context,
                            _FinishResult(
                              _FinishAction.save,
                              note: _noteController.text.trim(),
                            ),
                          ),
                    child: Text(minutes == 0 ? '不足 1 分钟' : '保存 $minutes 分钟'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FocusTimerRingPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  const _FocusTimerRingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2 - strokeWidth;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = trackColor.withAlpha(70);
    final progressPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawCircle(center, radius, trackPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.max(0.015, math.pi * 2 * progress),
      false,
      progressPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _FocusTimerRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}
