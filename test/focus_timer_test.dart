import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:litchi_journal_flutter/models/default_tag_config.dart';
import 'package:litchi_journal_flutter/models/diary_document.dart';
import 'package:litchi_journal_flutter/models/focus_timer.dart';
import 'package:litchi_journal_flutter/models/habit_settings.dart';
import 'package:litchi_journal_flutter/models/tag_config.dart';
import 'package:litchi_journal_flutter/screens/focus_timer_screen.dart';
import 'package:litchi_journal_flutter/services/api_config.dart';
import 'package:litchi_journal_flutter/services/api_client.dart';
import 'package:litchi_journal_flutter/services/focus_timer_controller.dart';
import 'package:litchi_journal_flutter/services/focus_timer_notification_bridge.dart';
import 'package:litchi_journal_flutter/services/focus_timer_repository.dart';
import 'package:litchi_journal_flutter/services/markdown_parser.dart';
import 'package:litchi_journal_flutter/widgets/habit_card.dart';

class _MemoryFocusStorage implements FocusTimerStorage {
  String? value;

  @override
  Future<String?> read(String key) async => value;

  @override
  Future<void> write(String key, String value) async => this.value = value;

  @override
  Future<void> delete(String key) async => value = null;
}

class _DeleteFailingFocusStorage extends _MemoryFocusStorage {
  @override
  Future<void> delete(String key) async {
    throw StateError('delete failed');
  }
}

HabitTimerTarget _target({int currentMinutes = 0}) {
  return HabitTimerTarget(
    habitKey: 'reading',
    displayName: '亲子共读',
    markdownLabel: '📖 阅读/亲子共读 0 分钟',
    icon: 'habit-read',
    colorArgb: 0xFF7BA67A,
    diaryDate: DateTime(2026, 9, 9),
    rawLine: '- [ ] 📖 阅读/亲子共读 0 分钟',
    currentMinutes: currentMinutes,
    dailyTargetMinutes: 30,
  );
}

FocusTimerSession _session() {
  final started = DateTime(2026, 9, 9, 8);
  return FocusTimerSession(
    habitKey: 'reading',
    displayName: '亲子共读',
    markdownLabel: '📖 阅读/亲子共读 0 分钟',
    icon: 'habit-read',
    colorArgb: 0xFF7BA67A,
    diaryDate: DateTime(2026, 9, 9),
    startedAt: started,
    accumulatedSeconds: 10,
    state: FocusTimerState.running,
    runningSince: started,
    rawLine: '- [ ] 📖 阅读/亲子共读 0 分钟',
    currentMinutes: 0,
    dailyTargetMinutes: 30,
  );
}

void main() {
  group('FocusTimerSession', () {
    test('uses timestamps for elapsed, pause, resume, and persistence', () {
      final session = _session();
      final now = DateTime(2026, 9, 9, 8, 1, 30);

      expect(session.elapsedSeconds(now), 100);

      final paused = session.pauseAt(now);
      expect(paused.isPaused, isTrue);
      expect(paused.runningSince, isNull);
      expect(paused.elapsedSeconds(now.add(const Duration(minutes: 5))), 100);

      final resumed = paused.resumeAt(now.add(const Duration(minutes: 5)));
      expect(resumed.elapsedSeconds(now.add(const Duration(minutes: 6))), 160);

      final restored = FocusTimerSession.fromJson(session.toJson());
      expect(restored.habitKey, session.habitKey);
      expect(restored.elapsedSeconds(now), 100);
    });

    test('rejects malformed persisted sessions', () {
      expect(
        () => FocusTimerSession.fromJson({'habitKey': 'reading'}),
        throwsFormatException,
      );
    });
  });

  group('FocusTimerController', () {
    test('persists one session and survives pause/resume', () async {
      final storage = _MemoryFocusStorage();
      final repository = FocusTimerRepository(storage: storage);
      var now = DateTime(2026, 9, 9, 8);
      final controller = FocusTimerController(
        repository: repository,
        now: () => now,
      );

      await controller.load();
      expect(await controller.start(_target()), isTrue);
      now = now.add(const Duration(seconds: 95));
      expect(controller.elapsedSeconds(), 95);

      expect(await controller.pause(), isTrue);
      now = now.add(const Duration(minutes: 3));
      expect(controller.elapsedSeconds(), 95);

      expect(await controller.resume(), isTrue);
      now = now.add(const Duration(seconds: 25));
      expect(controller.elapsedSeconds(), 120);
      expect(storage.value, isNotNull);

      expect(await controller.discard(), isTrue);
      expect(controller.session, isNull);
      expect(storage.value, isNull);
      controller.dispose();
    });

    test(
      'loads a persisted session without replacing a newly started one',
      () async {
        final storage = _MemoryFocusStorage();
        final repository = FocusTimerRepository(storage: storage);
        final controller = FocusTimerController(repository: repository);

        await controller.start(_target());
        final started = controller.session;
        await controller.load();

        expect(controller.session, same(started));
        await controller.discard();
        controller.dispose();
      },
    );

    test('clears the in-memory session when storage deletion fails', () async {
      final storage = _DeleteFailingFocusStorage();
      final repository = FocusTimerRepository(storage: storage);
      final controller = FocusTimerController(repository: repository);

      await controller.start(_target());
      expect(await controller.clearAfterSave(), isFalse);
      expect(controller.session, isNull);
      expect(await repository.load(), isNull);
      controller.dispose();
    });
  });

  group('Duration habit model and parser', () {
    test('parses duration rows while keeping raw Markdown line', () {
      const raw = '''
## 🏃 习惯打卡
- [x] 📖 阅读/亲子共读 35 分钟
- [ ] 📝 法语听力 12 min
''';
      final section = const MarkdownParser()
          .parse(raw)
          .sections
          .whereType<HabitSection>()
          .single;

      expect(section.habits[0].kind, HabitKind.duration);
      expect(section.habits[0].value, 35);
      expect(section.habits[0].rawLine, '- [x] 📖 阅读/亲子共读 35 分钟');
      expect(section.habits[1].kind, HabitKind.duration);
      expect(section.habits[1].value, 12);
    });

    test(
      'limits duration settings to supported habits and migrates schema 6',
      () {
        final migrated = HabitSettings.fromJson(const {
          'schemaVersion': 6,
          'statusMap': {'reading': true, 'supplements': true},
        });
        expect(migrated.trackingTypeFor('reading'), HabitTrackingType.duration);
        expect(
          migrated.trackingTypeFor('supplements'),
          HabitTrackingType.checkbox,
        );

        final custom = migrated.updateHabit(
          key: 'custom_language',
          trackingType: HabitTrackingType.duration,
          durationDailyTargetMinutes: 20,
          durationLifetimeTargetMinutes: 1000,
        );
        expect(
          custom.trackingTypeFor('custom_language'),
          HabitTrackingType.duration,
        );
        expect(custom.durationDailyTargetFor('custom_language'), 20);
        expect(custom.durationLifetimeTargetFor('custom_language'), 1000);

        final unsupported = migrated.updateHabit(
          key: 'supplements',
          trackingType: HabitTrackingType.duration,
          durationDailyTargetMinutes: 30,
        );
        expect(
          unsupported.trackingTypeFor('supplements'),
          HabitTrackingType.checkbox,
        );
        expect(unsupported.durationDailyTargetFor('supplements'), isNull);
      },
    );

    test('matches renamed custom habits through current name and aliases', () {
      final settings = HabitSettings.defaults
          .copyWith(
            statusMap: {'custom_reading': true},
            extraHabits: {'custom_reading': '旧阅读'},
          )
          .updateHabit(
            key: 'custom_reading',
            displayName: '亲子共读',
            trackingType: HabitTrackingType.duration,
          )
          .appendHabitAlias(key: 'custom_reading', newName: '旧阅读');

      expect(settings.customHabitKeyForLabel('📝 亲子共读'), 'custom_reading');
      expect(settings.customHabitKeyForLabel('📝 旧阅读'), 'custom_reading');
      expect(settings.customHabitKeyForLabel('📝 不相关'), isNull);
    });
  });

  group('Duration HabitCard', () {
    HabitSection section() {
      return const HabitSection(
        title: '习惯打卡',
        contents: [],
        habits: [
          HabitItem(
            kind: HabitKind.duration,
            label: '📖 阅读/亲子共读 0 分钟',
            checked: false,
            checkable: true,
            rawLine: '- [ ] 📖 阅读/亲子共读 0 分钟',
            value: 0,
            unit: '分钟',
          ),
        ],
      );
    }

    HabitSection sectionWithMinutes() {
      return const HabitSection(
        title: '习惯打卡',
        contents: [],
        habits: [
          HabitItem(
            kind: HabitKind.duration,
            label: '📖 阅读/亲子共读 20 分钟',
            checked: true,
            checkable: true,
            rawLine: '- [x] 📖 阅读/亲子共读 20 分钟',
            value: 20,
            unit: '分钟',
          ),
        ],
      );
    }

    HabitSection sectionWithMaxMinutes() {
      return const HabitSection(
        title: '习惯打卡',
        contents: [],
        habits: [
          HabitItem(
            kind: HabitKind.duration,
            label: '📖 阅读/亲子共读 500000 分钟',
            checked: true,
            checkable: true,
            rawLine: '- [x] 📖 阅读/亲子共读 500000 分钟',
            value: 500000,
            unit: '分钟',
          ),
        ],
      );
    }

    testWidgets('starts from the whole row and manually appends duration', (
      tester,
    ) async {
      HabitTimerTarget? started;
      int? savedMinutes;
      bool? replaced;
      var feedbackCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(
              section: section(),
              habitSettings: HabitSettings.defaults,
              onUpdate: (_) async => true,
              onStartDuration: (target) async {
                started = target;
                return true;
              },
              onDurationUpdate: (target, minutes, replace) async {
                savedMinutes = minutes;
                replaced = replace;
                return true;
              },
              onPositiveFeedback: () => feedbackCount++,
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('duration_row_reading')));
      await tester.pump();
      expect(started?.habitKey, 'reading');
      expect(started?.diaryDate, isNotNull);

      await tester.longPress(
        find.byKey(const ValueKey('duration_row_reading')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '15');
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();

      expect(savedMinutes, 15);
      expect(replaced, isFalse);
      expect(find.text('15 分钟'), findsOneWidget);
      expect(feedbackCount, 1);
    });

    testWidgets('rolls back duration when saving fails', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(
              section: section(),
              habitSettings: HabitSettings.defaults,
              onUpdate: (_) async => true,
              onStartDuration: (_) async => true,
              onDurationUpdate: (_, _, _) async => false,
            ),
          ),
        ),
      );

      await tester.longPress(
        find.byKey(const ValueKey('duration_row_reading')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '15');
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();

      expect(find.text('更新失败'), findsOneWidget);
      expect(find.text('未开始'), findsNothing);
      expect(find.text('亲子共读'), findsOneWidget);
    });

    testWidgets(
      'clearing duration does not fall back to the old parsed value',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HabitCard(
                section: sectionWithMinutes(),
                habitSettings: HabitSettings.defaults,
                onUpdate: (_) async => true,
                onStartDuration: (_) async => true,
                onDurationUpdate: (_, _, _) async => true,
              ),
            ),
          ),
        );

        expect(find.text('20 分钟'), findsOneWidget);
        await tester.longPress(
          find.byKey(const ValueKey('duration_row_reading')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '0');
        await tester.tap(find.text('设为'));
        await tester.pumpAndSettle();

        expect(find.text('未开始'), findsNothing);
        expect(find.text('亲子共读'), findsOneWidget);
        expect(find.text('20 分钟'), findsNothing);
      },
    );

    testWidgets('duration row restores the original compact height', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(
              section: sectionWithMinutes(),
              habitSettings: HabitSettings.defaults,
              onUpdate: (_) async => true,
              onStartDuration: (_) async => true,
              onDurationUpdate: (_, _, _) async => true,
            ),
          ),
        ),
      );

      final row = find.byKey(const ValueKey('duration_row_reading'));
      expect(
        find.descendant(of: row, matching: find.text('亲子共读')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('20 分钟')),
        findsOneWidget,
      );
      expect(find.text('未开始'), findsNothing);
      expect(find.text('已完成'), findsNothing);
      expect(find.text('0 分钟'), findsNothing);
      expect(find.byTooltip('手动记录时长'), findsNothing);
      expect(
        tester
            .getCenter(find.descendant(of: row, matching: find.text('亲子共读')))
            .dy,
        closeTo(
          tester
              .getCenter(find.descendant(of: row, matching: find.text('20 分钟')))
              .dy,
          1,
        ),
      );
      expect(tester.getSize(row).height, closeTo(30, 1));
      expect(
        find.descendant(of: row, matching: find.byType(IconButton)),
        findsNothing,
      );
    });

    testWidgets('checkable duration rows share a compact visual rhythm', (
      tester,
    ) async {
      const section = HabitSection(
        title: '习惯打卡',
        contents: [],
        habits: [
          HabitItem(
            kind: HabitKind.duration,
            label: '📖 阅读/亲子共读 0 分钟',
            checked: false,
            checkable: true,
            rawLine: '- [ ] 📖 阅读/亲子共读 0 分钟',
            value: 0,
            unit: '分钟',
          ),
          HabitItem(
            kind: HabitKind.duration,
            label: '🇬🇧 学语言 0 分钟',
            checked: false,
            checkable: true,
            rawLine: '- [ ] 🇬🇧 学语言 0 分钟',
            value: 0,
            unit: '分钟',
          ),
          HabitItem(
            kind: HabitKind.checkbox,
            label: '补充剂',
            checked: false,
            checkable: true,
            rawLine: '- [ ] 补充剂',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(
              section: section,
              habitSettings: HabitSettings.defaults,
              onUpdate: (_) async => true,
              onStartDuration: (_) async => true,
              onDurationUpdate: (_, _, _) async => true,
            ),
          ),
        ),
      );

      final reading = find.text('亲子共读');
      final language = find.text('学语言');
      final supplements = find.text('补充剂');
      expect(reading, findsOneWidget);
      expect(language, findsOneWidget);
      expect(supplements, findsOneWidget);

      final readingCenter = tester.getCenter(reading).dy;
      final languageCenter = tester.getCenter(language).dy;
      final supplementsCenter = tester.getCenter(supplements).dy;
      expect(languageCenter, closeTo(readingCenter, 1));
      expect(supplementsCenter, greaterThan(readingCenter));

      final readingRow = find.byKey(const ValueKey('duration_row_reading'));
      final supplementRow = find.ancestor(
        of: supplements,
        matching: find.byType(InkWell),
      );
      expect(tester.getSize(readingRow).height, greaterThanOrEqualTo(30));
      expect(supplementRow, findsOneWidget);
      expect(tester.getSize(supplementRow).height, closeTo(30, 1));
      expect(
        tester.getRect(supplementRow).bottom - tester.getRect(readingRow).top,
        lessThanOrEqualTo(120),
      );
      final supplementVisual = find.descendant(
        of: supplementRow,
        matching: find.byType(CustomPaint),
      );
      expect(tester.getSize(supplementVisual).height, closeTo(22, 1));
      expect(find.byType(Divider), findsNothing);
    });

    testWidgets('compact habit rows fit a narrow screen', (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(320, 700));

      final settings = HabitSettings.defaults.copyWith(
        statusMap: {
          'reading': true,
          'language': true,
          'supplements': true,
          'custom_check': true,
        },
        extraHabits: {'custom_check': '晨间习惯'},
      );
      const section = HabitSection(
        title: '习惯打卡',
        contents: [],
        habits: [
          HabitItem(
            kind: HabitKind.duration,
            label: '📖 阅读/亲子共读 500000 分钟',
            checked: true,
            checkable: true,
            rawLine: '- [x] 📖 阅读/亲子共读 500000 分钟',
            value: 500000,
            unit: '分钟',
          ),
          HabitItem(
            kind: HabitKind.duration,
            label: '🇬🇧 学语言 500000 分钟',
            checked: true,
            checkable: true,
            rawLine: '- [x] 🇬🇧 学语言 500000 分钟',
            value: 500000,
            unit: '分钟',
          ),
          HabitItem(
            kind: HabitKind.checkbox,
            label: '鱼油 / 植物甾醇',
            checked: false,
            checkable: true,
            rawLine: '- [ ] 鱼油 / 植物甾醇',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(
              section: section,
              habitSettings: settings,
              onUpdate: (_) async => true,
              onStartDuration: (_) async => true,
              onDurationUpdate: (_, _, _) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('亲子共读'), findsOneWidget);
      expect(find.text('学语言'), findsOneWidget);
      expect(find.text('补充剂'), findsOneWidget);
      expect(find.text('晨间习惯'), findsOneWidget);

      final readingCenter = tester.getCenter(find.text('亲子共读')).dy;
      final languageCenter = tester.getCenter(find.text('学语言')).dy;
      final supplementCenter = tester.getCenter(find.text('补充剂')).dy;
      final customCenter = tester.getCenter(find.text('晨间习惯')).dy;
      expect(languageCenter, closeTo(readingCenter, 1));
      expect(supplementCenter, greaterThan(readingCenter));
      expect(customCenter, closeTo(supplementCenter, 1));

      final supplementRow = find.ancestor(
        of: find.text('补充剂'),
        matching: find.byType(InkWell),
      );
      final customRow = find.ancestor(
        of: find.text('晨间习惯'),
        matching: find.byType(InkWell),
      );
      expect(tester.getSize(supplementRow).height, greaterThanOrEqualTo(30));
      expect(tester.getSize(customRow).height, greaterThanOrEqualTo(30));
      expect(
        tester.getRect(customRow).top,
        closeTo(tester.getRect(supplementRow).top, 1),
      );
    });

    testWidgets('zero-minute duration rows remain compact and readable', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(
              section: section(),
              habitSettings: HabitSettings.defaults,
              onUpdate: (_) async => true,
              onStartDuration: (_) async => true,
              onDurationUpdate: (_, _, _) async => true,
            ),
          ),
        ),
      );

      final row = find.byKey(const ValueKey('duration_row_reading'));
      expect(find.text('亲子共读'), findsOneWidget);
      expect(find.text('0 分钟'), findsNothing);
      expect(find.text('未开始'), findsNothing);
      expect(find.text('已完成'), findsNothing);
      expect(tester.getSize(row).height, closeTo(30, 1));
    });

    testWidgets('duration row exposes completion and gesture semantics', (
      tester,
    ) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HabitCard(
                section: sectionWithMinutes(),
                habitSettings: HabitSettings.defaults,
                onUpdate: (_) async => true,
                onStartDuration: (_) async => true,
                onDurationUpdate: (_, _, _) async => true,
              ),
            ),
          ),
        );

        expect(
          tester.getSemantics(
            find.byKey(const ValueKey('duration_row_reading')),
          ),
          matchesSemantics(
            label: '亲子共读，已记录 20 分钟',
            hint: '点击开始计时，长按手动记录时长',
            hasCheckedState: true,
            isChecked: true,
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            hasTapAction: true,
            hasLongPressAction: true,
            onTapHint: '开始计时',
            onLongPressHint: '手动记录时长',
          ),
        );
      } finally {
        semanticsHandle.dispose();
      }
    });

    testWidgets('read-only duration rows do not respond to gestures', (
      tester,
    ) async {
      var startCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(
              section: sectionWithMinutes(),
              habitSettings: HabitSettings.defaults,
              readOnly: true,
              onUpdate: (_) async => true,
              onStartDuration: (_) async {
                startCount++;
                return true;
              },
              onDurationUpdate: (_, _, _) async => true,
            ),
          ),
        ),
      );

      final row = find.byKey(const ValueKey('duration_row_reading'));
      await tester.tap(row);
      await tester.longPress(row);
      await tester.pumpAndSettle();

      expect(startCount, 0);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('custom duration rows use the same compact interaction', (
      tester,
    ) async {
      final settings = HabitSettings.defaults.copyWith(
        statusMap: {'custom_focus': true},
        extraHabits: {'custom_focus': '专注阅读'},
        trackingTypeMap: {'custom_focus': HabitTrackingType.duration},
      );
      Map<String, int>? savedDurations;
      var startCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(
              section: const HabitSection(
                title: '习惯打卡',
                contents: [],
                habits: [],
              ),
              habitSettings: settings,
              onUpdate: (_) async => true,
              onStartDuration: (_) async {
                startCount++;
                return true;
              },
              onCustomDurationUpdate: (_, _, durations) async {
                savedDurations = durations;
                return true;
              },
            ),
          ),
        ),
      );

      final row = find.byKey(const ValueKey('duration_row_custom_focus'));
      expect(
        find.descendant(of: row, matching: find.text('专注阅读')),
        findsOneWidget,
      );
      expect(tester.getSize(row).height, closeTo(30, 1));

      await tester.longPress(row);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '15');
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();

      expect(startCount, 0);
      expect(savedDurations?['custom_focus'], 15);
      expect(find.text('15 分钟'), findsOneWidget);
    });

    testWidgets('long duration labels fit narrow screens with large text', (
      tester,
    ) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(320, 640));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: HabitCard(
                section: sectionWithMaxMinutes(),
                habitSettings: HabitSettings.defaults,
                onUpdate: (_) async => true,
                onStartDuration: (_) async => true,
                onDurationUpdate: (_, _, _) async => true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('500000 分钟'), findsOneWidget);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('duration_row_reading')))
            .height,
        greaterThan(30),
      );
    });

    testWidgets(
      'five default habits use compact rows with a left status mark',
      (tester) async {
        final settings = HabitSettings.defaults.copyWith(
          durationDailyTargetMap: {'reading': 30},
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HabitCard(
                section: HabitSection.empty(),
                habitSettings: settings,
                onUpdate: (_) async => true,
                onStartDuration: (_) async => true,
                onDurationUpdate: (_, _, _) async => true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(Divider), findsNothing);
        expect(
          find.byKey(const ValueKey('habit_progress_water')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('habit_progress_steps')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('habit_progress_track_reading')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('habit_progress_track_language')),
          findsNothing,
        );
        expect(find.text('0 分钟'), findsOneWidget);
        expect(find.text('0/30 分钟'), findsOneWidget);

        final names = [
          find.text('饮水'),
          find.text('运动'),
          find.text('亲子共读'),
          find.text('学语言'),
          find.text('补充剂'),
        ];
        for (final name in names) {
          expect(name, findsOneWidget);
        }
        expect(
          tester.getCenter(names[1]).dy,
          closeTo(tester.getCenter(names[0]).dy, 1),
        );
        expect(
          tester.getCenter(names[3]).dy,
          closeTo(tester.getCenter(names[2]).dy, 1),
        );
        expect(
          tester.getCenter(names[4]).dy,
          greaterThan(tester.getCenter(names[2]).dy),
        );

        final firstStatus = tester.getRect(
          find.byKey(const ValueKey('habit_status_water')),
        );
        final lastStatus = tester.getRect(
          find.byKey(const ValueKey('habit_status_supplements')),
        );
        expect(lastStatus.bottom - firstStatus.top, lessThanOrEqualTo(180));
      },
    );

    testWidgets('quantitative progress keeps a full compact tap surface', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(393, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const section = HabitSection(
        title: '习惯打卡',
        contents: [],
        habits: [
          HabitItem(
            kind: HabitKind.counter,
            label: '饮水',
            checked: false,
            checkable: false,
            rawLine: '- 饮水 250 mL',
            value: 250,
            unit: 'mL',
          ),
          HabitItem(
            kind: HabitKind.counter,
            label: '运动',
            checked: false,
            checkable: false,
            rawLine: '- 运动 1200 步',
            value: 1200,
            unit: '步',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HabitCard(section: section, onUpdate: (_) async => true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final water = find.byKey(const ValueKey('habit_progress_water'));
      final steps = find.byKey(const ValueKey('habit_progress_steps'));
      expect(tester.getSize(water).height, greaterThanOrEqualTo(30));
      expect(tester.getSize(steps).height, greaterThanOrEqualTo(30));

      Future<void> openMetricAt(
        Finder progress,
        String sheetKey,
        double dy,
      ) async {
        final rect = tester.getRect(progress);
        await tester.tapAt(Offset(rect.center.dx, dy));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey(sheetKey)), findsOneWidget);
        Navigator.of(
          tester.element(find.byKey(ValueKey(sheetKey))),
        ).pop();
        await tester.pumpAndSettle();
      }

      for (final dy in [
        tester.getRect(water).top + 1,
        tester.getRect(water).center.dy,
        tester.getRect(water).bottom - 1,
      ]) {
        await openMetricAt(water, 'habit_water_sheet_actions', dy);
      }
      for (final dy in [
        tester.getRect(steps).top + 1,
        tester.getRect(steps).center.dy,
        tester.getRect(steps).bottom - 1,
      ]) {
        await openMetricAt(steps, 'habit_steps_sheet', dy);
      }
    });

    testWidgets('duration without a target is not announced as progress', (
      tester,
    ) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HabitCard(
                section: sectionWithMinutes(),
                readOnly: true,
                habitSettings: HabitSettings.defaults,
                onUpdate: (_) async => true,
                onStartDuration: (_) async => true,
                onDurationUpdate: (_, _, _) async => true,
              ),
            ),
          ),
        );

        expect(
          find.bySemanticsLabel('亲子共读，已记录 20 分钟'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('亲子共读进度'), findsNothing);
      } finally {
        semanticsHandle.dispose();
      }
    });

    testWidgets('read-only quantitative progress is not announced as a button', (
      tester,
    ) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        const section = HabitSection(
          title: '习惯打卡',
          contents: [],
          habits: [
            HabitItem(
              kind: HabitKind.counter,
              label: '饮水',
              checked: false,
              checkable: false,
              rawLine: '- 饮水 250 mL',
              value: 250,
              unit: 'mL',
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HabitCard(
                section: section,
                readOnly: true,
                habitSettings: HabitSettings.defaults,
                onUpdate: (_) async => true,
              ),
            ),
          ),
        );

        final waterSemantics = find.bySemanticsLabel('饮水');
        expect(waterSemantics, findsWidgets);
        expect(
          tester.getSemantics(waterSemantics.first),
          matchesSemantics(
            label: '饮水',
            hasCheckedState: true,
            isChecked: false,
            isButton: false,
            hasEnabledState: false,
            hasTapAction: false,
          ),
        );
        expect(find.bySemanticsLabel('饮水进度'), findsNothing);
      } finally {
        semanticsHandle.dispose();
      }
    });
  });

  testWidgets('focus timer saves whole minutes and clears the session', (
    tester,
  ) async {
    final storage = _MemoryFocusStorage();
    final repository = FocusTimerRepository(storage: storage);
    var now = DateTime(2026, 9, 9, 8);
    final controller = FocusTimerController(
      repository: repository,
      now: () => now,
    );
    await controller.start(_target());
    now = now.add(const Duration(minutes: 1, seconds: 20));
    var savedMinutes = 0;
    var feedbackCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: FocusTimerScreen(
          controller: controller,
          onSave: (_, minutes) async {
            savedMinutes = minutes;
            return true;
          },
          onPositiveFeedback: () => feedbackCount++,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('60 分钟循环'), findsNothing);
    expect(find.text('00:01:20'), findsOneWidget);
    expect(find.text('专注中'), findsOneWidget);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存 1 分钟'));
    await tester.pumpAndSettle();

    expect(savedMinutes, 1);
    expect(feedbackCount, 1);
    expect(storage.value, isNull);
    controller.dispose();
  });

  test(
    'ApiClient sends a duration operation without changing the habit payload',
    () async {
      final client = _DurationCapturingClient();
      final api = ApiClient(
        ApiConfig(baseUrl: 'https://test.local', token: 'test'),
        httpClient: client,
      );

      final result = await api.updateHabitDuration(
        DateTime(2026, 9, 9),
        habitKey: 'reading',
        label: '📖 阅读/亲子共读 0 分钟',
        rawLine: '- [ ] 📖 阅读/亲子共读 0 分钟',
        minutes: 15,
        replace: false,
        dailyTargetMinutes: 30,
      );

      final body = jsonDecode(client.body!) as Map<String, dynamic>;
      expect(client.url!.path, '/api/v1/diary/habit/duration');
      expect(body['habitKey'], 'reading');
      expect(body['minutes'], 15);
      expect(body['operation'], 'add');
      expect(body['dailyTargetMinutes'], 30);
      expect(result?.minutes, 15);
    },
  );

  test('resolveFocusHabitAutoTags maps reading/language and skips deleted tags', () {
    expect(
      resolveFocusHabitAutoTags('reading', '阅读', DefaultTagConfig.value),
      ['阅读笔记'],
    );
    expect(
      resolveFocusHabitAutoTags('language', '学语言', DefaultTagConfig.value),
      ['语言学习'],
    );
    expect(
      resolveFocusHabitAutoTags(
        'reading',
        '阅读',
        const TagConfig(domains: [], methods: []),
      ),
      isEmpty,
    );
  });

  testWidgets('focus timer finish sheet saves optional quick note', (
    tester,
  ) async {
    final storage = _MemoryFocusStorage();
    var now = DateTime(2026, 11, 30, 21);
    final controller = FocusTimerController(
      repository: FocusTimerRepository(storage: storage),
      now: () => now,
      notificationBridge: NoopFocusTimerNotificationBridge(),
    );
    await controller.start(_target());
    now = now.add(const Duration(minutes: 2));

    var savedMinutes = 0;
    String? savedNote;
    await tester.pumpWidget(
      MaterialApp(
        home: FocusTimerScreen(
          controller: controller,
          onSave: (_, minutes) async {
            savedMinutes = minutes;
            return true;
          },
          onSaveNote: (_, note) async {
            savedNote = note;
            return true;
          },
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('focus_finish_note_field')),
      '读完第三章，收获很大',
    );
    await tester.tap(find.text('保存 2 分钟'));
    await tester.pumpAndSettle();

    expect(savedMinutes, 2);
    expect(savedNote, '读完第三章，收获很大');
    expect(storage.value, isNull);
    controller.dispose();
  });

  testWidgets('focus timer keeps saved duration when optional note fails', (
    tester,
  ) async {
    final storage = _MemoryFocusStorage();
    var now = DateTime(2026, 11, 30, 21);
    final controller = FocusTimerController(
      repository: FocusTimerRepository(storage: storage),
      now: () => now,
      notificationBridge: NoopFocusTimerNotificationBridge(),
    );
    await controller.start(_target());
    now = now.add(const Duration(minutes: 3));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<bool>(
                  builder: (_) => FocusTimerScreen(
                    controller: controller,
                    onSave: (_, _) async => true,
                    onSaveNote: (_, _) async => false,
                  ),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('focus_finish_note_field')),
      '记录一句',
    );
    await tester.tap(find.text('保存 3 分钟'));
    await tester.pumpAndSettle();

    expect(storage.value, isNull);
    expect(find.textContaining('时长已保存，但顺手记发送失败'), findsOneWidget);
    controller.dispose();
  });

  test('FocusTimerController syncs notification bridge and handles native actions', () async {
    final storage = _MemoryFocusStorage();
    final bridge = _FakeFocusNotificationBridge();
    var now = DateTime(2026, 11, 30, 21);
    final controller = FocusTimerController(
      repository: FocusTimerRepository(storage: storage),
      now: () => now,
      notificationBridge: bridge,
    );
    bool? openedWithFinish;
    controller.onOpenRequested = ({required bool openFinish}) {
      openedWithFinish = openFinish;
    };

    await controller.start(_target());
    expect(bridge.lastSession?.isRunning, isTrue);

    now = now.add(const Duration(seconds: 45));
    await bridge.triggerAction('toggle_pause');
    expect(controller.session?.isPaused, isTrue);
    expect(bridge.lastSession?.isRunning, isFalse);
    expect(bridge.lastElapsedSeconds, 45);

    await bridge.triggerAction('toggle_pause');
    expect(controller.session?.isRunning, isTrue);

    await bridge.triggerAction('open_finish');
    expect(openedWithFinish, isTrue);
    expect(controller.finishRequestVersion, 1);

    await controller.discard();
    expect(bridge.lastSession, isNull);
    controller.dispose();
  });

  testWidgets('focus timer skips empty note, hides note under 1 min, and supports openFinishOnStart', (
    tester,
  ) async {
    final storage = _MemoryFocusStorage();
    var now = DateTime(2026, 11, 30, 21);
    final controller = FocusTimerController(
      repository: FocusTimerRepository(storage: storage),
      now: () => now,
      notificationBridge: NoopFocusTimerNotificationBridge(),
    );
    await controller.start(_target());
    now = now.add(const Duration(seconds: 30));

    var noteCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: FocusTimerScreen(
          controller: controller,
          onSave: (_, _) async => true,
          onSaveNote: (_, _) async {
            noteCalls++;
            return true;
          },
          openFinishOnStart: true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('结束这次专注？'), findsOneWidget);
    expect(find.byKey(const Key('focus_finish_note_field')), findsNothing);

    Navigator.of(tester.element(find.text('结束这次专注？'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    now = now.add(const Duration(minutes: 2));
    await tester.tap(find.text('完成'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(
      find.byKey(const Key('focus_finish_note_field')),
      '   ',
    );
    await tester.tap(find.text('保存 2 分钟'));
    await tester.pumpAndSettle();

    expect(noteCalls, 0);
    expect(storage.value, isNull);
    controller.dispose();
  });
}

class _FakeFocusNotificationBridge implements FocusTimerNotificationBridge {
  FocusTimerSession? lastSession;
  int lastElapsedSeconds = 0;
  FocusTimerNotificationActionHandler? _handler;

  Future<void> triggerAction(String action) async {
    await _handler?.call(action);
  }

  @override
  Future<void> sync(
    FocusTimerSession? session, {
    required int elapsedSeconds,
    required DateTime now,
  }) async {
    lastSession = session;
    lastElapsedSeconds = elapsedSeconds;
  }

  @override
  void setActionHandler(FocusTimerNotificationActionHandler? handler) {
    _handler = handler;
  }

  @override
  void dispose() {
    _handler = null;
  }
}

class _DurationCapturingClient extends http.BaseClient {
  Uri? url;
  String? body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    url = request.url;
    body = await request.finalize().bytesToString();
    return http.StreamedResponse(
      Stream.value(
        utf8.encode(
          jsonEncode({
            'success': true,
            'minutes': 15,
            'completed': false,
            'rawLine': '- [ ] 📖 阅读/亲子共读 15 分钟',
          }),
        ),
      ),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}
