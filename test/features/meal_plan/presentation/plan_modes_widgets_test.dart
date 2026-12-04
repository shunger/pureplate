import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pure_pantry/core/database/app_database.dart';
import 'package:pure_pantry/core/providers/database_providers.dart';
import 'package:pure_pantry/features/meal_plan/data/repositories/ai_plan_repository.dart';
import 'package:pure_pantry/features/meal_plan/domain/models/event_details.dart';
import 'package:pure_pantry/features/meal_plan/presentation/screens/event_plan_screen.dart';
import 'package:pure_pantry/features/meal_plan/presentation/screens/plan_generation_screen.dart';
import 'package:pure_pantry/features/meal_plan/presentation/screens/planner_screen.dart';
import 'package:pure_pantry/features/meal_plan/presentation/widgets/plan_calendar_sheet.dart';
import 'package:pure_pantry/features/settings/presentation/providers/settings_providers.dart';

import '../../../helpers/mock_firebase.dart';
import '../../../helpers/test_database.dart';

const se = Size(375, 667);
const proMax = Size(430, 932);

/// Pumps [child] over a test database, settling drift's real-async streams,
/// and returns the layout errors seen.
Future<List<FlutterErrorDetails>> pumpWithDb(
  WidgetTester tester,
  AppDatabase db,
  Widget child,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final errors = <FlutterErrorDetails>[];
  final previous = FlutterError.onError;
  FlutterError.onError = errors.add;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        aiPlanRepositoryProvider.overrideWithValue(
          AiPlanRepository(MockFirebaseFunctions()),
        ),
        isPremiumProvider.overrideWithValue(const AsyncValue.data(false)),
      ],
      child: MaterialApp(home: child),
    ),
  );
  await settle(tester);
  FlutterError.onError = previous;
  for (final e in errors) {
    debugPrint(e.toString());
  }
  return errors;
}

/// The screen's own scroll view (text fields have scrollables too).
final page = find.byType(Scrollable).first;

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

/// Closes drift's query streams before the test ends.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(Duration.zero);
}

Future<void> addPlan(
  AppDatabase db,
  String id,
  List<(DateTime, String, String)> meals, {
  String planType = 'quick',
  String? title,
  String? detailsJson,
}) async {
  final now = DateTime.now();
  await db.mealPlanDao.insertPlan(
    MealPlansCompanion(
      id: Value(id),
      createdAt: Value(now),
      startDate: Value(meals.first.$1),
      endDate: Value(meals.last.$1),
      planType: Value(planType),
      title: Value(title),
      detailsJson: Value(detailsJson),
    ),
  );
  for (final (i, (_, _, name)) in meals.indexed) {
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion(
            id: Value('$id-r$i'),
            name: Value(name),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }
  await db.mealPlanDao.insertPlanDays([
    for (final (i, (date, type, name)) in meals.indexed)
      MealPlanDaysCompanion(
        id: Value('$id-d$i'),
        planId: Value(id),
        recipeId: Value('$id-r$i'),
        recipeName: Value(name),
        date: Value(date),
        mealType: Value(type),
        sortOrder: Value(i),
      ),
  ]);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime day(int offset) =>
      DateTime(today.year, today.month, today.day + offset);

  group('plan calendar', () {
    // Fixed dates so the month shown never depends on when tests run.
    final tue = DateTime(2026, 12, 8);
    final wed = DateTime(2026, 12, 9);
    for (final (name, size) in [
      ('iPhone SE', se),
      ('iPhone Pro Max', proMax),
    ]) {
      testWidgets('shows what is planned on the chosen day ($name)', (
        tester,
      ) async {
        final db = createTestDatabase();
        addTearDown(() => tester.runAsync(db.close));
        await tester.runAsync(
          () => addPlan(db, 'p', [
            (wed, 'lunch', 'Caesar Wrap'),
            (wed, 'dinner', 'Bacon Cheeseburger'),
          ]),
        );

        final errors = await pumpWithDb(
          tester,
          db,
          Scaffold(
            body: PlanCalendarSheet(
              initial: tue,
              numDays: 2,
              mealTypes: const {'dinner'},
              today: tue,
            ),
          ),
          size,
        );
        expect(errors, isEmpty);
        expect(find.text('Tuesday, December 8'), findsOneWidget);
        expect(find.text('Nothing planned yet'), findsOneWidget);
        // Wednesday's dinner is inside the new plan's two days.
        expect(find.textContaining('1 day already has'), findsOneWidget);
        expect(find.text('Plan Tue, Dec 8 – Wed, Dec 9'), findsOneWidget);

        await tester.tap(
          find.bySemanticsLabel('Wednesday, December 9, 2 planned'),
        );
        await tester.pump();
        expect(find.text('Lunch — Caesar Wrap'), findsOneWidget);
        expect(find.text('Dinner — Bacon Cheeseburger'), findsOneWidget);

        // Days before today can't be chosen.
        await tester.tap(
          find.bySemanticsLabel('Monday, December 7, nothing planned'),
        );
        await tester.pump();
        expect(find.text('Lunch — Caesar Wrap'), findsOneWidget);
        await unmount(tester);
      });
    }
  });

  group('event screen', () {
    for (final (name, size) in [
      ('iPhone SE', se),
      ('iPhone Pro Max', proMax),
    ]) {
      testWidgets('lays out every option ($name)', (tester) async {
        final db = createTestDatabase();
        addTearDown(() => tester.runAsync(db.close));
        final errors = await pumpWithDb(
          tester,
          db,
          const EventPlanScreen(),
          size,
        );
        expect(errors, isEmpty);
        expect(find.text("What's the occasion?"), findsOneWidget);
        expect(find.text('Appetizers'), findsOneWidget);
        expect(find.text('5 dishes · up to 12'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Plan My Menu'),
          200,
          scrollable: page,
        );
        expect(find.text('Make-ahead friendly'), findsOneWidget);
        expect(find.text('Kid-friendly'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await unmount(tester);
      });
    }

    testWidgets('asks for the occasion before planning', (tester) async {
      final db = createTestDatabase();
      addTearDown(() => tester.runAsync(db.close));
      await pumpWithDb(tester, db, const EventPlanScreen(), proMax);
      await tester.scrollUntilVisible(
        find.text('Plan My Menu'),
        200,
        scrollable: page,
      );
      await tester.tap(find.text('Plan My Menu'));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('Name the occasion'),
        -200,
        scrollable: page,
      );
      expect(find.text('Name the occasion'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('adding kids turns on kid-friendly', (tester) async {
      final db = createTestDatabase();
      addTearDown(() => tester.runAsync(db.close));
      await pumpWithDb(tester, db, const EventPlanScreen(), proMax);
      await tester.scrollUntilVisible(
        find.byTooltip('More Kids'),
        200,
        scrollable: page,
      );
      await tester.tap(find.byTooltip('More Kids'));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('Kid-friendly'),
        200,
        scrollable: page,
      );
      final tile = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Kid-friendly'),
      );
      expect(tile.value, isTrue);
      await unmount(tester);
    });
  });

  group('weekend plans', () {
    for (final (name, size) in [
      ('iPhone SE', se),
      ('iPhone Pro Max', proMax),
    ]) {
      testWidgets('weekend options lay out ($name)', (tester) async {
        final db = createTestDatabase();
        addTearDown(() => tester.runAsync(db.close));
        final errors = await pumpWithDb(
          tester,
          db,
          const PlanGenerationScreen(),
          size,
        );
        await tester.tap(find.text('Weekend'));
        await tester.pump();
        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);
        expect(find.text('Plan Your Weekend'), findsOneWidget);
        expect(find.text('Brunch'), findsOneWidget);
        expect(find.text('Fri – Sun'), findsOneWidget);
        expect(find.textContaining('4 meals'), findsOneWidget);

        await tester.tap(find.text('Fri – Sun'));
        await tester.pump();
        expect(find.textContaining('6 meals'), findsOneWidget);
        await unmount(tester);
      });
    }
  });

  testWidgets('Planner shows an event with its courses and prep timeline', (
    tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => tester.runAsync(db.close));
    final details = const EventDetails(
      occasion: "Emma's birthday",
      theme: 'Tacos',
      adults: 6,
      kids: 8,
      prepTimeline: ['1 day before: make the salsa'],
    ).toJsonString();
    await tester.runAsync(() async {
      await addPlan(
        db,
        'party',
        [
          (day(3), 'main', 'Carnitas Tacos'),
          (day(3), 'appetizer', 'Guacamole'),
        ],
        planType: 'event',
        title: "Emma's birthday",
        detailsJson: details,
      );
      await addPlan(db, 'weekend', [
        (day(1), 'dinner', 'Steak'),
        (day(1), 'brunch', 'Pancakes'),
      ], planType: 'weekend');
    });

    final errors = await pumpWithDb(
      tester,
      db,
      const PlannerScreen(),
      const Size(430, 2400),
    );
    expect(errors, isEmpty);
    expect(find.text("Emma's birthday"), findsOneWidget);
    expect(find.text('14 guests · Tacos'), findsOneWidget);
    expect(find.text('Main'), findsOneWidget);
    expect(find.text('Appetizer'), findsOneWidget);
    expect(find.text('Weekend'), findsOneWidget);
    // Brunch is listed before dinner, appetizer before the main.
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Pancakes'), lessThan(top('Steak')));
    expect(top('Guacamole'), lessThan(top('Carnitas Tacos')));

    await tester.tap(find.text('Prep timeline'));
    await settle(tester);
    expect(find.text('1 day before: make the salsa'), findsOneWidget);
    await unmount(tester);
  });
}
