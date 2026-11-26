import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:litchi_journal_flutter/models/diary_document.dart';
import 'package:litchi_journal_flutter/models/focus_timer.dart';
import 'package:litchi_journal_flutter/models/habit_settings.dart';
import 'package:litchi_journal_flutter/theme/app_theme.dart';
import 'package:litchi_journal_flutter/widgets/flora_icon.dart';
import 'package:litchi_journal_flutter/widgets/flora_origin_transform.dart';
import 'package:litchi_journal_flutter/widgets/habit_card.dart';

HabitSection _fiveHabitsSection() => const HabitSection(
  title: '习惯打卡',
  contents: [],
  habits: [
    HabitItem(
      label: '饮水',
      kind: HabitKind.counter,
      checked: false,
      checkable: false,
      value: 1200,
      unit: 'mL',
      rawLine: '- [ ] 饮水：1200mL',
    ),
    HabitItem(
      label: '运动',
      kind: HabitKind.counter,
      checked: true,
      checkable: false,
      value: 6922,
      unit: '步',
      rawLine: '- [x] 运动：6922步',
    ),
    HabitItem(
      label: '阅读',
      kind: HabitKind.duration,
      checked: false,
      checkable: true,
      value: 15,
      unit: '分钟',
      rawLine: '- [ ] 阅读：15分钟',
    ),
    HabitItem(
      label: '学语言',
      kind: HabitKind.duration,
      checked: false,
      checkable: true,
      value: 0,
      unit: '分钟',
      rawLine: '- [ ] 学语言',
    ),
    HabitItem(
      label: '补充剂',
      kind: HabitKind.checkbox,
      checked: true,
      checkable: true,
      rawLine: '- [x] 补充剂',
    ),
  ],
);

Future<void> _pumpCard(
  WidgetTester tester, {
  required HabitSection section,
  double width = 390,
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
  bool readOnly = false,
  Future<bool> Function(HabitStatus)? onUpdate,
  Future<bool> Function(HabitTimerTarget)? onStartDuration,
}) async {
  tester.view.physicalSize = Size(width, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, 844),
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: HabitCard(
              section: section,
              habitSettings: HabitSettings.defaults,
              readOnly: readOnly,
              onUpdate: onUpdate ?? (_) async => true,
              onStartDuration: readOnly ? null : onStartDuration,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('5 个习惯在标准屏排成紧凑双列且第 5 项通栏平衡', (tester) async {
    await _pumpCard(tester, section: _fiveHabitsSection());

    final water = tester.getRect(find.byKey(const ValueKey('habit_tile_water')));
    final steps = tester.getRect(find.byKey(const ValueKey('habit_tile_steps')));
    final reading = tester.getRect(
      find.byKey(const ValueKey('habit_tile_reading')),
    );
    final language = tester.getRect(
      find.byKey(const ValueKey('habit_tile_language')),
    );
    final supplements = tester.getRect(
      find.byKey(const ValueKey('habit_tile_supplements')),
    );

    expect(water.top, closeTo(steps.top, 0.5));
    expect(water.width, closeTo(steps.width, 0.5));
    expect(steps.left, greaterThan(water.right));

    expect(reading.top, closeTo(language.top, 0.5));
    expect(reading.width, closeTo(language.width, 0.5));
    expect(language.left, greaterThan(reading.right));

    expect(supplements.top, greaterThan(reading.bottom));
    expect(supplements.left, closeTo(water.left, 0.5));
    expect(supplements.right, closeTo(steps.right, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('4 个偶数习惯排成对称 2x2 双列且高度一致，计时项显示播放图标与 0 分钟', (tester) async {
    final four = HabitSection(
      title: '习惯打卡',
      contents: const [],
      habits: _fiveHabitsSection().habits.take(4).toList(),
    );
    await _pumpCard(
      tester,
      section: four,
      brightness: Brightness.dark,
      onStartDuration: (_) async => true,
    );

    final water = tester.getRect(find.byKey(const ValueKey('habit_tile_water')));
    final steps = tester.getRect(find.byKey(const ValueKey('habit_tile_steps')));
    final reading = tester.getRect(
      find.byKey(const ValueKey('habit_tile_reading')),
    );
    final language = tester.getRect(
      find.byKey(const ValueKey('habit_tile_language')),
    );

    expect(water.top, closeTo(steps.top, 0.5));
    expect(reading.top, closeTo(language.top, 0.5));
    expect(water.left, closeTo(reading.left, 0.5));
    expect(steps.right, closeTo(language.right, 0.5));
    expect(reading.height, closeTo(water.height, 1.0));
    expect(language.height, closeTo(water.height, 1.0));
    expect(find.text('0 分钟'), findsOneWidget);
    expect(find.text('点击计时'), findsNothing);
    final languageBadge = tester.widget<FloraIcon>(
      find.descendant(
        of: find.byKey(const ValueKey('habit_status_language')),
        matching: find.byType(FloraIcon),
      ),
    );
    expect(languageBadge.name, FloraIcons.play);
    final waterBadge = tester.widget<FloraIcon>(
      find.descendant(
        of: find.byKey(const ValueKey('habit_status_water')),
        matching: find.byType(FloraIcon),
      ),
    );
    expect(waterBadge.name, FloraIcons.add);
    expect(tester.takeException(), isNull);
  });

  testWidgets('超大字体或极窄屏自动回退单列且无溢出', (tester) async {
    await _pumpCard(tester, section: _fiveHabitsSection(), textScale: 1.6);

    final water = tester.getRect(find.byKey(const ValueKey('habit_tile_water')));
    final steps = tester.getRect(find.byKey(const ValueKey('habit_tile_steps')));
    expect(steps.top, greaterThan(water.bottom));
    expect(water.width, closeTo(steps.width, 0.5));
    expect(tester.takeException(), isNull);

    await _pumpCard(tester, section: _fiveHabitsSection(), width: 260);
    final narrowWater = tester.getRect(
      find.byKey(const ValueKey('habit_tile_water')),
    );
    final narrowSteps = tester.getRect(
      find.byKey(const ValueKey('habit_tile_steps')),
    );
    expect(narrowSteps.top, greaterThan(narrowWater.bottom));
    expect(narrowWater.width, closeTo(narrowSteps.width, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('双列模式下点击饮水卡片可弹出饮水面板，点击补充剂可切换勾选', (tester) async {
    HabitStatus? updated;
    await _pumpCard(
      tester,
      section: _fiveHabitsSection(),
      onUpdate: (status) async {
        updated = status;
        return true;
      },
    );

    await tester.tap(find.byKey(const ValueKey('habit_tile_supplements')));
    await tester.pumpAndSettle();
    expect(updated?.supplements, isFalse);

    await tester.tap(find.byKey(const ValueKey('habit_tile_water')));
    await tester.pumpAndSettle();
    expect(find.textContaining('250'), findsWidgets);
  });

  testWidgets('只读历史模式下不显示交互加号或计时徽章', (tester) async {
    await _pumpCard(
      tester,
      section: _fiveHabitsSection(),
      readOnly: true,
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('habit_status_water')),
        matching: find.byType(FloraIcon),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('habit_status_language')),
        matching: find.byType(FloraIcon),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击饮水与运动卡片时抽屉从底部滑出，而非从点击位置展开', (tester) async {
    await _pumpCard(tester, section: _fiveHabitsSection());

    await tester.tap(find.byKey(const ValueKey('habit_tile_water')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(FractionalTranslation), findsOneWidget);
    expect(find.byType(FloraOriginTransform), findsNothing);
    await tester.pumpAndSettle();

    Navigator.of(tester.element(find.byKey(const ValueKey('habit_water_sheet_actions')))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('habit_tile_steps')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(FractionalTranslation), findsOneWidget);
    expect(find.byType(FloraOriginTransform), findsNothing);
    await tester.pumpAndSettle();
  });
}
