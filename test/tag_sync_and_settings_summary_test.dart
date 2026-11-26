import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:litchi_journal_flutter/models/ai_config.dart';
import 'package:litchi_journal_flutter/models/default_tag_config.dart';
import 'package:litchi_journal_flutter/models/tag_config.dart';
import 'package:litchi_journal_flutter/models/tag_settings.dart';
import 'package:litchi_journal_flutter/screens/settings_page.dart';
import 'package:litchi_journal_flutter/screens/tag_settings_page.dart';
import 'package:litchi_journal_flutter/services/ai_config_repository.dart';
import 'package:litchi_journal_flutter/services/api_client.dart';
import 'package:litchi_journal_flutter/services/api_config.dart';
import 'package:litchi_journal_flutter/services/tag_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('标签管理服务端单轨同步', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
    });

    testWidgets('单轨模式隐藏停用项，编辑名称直接 PUT 到服务端并刷新缓存', (tester) async {
      final savedPayloads = <Map<String, dynamic>>[];
      final apiClient = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test-token'),
        httpClient: MockClient((request) async {
          if (request.method == 'PUT' &&
              request.url.path == '/api/v1/settings/tags') {
            savedPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response('{"success":true}', 200);
          }
          return http.Response(
            jsonEncode(DefaultTagConfig.value.toJson()),
            200,
          );
        }),
      );
      final repo = TagRepository(apiClient: apiClient);

      await tester.pumpWidget(
        MaterialApp(
          home: TagSettingsPage(
            initialSettings: TagSettings.fromTagConfig(DefaultTagConfig.value),
            tagConfig: DefaultTagConfig.value,
            tagRepository: repo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('亲子'));
      await tester.pumpAndSettle();
      expect(find.text('停用'), findsNothing);
      expect(find.text('编辑'), findsOneWidget);

      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '家庭亲子');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      expect(savedPayloads, hasLength(1));
      final domains = savedPayloads.first['domains'] as List;
      expect((domains.first as Map<String, dynamic>)['name'], '家庭亲子');
      final cached = await repo.cachedTagConfig();
      expect(cached?.domains.first.name, '家庭亲子');
    });

    testWidgets('单轨模式删除最后一个领域被拦截且不发请求', (tester) async {
      var putCount = 0;
      const singleDomain = TagConfig(
        domains: [
          TagDomain(
            id: 'only',
            name: '唯一领域',
            order: 0,
            topics: [TagTopic(id: 't1', name: '唯一主题', order: 0)],
          ),
        ],
        methods: [],
      );
      final apiClient = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test-token'),
        httpClient: MockClient((request) async {
          if (request.method == 'PUT') putCount++;
          return http.Response('{"success":true}', 200);
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TagSettingsPage(
            initialSettings: TagSettings.fromTagConfig(singleDomain),
            tagConfig: singleDomain,
            tagRepository: TagRepository(apiClient: apiClient),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('唯一领域'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久删除'));
      await tester.pumpAndSettle();

      expect(putCount, 0);
      expect(find.text('至少保留 1 个领域'), findsOneWidget);
      expect(find.text('唯一领域'), findsOneWidget);
    });

    testWidgets('单轨模式服务端保存失败时回滚编辑后的名称并提示错误', (tester) async {
      final apiClient = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test-token'),
        httpClient: MockClient((_) async => http.Response('{"error":"internal"}', 500)),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TagSettingsPage(
            initialSettings: TagSettings.fromTagConfig(DefaultTagConfig.value),
            tagConfig: DefaultTagConfig.value,
            tagRepository: TagRepository(apiClient: apiClient),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('亲子'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '会被回滚');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      expect(find.text('亲子'), findsOneWidget);
      expect(find.text('会被回滚'), findsNothing);
      expect(find.textContaining('保存标签配置失败'), findsOneWidget);
    });
  });

  testWidgets('设置页展示克制状态摘要且窄屏大字不溢出', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await AIConfigRepository().saveAIConfig(
      const AIConfig(
        enabled: true,
        name: 'Gemini',
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
        apiKey: 'key',
        model: 'gemini-3.5-flash-lite',
      ),
    );
    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://test.local', token: 'test-token'),
      httpClient: MockClient((_) async => http.Response('{}', 500)),
    );

    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: SettingsPage(
            apiConfig: ApiConfig(
              baseUrl: 'https://test.local',
              token: 'test-token',
            ),
            apiClient: apiClient,
            tokenConfigured: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('5 领域'), findsOneWidget);
    expect(find.text('已配置'), findsOneWidget);
    expect(find.text('Gemini'), findsOneWidget);
    final rowRect = tester.getRect(find.byKey(const ValueKey('settings-item-外观')));
    final summaryRect = tester.getRect(find.text('跟随系统'));
    expect(summaryRect.right, greaterThan(rowRect.right - 56));
    expect(tester.takeException(), isNull);
  });
}
