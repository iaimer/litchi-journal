import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:litchi_journal_flutter/models/ai_config.dart';
import 'package:litchi_journal_flutter/models/habit_settings.dart';
import 'package:litchi_journal_flutter/screens/ai_settings_screen.dart';
import 'package:litchi_journal_flutter/screens/monthly_report_screen.dart';
import 'package:litchi_journal_flutter/screens/past_screen.dart';
import 'package:litchi_journal_flutter/screens/polish_prompt_page.dart';
import 'package:litchi_journal_flutter/services/ai_config_repository.dart';
import 'package:litchi_journal_flutter/services/api_client.dart';
import 'package:litchi_journal_flutter/services/api_config.dart';
import 'package:litchi_journal_flutter/services/habit_settings_repository.dart';
import 'package:litchi_journal_flutter/services/polisher_service.dart';
import 'package:litchi_journal_flutter/theme/app_theme.dart';
import 'package:litchi_journal_flutter/widgets/habit_icon.dart';

Uint8List _fakePngBytes(int r, int g, int b) {
  final image = img.Image(width: 8, height: 8);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodePng(image));
}

http.Response _jsonResponse(Object body, {int status = 200}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

class _MemoryAIStorage implements AIConfigStorage {
  AIConfig config;
  _MemoryAIStorage(this.config);

  @override
  Future<String?> read(String key) async => jsonEncode(config.toJson());

  @override
  Future<void> write(String key, String value) async {
    config = AIConfig.fromJson(jsonDecode(value) as Map<String, dynamic>);
  }

  @override
  Future<void> delete(String key) async {
    config = const AIConfig();
  }
}

class _MemoryHabitStorage implements HabitSettingsStorage {
  HabitSettings settings;
  _MemoryHabitStorage(this.settings);

  @override
  Future<String?> read(String key) async => jsonEncode(settings.toJson());

  @override
  Future<void> write(String key, String value) async {
    settings = HabitSettings.fromJson(jsonDecode(value) as Map<String, dynamic>);
  }

  @override
  Future<void> delete(String key) async {
    settings = HabitSettings.defaults;
  }
}

Map<String, dynamic> _sampleReportPayload({
  String yearMonth = '2026-11',
  bool exists = true,
  int diaryCount = 14,
  List<Map<String, dynamic>>? moments,
  List<Map<String, dynamic>>? habitSummary,
}) {
  final defaultMoments = moments ??
      [
        {
          'filename': 'Image-20261129-001.jpg',
          'dateLabel': '11 · 29',
          'title': '长广溪湿地公园',
          'story': '暖阳下带两个孩子散步两小时。',
        },
        {
          'filename': 'Image-20261101-001.jpg',
          'dateLabel': '11 · 01',
          'title': '客厅小剧场',
          'story': '姐弟俩拉着爸妈当观众。',
        },
      ];
  return {
    'yearMonth': yearMonth,
    'exists': exists,
    'diaryCount': diaryCount,
    'availableMonths': ['2026-11', '2026-10', '2026-09'],
    'yearlyReportMonths': exists ? ['2026-11', '2026-10'] : ['2026-10'],
    'habitSummary': habitSummary ??
        [
          {
            'id': 'language',
            'name': '学语言',
            'totalMinutes': 174,
            'deltaMinutes': 26,
            'isBuiltIn': true,
          },
          {
            'id': 'reading',
            'name': '阅读 / 共读',
            'totalMinutes': 7,
            'deltaMinutes': null,
            'isBuiltIn': true,
          },
        ],
    'report': exists
        ? {
            'yearMonth': yearMonth,
            'theme': '慢慢拿回节奏',
            'quote': '不需要每天满分，能随时接回来就是很好的节奏。',
            'cover': defaultMoments.isNotEmpty
                ? defaultMoments.first['filename']
                : '',
            'moments': defaultMoments,
            'sections': [
              {
                'title': '悄悄发生的变化',
                'content': '从被外部节奏拉扯，慢慢走回自己做主。\n\n也终于给晚间留出了收口。',
                'bullets': <String>[],
              },
              {
                'title': '下个月，可以轻轻试一试',
                'content': '',
                'bullets': [
                  '**把多邻国往前挪一小段**：留给睡眠。',
                  '**给晚间折腾留个收口**：到点存档。',
                ],
              },
            ],
            'updatedAt': '2026-12-07T00:00:00.000Z',
            'rawMarkdown': '',
          }
        : null,
  };
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('renders generated monthly report, expands moment card, swaps cover via PATCH, shows pure minutes with habit color, and opens yearly sheet', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var currentMoments = [
      {
        'filename': 'Image-20261129-001.jpg',
        'dateLabel': '11 · 29',
        'title': '长广溪湿地公园',
        'story': '暖阳下带两个孩子散步两小时。',
      },
      {
        'filename': 'Image-20261101-001.jpg',
        'dateLabel': '11 · 01',
        'title': '客厅小剧场',
        'story': '姐弟俩拉着爸妈当观众。',
      },
    ];
    String? patchedCover;

    final mockClient = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/v1/reports/monthly/2026-11') {
        return _jsonResponse(_sampleReportPayload(moments: currentMoments));
      }
      if (req.method == 'GET' && req.url.path == '/api/v1/reports/monthly/2026-10') {
        return _jsonResponse(
          _sampleReportPayload(yearMonth: '2026-10', moments: const []),
        );
      }
      if (req.method == 'PATCH' &&
          req.url.path == '/api/v1/reports/monthly/2026-11/cover') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        patchedCover = body['cover'] as String;
        currentMoments = [currentMoments[1], currentMoments[0]];
        return _jsonResponse({
          'yearMonth': '2026-11',
          'report': _sampleReportPayload(moments: currentMoments)['report'],
        });
      }
      if (req.url.path.contains('/api/v1/diary/image/render/')) {
        final bytes = req.url.path.contains('20261101')
            ? _fakePngBytes(78, 122, 168)
            : _fakePngBytes(196, 128, 92);
        return http.Response.bytes(bytes, 200);
      }
      return http.Response('not found', 404);
    });

    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://example.com', token: 'token'),
      httpClient: mockClient,
    );

    const customLangColor = Color(0xFF336699);
    final habitRepo = HabitSettingsRepository(
      storage: _MemoryHabitStorage(
        HabitSettings(
          statusMap: HabitSettings.defaults.statusMap,
          colorMap: {'language': customLangColor.toARGB32()},
          displayNameMap: const {'language': '英语打卡'},
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MonthlyReportScreen(
          apiClient: apiClient,
          initialYearMonth: '2026-11',
          habitSettingsRepo: habitRepo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('十一月'), findsOneWidget);
    expect(find.text('慢慢拿回节奏'), findsOneWidget);
    // 大数字旁带轻量「分钟」单位，正文按自然段渲染且建议带数字序号
    expect(find.text('174'), findsOneWidget);
    expect(find.text('+26'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('分钟'), findsNWidgets(2));
    expect(find.text('从被外部节奏拉扯，慢慢走回自己做主。'), findsOneWidget);
    expect(find.text('也终于给晚间留出了收口。'), findsOneWidget);
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget);

    // 习惯名称与图标使用配置色
    final langLabel = tester.widget<Text>(find.text('英语打卡'));
    expect(langLabel.style?.color, isNotNull);
    final langIcon = tester.widget<HabitIcon>(find.byType(HabitIcon).first);
    expect(langIcon.color, langLabel.style?.color);

    // 展开第一张瞬间卡片显示记忆短句
    expect(find.text('暖阳下带两个孩子散步两小时。'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('moment_card_Image-20261129-001.jpg')));
    await tester.pumpAndSettle();
    expect(find.text('暖阳下带两个孩子散步两小时。'), findsOneWidget);

    // 点击第二张卡片星标设为主图
    await tester.ensureVisible(
      find.byKey(const ValueKey('moment_star_Image-20261101-001.jpg')),
    );
    await tester.tap(
      find.byKey(const ValueKey('moment_star_Image-20261101-001.jpg')),
    );
    await tester.pumpAndSettle();
    expect(patchedCover, 'Image-20261101-001.jpg');

    // 点击底部年度合集入口
    await tester.ensureVisible(find.byKey(const Key('monthly_yearly_entry')));
    await tester.tap(find.byKey(const Key('monthly_yearly_entry')));
    await tester.pumpAndSettle();
    expect(find.text('2026 · 这一年'), findsWidgets);
    await tester.ensureVisible(find.text('10月'));
    await tester.tap(find.text('10月'));
    await tester.pumpAndSettle();
    expect(find.text('十月'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un-generated month triggers source -> AI -> save -> refresh flow', (tester) async {
    var reportCreated = false;
    String? savedMarkdown;

    final serverMock = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/v1/reports/monthly/2026-11') {
        return _jsonResponse(
          _sampleReportPayload(exists: reportCreated, moments: const []),
        );
      }
      if (req.method == 'GET' &&
          req.url.path == '/api/v1/reports/monthly/2026-11/source') {
        return _jsonResponse({
          'yearMonth': '2026-11',
          'diaryCount': 5,
          'habitSummary': [
            {
              'id': 'language',
              'name': '学语言',
              'totalMinutes': 174,
              'deltaMinutes': 26,
              'isBuiltIn': true,
            },
          ],
          'entriesText': '[2026-11-29]\n天气很好，一起去散步。',
          'photoCandidates': <Map<String, dynamic>>[],
          'previousReports': <Map<String, dynamic>>[],
        });
      }
      if (req.method == 'PUT' && req.url.path == '/api/v1/reports/monthly/2026-11') {
        reportCreated = true;
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        savedMarkdown = body['markdown'] as String;
        return _jsonResponse({
          'yearMonth': '2026-11',
          'exists': true,
          'report': _sampleReportPayload(exists: true, moments: const [])['report'],
        });
      }
      return http.Response('not found', 404);
    });

    final aiMock = MockClient((req) async {
      return _jsonResponse({
        'choices': [
          {
            'message': {
              'content': '''
[主题]
慢慢拿回节奏

[引语]
不需要每天满分，能随时接回来就是很好的节奏。

[留存瞬间]

[悄悄发生的变化]
本月开始变得松弛而坚定。

[反复出现的模式]
习惯照顾别人后才照顾自己。

[正在起作用的支点]
每天不间断的小步伐积累。

[下个月，可以轻轻试一试]
- **早点睡**：把学习时间往前挪。
''',
            },
          },
        ],
      });
    });

    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://example.com', token: 'token'),
      httpClient: serverMock,
    );
    final aiRepo = AIConfigRepository(
      storage: _MemoryAIStorage(
        const AIConfig(
          enabled: true,
          name: 'OpenAI API',
          baseUrl: 'https://api.openai.com',
          apiKey: 'sk-test',
          model: 'gpt-4o-mini',
        ),
      ),
    );
    final polisher = PolisherService(httpClient: aiMock);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MonthlyReportScreen(
          apiClient: apiClient,
          initialYearMonth: '2026-11',
          aiConfigRepo: aiRepo,
          polisherService: polisher,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('monthly_generate_button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('monthly_generate_button')));
    await tester.pumpAndSettle();

    expect(savedMarkdown, contains('慢慢拿回节奏'));
    expect(find.text('月度洞察'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('supports empty month, >2 habits at 4x font scale without overflow, and prevents stale month overwrite', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final octCompleter = Completer<http.Response>();

    final mockClient = MockClient((req) async {
      if (req.url.path == '/api/v1/reports/monthly/2026-11') {
        return _jsonResponse(
          _sampleReportPayload(
            habitSummary: const [
              {
                'id': 'language',
                'name': '学语言',
                'totalMinutes': 174,
                'deltaMinutes': 26,
                'isBuiltIn': true,
              },
              {
                'id': 'reading',
                'name': '阅读 / 共读',
                'totalMinutes': 45,
                'deltaMinutes': -5,
                'isBuiltIn': true,
              },
              {
                'id': '冥想',
                'name': '正念冥想练习',
                'totalMinutes': 120,
                'deltaMinutes': 30,
                'isBuiltIn': false,
              },
            ],
          ),
        );
      }
      if (req.url.path.contains('/api/v1/diary/image/render/')) {
        return http.Response.bytes(_fakePngBytes(120, 150, 130), 200);
      }
      if (req.url.path == '/api/v1/reports/monthly/2026-10') {
        return octCompleter.future;
      }
      if (req.url.path == '/api/v1/reports/monthly/2026-09') {
        return _jsonResponse(
          _sampleReportPayload(
            yearMonth: '2026-09',
            exists: false,
            diaryCount: 0,
            moments: const [],
            habitSummary: const [],
          ),
        );
      }
      return http.Response('not found', 404);
    });

    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://example.com', token: 'token'),
      httpClient: mockClient,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(4.0),
          ),
          child: child!,
        ),
        home: MonthlyReportScreen(
          apiClient: apiClient,
          initialYearMonth: '2026-11',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('174'), findsOneWidget);
    expect(find.text('120'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 4× 字号下展开瞬间卡片与打开年度概览弹窗均不溢出
    final firstMomentFinder =
        find.byKey(const ValueKey('moment_card_Image-20261129-001.jpg'));
    await tester.ensureVisible(firstMomentFinder);
    await tester.pumpAndSettle();
    await tester.tap(firstMomentFinder);
    await tester.pumpAndSettle();
    expect(find.text('暖阳下带两个孩子散步两小时。'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byKey(const Key('monthly_yearly_entry')));
    await tester.tap(find.byKey(const Key('monthly_yearly_entry')));
    await tester.pumpAndSettle();
    expect(find.text('12月'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tapAt(const Offset(160, 30));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, 600));
    await tester.pumpAndSettle();

    // 快速连点两次「上个月」从 11月 -> 10月(慢) -> 9月(快)，之后释放10月响应，应保持显示9月空态
    await tester.tap(find.byKey(const Key('monthly_prev_month')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('monthly_prev_month')));
    await tester.pumpAndSettle();

    octCompleter.complete(
      _jsonResponse(_sampleReportPayload(yearMonth: '2026-10')),
    );
    await tester.pumpAndSettle();

    expect(find.text('九月'), findsOneWidget);
    expect(find.text('这个月还没有日记记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PolishPromptPage edits/resets monthlyInsightPrompt and AiSettingsScreen preserves it', (tester) async {
    const initialCustomPrompt = '我的定制月报提示词';
    FlutterSecureStorage.setMockInitialValues({
      'ai_config': jsonEncode(
        const AIConfig(
          enabled: true,
          name: 'OpenAI API',
          baseUrl: 'https://api.openai.com',
          apiKey: 'sk-old',
          model: 'gpt-4o-mini',
          polishPrompt: '自定义润色',
          coachPrompt: '自定义回顾',
          monthlyInsightPrompt: initialCustomPrompt,
        ).toJson(),
      ),
    });

    // 1. 打开 AI 设置页修改 Model 并保存，确认不覆盖 monthlyInsightPrompt
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AiSettingsScreen(
          apiConfig: ApiConfig(baseUrl: 'https://example.com', token: 'token'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'gpt-4o-mini'),
      'gpt-4.1-mini',
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(ElevatedButton, '保存 AI 配置'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(ElevatedButton, '保存 AI 配置'));
    await tester.pumpAndSettle();

    final repo = AIConfigRepository();
    var saved = await repo.loadAIConfig();
    expect(saved.model, 'gpt-4.1-mini');
    expect(saved.monthlyInsightPrompt, initialCustomPrompt);

    // 2. 打开提示词设置页，检查回显与恢复默认
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const PolishPromptPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(initialCustomPrompt), findsOneWidget);
    final listScrollable = find
        .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('reset_monthly_prompt_button')),
      300,
      scrollable: listScrollable,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('reset_monthly_prompt_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reset_monthly_prompt_button')));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.widgetWithText(ElevatedButton, '保存'),
      300,
      scrollable: listScrollable,
    );
    await tester.ensureVisible(find.widgetWithText(ElevatedButton, '保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, '保存'));
    await tester.pumpAndSettle();

    saved = await repo.loadAIConfig();
    expect(
      saved.monthlyInsightPrompt?.trim(),
      PolisherService.defaultMonthlyInsightPrompt.trim(),
    );
  });

  testWidgets('PastScreen exposes monthly report button in header and opens MonthlyReportScreen', (tester) async {
    final mockClient = MockClient((req) async {
      if (req.url.path == '/api/v1/history/gallery') {
        return _jsonResponse({'months': [], 'nextCursor': null});
      }
      if (req.url.path.startsWith('/api/v1/history/')) {
        return _jsonResponse({'year': 2026, 'month': 12, 'diaries': []});
      }
      if (req.url.path.startsWith('/api/v1/diary/')) {
        return http.Response('not found', 404);
      }
      if (req.url.path.startsWith('/api/v1/reports/monthly/')) {
        return _jsonResponse(
          _sampleReportPayload(
            yearMonth: '2026-12',
            exists: false,
            diaryCount: 0,
            moments: const [],
            habitSummary: const [],
          ),
        );
      }
      return http.Response('not found', 404);
    });

    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://example.com', token: 'token'),
      httpClient: mockClient,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: PastScreen(apiClient: apiClient)),
      ),
    );
    await tester.pumpAndSettle();

    final btn = find.byKey(const Key('past_monthly_report_button'));
    expect(btn, findsOneWidget);
    await tester.tap(btn);
    await tester.pumpAndSettle();

    expect(find.byType(MonthlyReportScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('asks confirmation before overwriting existing monthly report', (tester) async {
    var putCount = 0;
    final serverMock = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/v1/reports/monthly/2026-11') {
        return _jsonResponse(_sampleReportPayload(moments: const []));
      }
      if (req.method == 'GET' && req.url.path == '/api/v1/reports/monthly/2026-11/source') {
        return _jsonResponse({
          'yearMonth': '2026-11',
          'diaryCount': 5,
          'habitSummary': <Map<String, dynamic>>[],
          'entriesText': '[2026-11-29]\n天气很好。',
          'photoCandidates': <Map<String, dynamic>>[],
          'previousReports': <Map<String, dynamic>>[],
        });
      }
      if (req.method == 'PUT' && req.url.path == '/api/v1/reports/monthly/2026-11') {
        putCount++;
        return _jsonResponse({
          'yearMonth': '2026-11',
          'exists': true,
          'report': _sampleReportPayload(moments: const [])['report'],
        });
      }
      return http.Response('not found', 404);
    });
    final aiRepo = AIConfigRepository(
      storage: _MemoryAIStorage(
        const AIConfig(
          enabled: true,
          name: 'OpenAI API',
          baseUrl: 'https://api.openai.com',
          apiKey: 'sk-test',
          model: 'gpt-4o-mini',
        ),
      ),
    );
    final polisher = PolisherService(
      httpClient: MockClient(
        (_) async => _jsonResponse({
          'choices': [
            {
              'message': {'content': '[主题]\n重新生成\n[悄悄发生的变化]\n测试'},
            },
          ],
        }),
      ),
    );
    final apiClient = ApiClient(
      ApiConfig(baseUrl: 'https://example.com', token: 'token'),
      httpClient: serverMock,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MonthlyReportScreen(
          apiClient: apiClient,
          initialYearMonth: '2026-11',
          aiConfigRepo: aiRepo,
          polisherService: polisher,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('monthly_regenerate_button')));
    await tester.pumpAndSettle();
    expect(find.text('重新整理本月洞察？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(putCount, 0);

    await tester.tap(find.byKey(const Key('monthly_regenerate_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新整理'));
    await tester.pumpAndSettle();
    expect(putCount, 1);
    expect(tester.takeException(), isNull);
  });
}
