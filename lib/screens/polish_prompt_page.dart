import 'package:flutter/material.dart';

import '../models/ai_config.dart';
import '../services/ai_config_repository.dart';
import '../services/polisher_service.dart';
import '../widgets/flora_page_scaffold.dart';
import '../widgets/flora_success_snackbar.dart';

/// 润色提示词编辑页。
class PolishPromptPage extends StatefulWidget {
  const PolishPromptPage({super.key});

  @override
  State<PolishPromptPage> createState() => _PolishPromptPageState();
}

class _PolishPromptPageState extends State<PolishPromptPage> {
  final _promptController = TextEditingController();
  final _coachPromptController = TextEditingController();
  final _monthlyPromptController = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = AIConfigRepository();
    final config = await repo.loadAIConfig();
    if (!mounted) return;
    setState(() {
      _promptController.text = _effectivePrompt(
        config.polishPrompt,
        PolisherService.defaultPolishPrompt,
      );
      _coachPromptController.text = _effectivePrompt(
        config.coachPrompt,
        PolisherService.defaultCoachPrompt,
      );
      _monthlyPromptController.text = _effectivePrompt(
        config.monthlyInsightPrompt,
        PolisherService.defaultMonthlyInsightPrompt,
      );
    });
  }

  String _effectivePrompt(String? saved, String fallback) {
    final trimmed = saved?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : fallback;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final repo = AIConfigRepository();
      final config = await repo.loadAIConfig();
      final updated = AIConfig(
        enabled: config.enabled,
        name: config.name,
        baseUrl: config.baseUrl,
        apiKey: config.apiKey,
        model: config.model,
        polishPrompt: _promptController.text,
        coachPrompt: _coachPromptController.text,
        monthlyInsightPrompt: _monthlyPromptController.text,
      );
      await repo.saveAIConfig(updated);
      if (!mounted) return;
      showFloraSuccessSnackBar(context, '已保存');
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('保存失败')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _resetPolishPrompt() {
    setState(() {
      _promptController.text = PolisherService.defaultPolishPrompt;
    });
  }

  void _resetCoachPrompt() {
    setState(() {
      _coachPromptController.text = PolisherService.defaultCoachPrompt;
    });
  }

  void _resetMonthlyPrompt() {
    setState(() {
      _monthlyPromptController.text = PolisherService.defaultMonthlyInsightPrompt;
    });
  }

  @override
  void dispose() {
    _promptController.dispose();
    _coachPromptController.dispose();
    _monthlyPromptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return FloraPageScaffold(
      title: '润色提示词',
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _PromptEditorSection(
            title: '润色提示词',
            controller: _promptController,
            maxLines: 5,
            minLines: 3,
            onReset: _resetPolishPrompt,
          ),
          const SizedBox(height: 24),
          _PromptEditorSection(
            title: '今日回顾提示词',
            controller: _coachPromptController,
            maxLines: 8,
            minLines: 4,
            onReset: _resetCoachPrompt,
          ),
          const SizedBox(height: 24),
          _PromptEditorSection(
            title: '月度洞察提示词',
            controller: _monthlyPromptController,
            fieldKey: const ValueKey('monthly_insight_prompt_field'),
            resetButtonKey: const ValueKey('reset_monthly_prompt_button'),
            maxLines: 8,
            minLines: 4,
            onReset: _resetMonthlyPrompt,
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _saving ? null : _save,
            child: _saving
                ? SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.colorScheme.onPrimary,
                    ),
                  )
                : const Text('保存'),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _PromptEditorSection extends StatelessWidget {
  final String title;
  final TextEditingController controller;
  final Key? fieldKey;
  final Key? resetButtonKey;
  final int maxLines;
  final int minLines;
  final VoidCallback onReset;

  const _PromptEditorSection({
    required this.title,
    required this.controller,
    this.fieldKey,
    this.resetButtonKey,
    required this.maxLines,
    required this.minLines,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        TextField(
          key: fieldKey,
          controller: controller,
          maxLines: maxLines,
          minLines: minLines,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
          ),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton(
            key: resetButtonKey,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 32),
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 4,
              ),
              textStyle: const TextStyle(fontSize: 12),
              tapTargetSize: MaterialTapTargetSize.padded,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: onReset,
            child: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('恢复默认', maxLines: 1),
            ),
          ),
        ),
      ],
    );
  }
}
