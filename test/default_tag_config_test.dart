import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:litchi_journal_flutter/models/default_tag_config.dart';
import 'package:litchi_journal_flutter/models/tag_config.dart';
import 'package:litchi_journal_flutter/services/api_client.dart';
import 'package:litchi_journal_flutter/services/api_config.dart';
import 'package:litchi_journal_flutter/services/tag_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('默认标签体系精简为 5 领域 17 主题 4 方法且名称互斥', () {
    const config = DefaultTagConfig.value;
    expect(config.domains.map((d) => d.name), [
      '亲子',
      '工作',
      '技术',
      '学习',
      '生活',
    ]);
    expect(
      config.domains.map((d) => d.topics.map((t) => t.name).toList()),
      [
        ['陪伴日常', '成长观察', '自主探索', '情绪引导'],
        ['任务执行', '问题解决', '效率管理'],
        ['开发实现', '排错调试', '工具折腾'],
        ['知识学习', '阅读笔记', '语言学习'],
        ['日常记录', '消费种草', '情绪感受', '兴趣娱乐'],
      ],
    );
    expect(config.methods.map((m) => m.name), ['反思', '方法论', '问题分析', '回忆']);

    final allNames = [
      ...config.domains.map((d) => d.name),
      ...config.domains.expand((d) => d.topics.map((t) => t.name)),
      ...config.methods.map((m) => m.name),
    ];
    expect(allNames.length, 26);
    expect(allNames.toSet().length, allNames.length);
  });

  test('TagRepository 联网时优先同步服务端最新标签并刷新旧缓存', () async {
    const oldConfig = TagConfig(
      domains: [
        TagDomain(
          id: 'old-domain',
          name: '育儿',
          order: 0,
          topics: [TagTopic(id: 'old-topic', name: '教育引导', order: 0)],
        ),
      ],
      methods: [TagMethod(id: 'reflect', name: '反思', order: 0)],
    );
    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://test.local', token: 'test-token'),
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode(DefaultTagConfig.value.toJson()),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
    FlutterSecureStorage.setMockInitialValues({
      'tag_config:${apiClient.readingCacheNamespace}': jsonEncode(
        oldConfig.toJson(),
      ),
    });

    final repo = TagRepository(apiClient: apiClient);
    final loaded = await repo.loadTagConfig();
    expect(loaded.domains.map((d) => d.name), ['亲子', '工作', '技术', '学习', '生活']);

    final cached = await repo.cachedTagConfig();
    expect(cached?.domains.map((d) => d.name), ['亲子', '工作', '技术', '学习', '生活']);
  });

  test('TagRepository 远程失败时回退本地缓存', () async {
    const cachedConfig = TagConfig(
      domains: [
        TagDomain(
          id: 'cached-domain',
          name: '缓存领域',
          order: 0,
          topics: [TagTopic(id: 'cached-topic', name: '缓存主题', order: 0)],
        ),
      ],
      methods: [TagMethod(id: 'reflect', name: '反思', order: 0)],
    );
    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://test.local', token: 'test-token'),
      httpClient: MockClient((_) async => http.Response('{}', 503)),
    );
    FlutterSecureStorage.setMockInitialValues({
      'tag_config:${apiClient.readingCacheNamespace}': jsonEncode(
        cachedConfig.toJson(),
      ),
    });

    final repo = TagRepository(apiClient: apiClient);
    final loaded = await repo.loadTagConfig();
    expect(loaded.domains.map((d) => d.name), ['缓存领域']);
  });

  test('TagRepository 远程返回空配置时不污染本地缓存并回退旧缓存', () async {
    const cachedConfig = TagConfig(
      domains: [
        TagDomain(
          id: 'cached-domain',
          name: '缓存领域',
          order: 0,
          topics: [TagTopic(id: 'cached-topic', name: '缓存主题', order: 0)],
        ),
      ],
      methods: [TagMethod(id: 'reflect', name: '反思', order: 0)],
    );
    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://test.local', token: 'test-token'),
      httpClient: MockClient(
        (_) async => http.Response(
          '{"domains":[],"methods":[]}',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
    FlutterSecureStorage.setMockInitialValues({
      'tag_config:${apiClient.readingCacheNamespace}': jsonEncode(
        cachedConfig.toJson(),
      ),
    });

    final repo = TagRepository(apiClient: apiClient);
    final loaded = await repo.loadTagConfig();
    expect(loaded.domains.map((d) => d.name), ['缓存领域']);
    final stillCached = await repo.cachedTagConfig();
    expect(stillCached?.domains.map((d) => d.name), ['缓存领域']);
  });
}
