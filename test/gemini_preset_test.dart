import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:litchi_journal_flutter/models/ai_config.dart';
import 'package:litchi_journal_flutter/screens/ai_settings_screen.dart';
import 'package:litchi_journal_flutter/services/ai_config_repository.dart';
import 'package:litchi_journal_flutter/services/api_config.dart';
import 'package:litchi_journal_flutter/services/polisher_service.dart';

const _geminiBaseUrl = 'https://generativelanguage.googleapis.com/v1beta/openai';
const _geminiModel = 'gemini-3.5-flash-lite';
const _existingConfig = AIConfig(
  enabled: true,
  name: 'Moonshot',
  baseUrl: 'https://api.moonshot.cn',
  apiKey: 'existing-test-key',
  model: 'moonshot-v1-8k',
  polishPrompt: '保留润色提示词',
  coachPrompt: '保留回顾提示词',
);

Finder _field(String label) => find.widgetWithText(TextField, label);

String? _fieldValue(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller?.text;

Future<void> _openSettings(
  WidgetTester tester, {
  PolisherService? service,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AiSettingsScreen(
        apiConfig: ApiConfig(
          baseUrl: 'https://example.com',
          token: 'test-token',
        ),
        polisherService: service,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('预设列表仅保留 OpenAI、DeepSeek、阿里云百炼与 Gemini', () {
    expect(aiPresets.map((preset) => preset.name), [
      'OpenAI API',
      'DeepSeek',
      '阿里云百炼',
      'Gemini',
    ]);
    expect(aiPresets.map((preset) => preset.baseUrl), [
      'https://api.openai.com',
      'https://api.deepseek.com',
      'https://dashscope.aliyuncs.com/compatible-mode/v1',
      _geminiBaseUrl,
    ]);
    expect(aiPresets.map((preset) => preset.model), [
      'gpt-4o-mini',
      'deepseek-v4-flash',
      'qwen3.7-flash',
      _geminiModel,
    ]);
  });

  for (final suffix in ['', '/', '///']) {
    test('Gemini 连接测试正确拼接 OpenAI 兼容地址且只发送标准字段（尾缀 $suffix）', () async {
      final client = MockClient((request) async {
        expect(request.url.toString(), '$_geminiBaseUrl/chat/completions');
        expect(request.headers['Authorization'], 'Bearer test-gemini-key');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['model'], _geminiModel);
        expect(body['max_tokens'], 16);
        expect(body.containsKey('thinking'), isFalse);
        expect(body.containsKey('enable_thinking'), isFalse);
        return http.Response('{"choices":[{"message":{"content":"OK"}}]}', 200);
      });
      final service = PolisherService(httpClient: client);
      addTearDown(service.dispose);

      final result = await service.testConnection(
        config: AIConfig(
          enabled: true,
          name: 'Gemini',
          baseUrl: '$_geminiBaseUrl$suffix',
          apiKey: 'test-gemini-key',
          model: _geminiModel,
        ),
      );
      expect(result.success, isTrue);
    });
  }

  group('AiSettingsScreen Gemini 预设', () {
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      await AIConfigRepository().saveAIConfig(_existingConfig);
    });

    testWidgets('显示 Gemini 且移除 Moonshot，点击预设仅填表，保存后保留已有 Key 与提示词', (
      tester,
    ) async {
      await _openSettings(tester);
      expect(find.widgetWithText(ActionChip, 'Moonshot'), findsNothing);
      expect(find.widgetWithText(ActionChip, 'Gemini'), findsOneWidget);

      await tester.tap(find.widgetWithText(ActionChip, 'Gemini'));
      await tester.pump();

      expect(_fieldValue(tester, '服务商名称'), 'Gemini');
      expect(_fieldValue(tester, 'Base URL'), _geminiBaseUrl);
      expect(_fieldValue(tester, 'Model'), _geminiModel);
      expect(_fieldValue(tester, 'API Key'), _existingConfig.apiKey);

      final repository = AIConfigRepository();
      expect(
        (await repository.loadAIConfig()).baseUrl,
        _existingConfig.baseUrl,
      );

      await tester.ensureVisible(find.text('保存 AI 配置'));
      await tester.tap(find.text('保存 AI 配置'));
      await tester.pumpAndSettle();

      final saved = await repository.loadAIConfig();
      expect(saved.name, 'Gemini');
      expect(saved.baseUrl, _geminiBaseUrl);
      expect(saved.model, _geminiModel);
      expect(saved.apiKey, _existingConfig.apiKey);
      expect(saved.polishPrompt, _existingConfig.polishPrompt);
      expect(saved.coachPrompt, _existingConfig.coachPrompt);
    });

    testWidgets('点击 Gemini 预设后连接测试使用未保存字段与标准请求', (tester) async {
      final urls = <String>[];
      final bodies = <Map<String, dynamic>>[];
      final service = PolisherService(
        httpClient: MockClient((request) async {
          urls.add(request.url.toString());
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            '{"choices":[{"message":{"content":"OK"}}]}',
            200,
          );
        }),
      );
      addTearDown(service.dispose);

      await _openSettings(tester, service: service);
      await tester.tap(find.widgetWithText(ActionChip, 'Gemini'));
      await tester.pump();

      final testButton = find.byKey(const ValueKey('ai_test_connection'));
      await tester.ensureVisible(testButton);
      await tester.tap(testButton);
      await tester.pumpAndSettle();

      expect(find.text('连接成功'), findsOneWidget);
      expect(urls.last, '$_geminiBaseUrl/chat/completions');
      expect(bodies.last['model'], _geminiModel);
      expect(bodies.last.containsKey('thinking'), isFalse);
      expect(bodies.last.containsKey('enable_thinking'), isFalse);
    });
  });
}
