import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:litchi_journal_flutter/models/gallery_result.dart';
import 'package:litchi_journal_flutter/models/memory_entry.dart';
import 'package:litchi_journal_flutter/screens/past_screen.dart';
import 'package:litchi_journal_flutter/services/api_client.dart';
import 'package:litchi_journal_flutter/services/api_config.dart';
import 'package:litchi_journal_flutter/services/past_memory_service.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('MemoryEntry walkSnippet priority', () {
    test('prefers joyText, then reviewText, then quickNoteText, never coach', () {
      final date = DateTime(2026, 10, 1);

      final allPresent = MemoryEntry(
        date: date,
        displayDate: '10月1日',
        weekday: '星期四',
        imageNames: const ['a.jpg'],
        imageCount: 1,
        joyText: '小确幸文案',
        reviewText: '觉察文案',
        quickNoteText: '随手记文案',
        coachSummary: '当日回顾文案',
        hasAnyContent: true,
      );
      expect(allPresent.walkSnippet, '小确幸文案');
      expect(allPresent.isEligibleForRandomWalk, isTrue);

      final reviewFallback = MemoryEntry(
        date: date,
        displayDate: '10月1日',
        weekday: '星期四',
        imageNames: const ['a.jpg'],
        imageCount: 1,
        reviewText: '觉察文案',
        quickNoteText: '随手记文案',
        coachSummary: '当日回顾文案',
        hasAnyContent: true,
      );
      expect(reviewFallback.walkSnippet, '觉察文案');
      expect(reviewFallback.isEligibleForRandomWalk, isTrue);

      final noteFallback = MemoryEntry(
        date: date,
        displayDate: '10月1日',
        weekday: '星期四',
        imageNames: const ['a.jpg'],
        imageCount: 1,
        quickNoteText: '随手记文案',
        coachSummary: '当日回顾文案',
        hasAnyContent: true,
      );
      expect(noteFallback.walkSnippet, '随手记文案');
      expect(noteFallback.isEligibleForRandomWalk, isTrue);

      final coachOnly = MemoryEntry(
        date: date,
        displayDate: '10月1日',
        weekday: '星期四',
        imageNames: const ['a.jpg'],
        imageCount: 1,
        coachSummary: '当日回顾文案',
        hasAnyContent: true,
      );
      expect(coachOnly.walkSnippet, isNull);
      expect(coachOnly.isEligibleForRandomWalk, isFalse);

      final noImage = MemoryEntry(
        date: date,
        displayDate: '10月1日',
        weekday: '星期四',
        joyText: '有文无图',
        hasAnyContent: true,
      );
      expect(noImage.isEligibleForRandomWalk, isFalse);
    });
  });

  group('PastMemoryService.pickRandomWalkEntry', () {
    test('skips days without snippet or only coach summary and picks valid day', () async {
      final client = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test'),
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/diary/2026-10-01') {
            return http.Response(
              jsonEncode({
                'date': '2026-10-01',
                'title': 'Day 1',
                'raw':
                    '# Day 1\n\n### 🧠 人生教练\n只有当日回顾，不能用于随机漫步。\n\n## 📸 影像记录\n![[only-coach.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (request.url.path == '/api/v1/diary/2026-10-02') {
            return http.Response(
              jsonEncode({
                'date': '2026-10-02',
                'title': 'Day 2',
                'raw':
                    '# Day 2\n\n## ✍️ 随手记 & 灵感\n- **09:10** 随手记兜底正文\n\n### 💡 觉察与迭代\n- **21:00** 觉察优先级高于随手记\n\n## 📸 影像记录\n![[valid.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.dispose);

      final service = PastMemoryService(client);
      final entry = await service.pickRandomWalkEntry(
        galleryDays: const [
          GalleryDay(
            date: '2026-10-01',
            images: ['only-coach.jpg'],
            hasContent: true,
          ),
          GalleryDay(
            date: '2026-10-02',
            images: ['valid.jpg'],
            hasContent: true,
          ),
        ],
        random: Random(1),
      );

      expect(entry, isNotNull);
      expect(entry!.date, DateTime(2026, 10, 2));
      expect(entry.walkSnippet, '觉察优先级高于随手记');
      expect(entry.imageNames, ['valid.jpg']);
    });

    test('excludes current and seen dates, wrapping around when exhausted', () async {
      final client = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test'),
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/diary/2026-10-01') {
            return http.Response(
              jsonEncode({
                'date': '2026-10-01',
                'title': 'Day 1',
                'raw':
                    '# Day 1\n\n## ✍️ 随手记 & 灵感\n- **10:00** 第一天的随手记\n\n## 📸 影像记录\n![[one.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (request.url.path == '/api/v1/diary/2026-10-02') {
            return http.Response(
              jsonEncode({
                'date': '2026-10-02',
                'title': 'Day 2',
                'raw':
                    '# Day 2\n\n## ✨ 每日小确幸\n- **20:00** 第二天的小确幸\n\n## 📸 影像记录\n![[two.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.dispose);

      final service = PastMemoryService(client);
      const days = [
        GalleryDay(date: '2026-10-01', images: ['one.jpg'], hasContent: true),
        GalleryDay(date: '2026-10-02', images: ['two.jpg'], hasContent: true),
      ];

      final picked = await service.pickRandomWalkEntry(
        galleryDays: days,
        excludeDateKeys: const {'2026-10-01', '2026-10-02'},
        currentDateKey: '2026-10-02',
        random: Random(0),
      );
      expect(picked, isNotNull);
      expect(picked!.date, DateTime(2026, 10, 1));
      expect(picked.walkSnippet, '第一天的随手记');
    });

    test('wraps around to seen valid days even when unvisited invalid days exist', () async {
      final client = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test'),
        httpClient: MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/diary/2026-10-01') {
            return http.Response(
              jsonEncode({
                'date': '2026-10-01',
                'title': 'Day 1',
                'raw':
                    '# Day 1\n\n## ✨ 每日小确幸\n- **09:00** 第一天的小确幸\n\n## 📸 影像记录\n![[one.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (path == '/api/v1/diary/2026-10-02') {
            return http.Response(
              jsonEncode({
                'date': '2026-10-02',
                'title': 'Day 2',
                'raw':
                    '# Day 2\n\n## ✨ 每日小确幸\n- **20:00** 第二天的小确幸\n\n## 📸 影像记录\n![[two.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(
            jsonEncode({
              'date': path.split('/').last,
              'title': 'Photo only',
              'raw': '# Photo only\n\n## 📸 影像记录\n![[only.jpg]]',
              'sections': <String, List<String>>{},
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(client.dispose);

      final service = PastMemoryService(client);
      final days = [
        const GalleryDay(
          date: '2026-10-01',
          images: ['one.jpg'],
          hasContent: true,
        ),
        const GalleryDay(
          date: '2026-10-02',
          images: ['two.jpg'],
          hasContent: true,
        ),
        for (var day = 3; day <= 17; day++)
          GalleryDay(
            date: '2026-10-${day.toString().padLeft(2, '0')}',
            images: const ['only.jpg'],
            hasContent: true,
          ),
      ];

      final picked = await service.pickRandomWalkEntry(
        galleryDays: days,
        excludeDateKeys: const {'2026-10-01', '2026-10-02'},
        currentDateKey: '2026-10-02',
        random: Random(0),
      );
      expect(picked, isNotNull);
      expect(picked!.date, DateTime(2026, 10, 1));
    });

    test('aborts without returning stale entry cache if cache clears mid-flight', () async {
      final firstGate = Completer<void>();
      final client = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test'),
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/diary/2026-10-01') {
            return http.Response(
              jsonEncode({
                'date': '2026-10-01',
                'title': 'Day 1',
                'raw':
                    '# Day 1\n\n## ✨ 每日小确幸\n- **09:00** 已缓存旧文案\n\n## 📸 影像记录\n![[one.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (request.url.path == '/api/v1/diary/2026-10-02') {
            await firstGate.future;
            return http.Response('{}', 404);
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.dispose);

      final service = PastMemoryService(client);
      // 先将 2026-10-01 写入服务内存缓存
      await service.pickRandomWalkEntry(
        galleryDays: const [
          GalleryDay(date: '2026-10-01', images: ['one.jpg'], hasContent: true),
        ],
      );

      final pending = service.pickRandomWalkEntry(
        galleryDays: const [
          GalleryDay(date: '2026-10-02', images: ['two.jpg'], hasContent: true),
          GalleryDay(date: '2026-10-01', images: ['one.jpg'], hasContent: true),
        ],
        excludeDateKeys: const {'2026-10-01'},
      );
      // 在途期间触发数据代次变化（如编辑/清缓存）
      await client.readingCache.clear();
      firstGate.complete();

      expect(await pending, isNull);
    });
  });

  group('PastScreen random walk UI & shuffle button', () {
    Uint8List tinyJpg() {
      final image = img.Image(width: 4, height: 4);
      return Uint8List.fromList(img.encodeJpg(image));
    }

    testWidgets('tapping 换一条 switches vertical card image and text', (
      tester,
    ) async {
      final bytes = tinyJpg();
      final client = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test'),
        httpClient: MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/history/gallery') {
            return http.Response(
              jsonEncode({
                'months': [
                  {
                    'year': 2024,
                    'month': 5,
                    'totalDays': 2,
                    'totalImages': 2,
                    'days': [
                      {
                        'date': '2024-05-01',
                        'images': ['first.jpg'],
                        'hasContent': true,
                      },
                      {
                        'date': '2024-05-02',
                        'images': ['second.jpg', 'second_b.jpg'],
                        'hasContent': true,
                      },
                    ],
                  },
                ],
                'nextCursor': null,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path == '/api/v1/diary/2024-05-01') {
            return http.Response(
              jsonEncode({
                'date': '2024-05-01',
                'title': 'May 1',
                'raw':
                    '# May 1\n\n## ✨ 每日小确幸\n- **09:00** 五一的公园微风很舒服。\n\n## 📸 影像记录\n![[first.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path == '/api/v1/diary/2024-05-02') {
            return http.Response(
              jsonEncode({
                'date': '2024-05-02',
                'title': 'May 2',
                'raw':
                    '# May 2\n\n### 💡 觉察与迭代\n- **21:30** 放慢脚步后心里安稳了很多。\n\n## 📸 影像记录\n![[second.jpg]]\n![[second_b.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path.startsWith('/api/v1/diary/image/render/')) {
            return http.Response.bytes(
              bytes,
              200,
              headers: {'content-type': 'image/jpeg'},
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(MaterialApp(home: PastScreen(apiClient: client)));
      await tester.pumpAndSettle();

      expect(find.text('随机漫步'), findsOneWidget);
      final button = find.byTooltip('换一条');
      expect(button, findsOneWidget);

      final cardImage = find.byType(Image).first;
      final badgeText = find.text('随机漫步');
      final imageRect = tester.getRect(cardImage);
      final badgeRect = tester.getRect(badgeText);

      final firstHasMay1 = find
          .textContaining('五一的公园微风很舒服')
          .evaluate()
          .isNotEmpty;
      final firstDateLabel = firstHasMay1 ? '2024年5月1日' : '2024年5月2日';
      final firstSnippet = firstHasMay1
          ? '五一的公园微风很舒服'
          : '放慢脚步后心里安稳了很多';
      final otherSnippet = firstHasMay1
          ? '放慢脚步后心里安稳了很多'
          : '五一的公园微风很舒服';

      final dateRect = tester.getRect(find.textContaining(firstDateLabel));
      final snippetRect = tester.getRect(find.textContaining(firstSnippet));
      expect(badgeRect.top, greaterThanOrEqualTo(imageRect.top));
      expect(dateRect.top, greaterThan(badgeRect.bottom));
      expect(dateRect.bottom, lessThanOrEqualTo(imageRect.bottom));
      expect(snippetRect.top, greaterThanOrEqualTo(dateRect.bottom));
      expect(snippetRect.bottom, lessThanOrEqualTo(imageRect.bottom));
      expect(find.textContaining(firstSnippet), findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.textContaining(otherSnippet), findsOneWidget);
      expect(find.textContaining(firstSnippet), findsNothing);
    });

    testWidgets('tapping 换一条 when only one valid day keeps card and notifies', (
      tester,
    ) async {
      final bytes = tinyJpg();
      final client = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test'),
        httpClient: MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/history/gallery') {
            return http.Response(
              jsonEncode({
                'months': [
                  {
                    'year': 2024,
                    'month': 6,
                    'totalDays': 1,
                    'totalImages': 1,
                    'days': [
                      {
                        'date': '2024-06-01',
                        'images': ['only.jpg'],
                        'hasContent': true,
                      },
                    ],
                  },
                ],
                'nextCursor': null,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path == '/api/v1/diary/2024-06-01') {
            return http.Response(
              jsonEncode({
                'date': '2024-06-01',
                'title': 'June 1',
                'raw':
                    '# June 1\n\n## ✍️ 随手记 & 灵感\n- **14:00** 唯一的一条图文记录。\n\n## 📸 影像记录\n![[only.jpg]]',
                'sections': <String, List<String>>{},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path.startsWith('/api/v1/diary/image/render/')) {
            return http.Response.bytes(
              bytes,
              200,
              headers: {'content-type': 'image/jpeg'},
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: PastScreen(apiClient: client))),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('唯一的一条图文记录'), findsOneWidget);

      await tester.tap(find.byTooltip('换一条'));
      await tester.pumpAndSettle();

      expect(find.textContaining('唯一的一条图文记录'), findsOneWidget);
      expect(find.text('暂无其他可漫步的图文回忆'), findsOneWidget);
    });

    testWidgets(
      'interrupting in-flight 换一条 with pull-to-refresh unlocks button and refreshes edited card',
      (tester) async {
        final bytes = tinyJpg();
        Completer<void>? shuffleGate;
        var snippetText = '初始的公园日记';
        final client = ApiClient(
          ApiConfig(baseUrl: 'https://test.local', token: 'test'),
          httpClient: MockClient((request) async {
            final path = request.url.path;
            if (path == '/api/v1/history/gallery') {
              return http.Response(
                jsonEncode({
                  'months': [
                    {
                      'year': 2024,
                      'month': 5,
                      'totalDays': 2,
                      'totalImages': 2,
                      'days': [
                        {
                          'date': '2024-05-01',
                          'images': ['first.jpg'],
                          'hasContent': true,
                        },
                        {
                          'date': '2024-05-02',
                          'images': ['second.jpg'],
                          'hasContent': true,
                        },
                      ],
                    },
                  ],
                  'nextCursor': null,
                }),
                200,
                headers: {'content-type': 'application/json'},
              );
            }
            if (path.startsWith('/api/v1/diary/2024-05-')) {
              final gate = shuffleGate;
              if (gate != null && !gate.isCompleted) {
                await gate.future;
              }
              return http.Response(
                jsonEncode({
                  'date': path.split('/').last,
                  'title': 'May',
                  'raw':
                      '# May\n\n## ✨ 每日小确幸\n- **09:00** $snippetText\n\n## 📸 影像记录\n![[first.jpg]]',
                  'sections': <String, List<String>>{},
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (path.startsWith('/api/v1/diary/image/render/')) {
              return http.Response.bytes(
                bytes,
                200,
                headers: {'content-type': 'image/jpeg'},
              );
            }
            return http.Response('{}', 404);
          }),
        );
        addTearDown(client.dispose);

        await tester.pumpWidget(MaterialApp(home: PastScreen(apiClient: client)));
        await tester.pumpAndSettle();
        expect(find.textContaining('初始的公园日记'), findsOneWidget);

        // 触发「换一条」并让其在途挂起
        shuffleGate = Completer<void>();
        await tester.tap(find.byTooltip('换一条'));
        await tester.pump();
        expect(find.byTooltip('正在换一条'), findsOneWidget);

        // 模拟数据版本变化并下拉刷新打断在途 shuffle
        snippetText = '编辑后的最新内容';
        await client.readingCache.clear();
        await tester.fling(
          find.byType(CustomScrollView),
          const Offset(0, 300),
          1000,
        );
        await tester.pump();
        shuffleGate.complete();
        await tester.pumpAndSettle();

        expect(find.byTooltip('换一条'), findsOneWidget);
        expect(find.textContaining('编辑后的最新内容'), findsOneWidget);
      },
    );

    testWidgets(
      'vertical card handles 320dp 4x font scale, highContrast, disableAnimations, and corrupt image bytes',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final client = ApiClient(
          ApiConfig(baseUrl: 'https://test.local', token: 'test'),
          httpClient: MockClient((request) async {
            final path = request.url.path;
            if (path == '/api/v1/history/gallery') {
              return http.Response(
                jsonEncode({
                  'months': [
                    {
                      'year': 2024,
                      'month': 5,
                      'totalDays': 1,
                      'totalImages': 3,
                      'days': [
                        {
                          'date': '2024-05-01',
                          'images': ['a.jpg', 'b.jpg', 'c.jpg'],
                          'hasContent': true,
                        },
                      ],
                    },
                  ],
                  'nextCursor': null,
                }),
                200,
                headers: {'content-type': 'application/json'},
              );
            }
            if (path == '/api/v1/diary/2024-05-01') {
              return http.Response(
                jsonEncode({
                  'date': '2024-05-01',
                  'title': 'May 1',
                  'raw':
                      '# May 1\n\n## ✨ 每日小确幸\n- **09:00** 超大字体和坏图下也不崩溃不溢出。\n\n## 📸 影像记录\n![[a.jpg]]',
                  'sections': <String, List<String>>{},
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (path.startsWith('/api/v1/diary/image/render/')) {
              return http.Response.bytes(
                Uint8List.fromList([1, 2, 3, 4]),
                200,
                headers: {'content-type': 'image/jpeg'},
              );
            }
            return http.Response('{}', 404);
          }),
        );
        addTearDown(client.dispose);

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 720),
              textScaler: TextScaler.linear(4.0),
              highContrast: true,
              disableAnimations: true,
            ),
            child: MaterialApp(home: PastScreen(apiClient: client)),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('随机漫步'), findsOneWidget);
        expect(find.text('3 张'), findsOneWidget);
        expect(find.textContaining('超大字体和坏图下也不崩溃不溢出'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
