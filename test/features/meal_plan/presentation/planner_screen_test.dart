import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_pantry/core/database/app_database.dart';
import 'package:pure_pantry/core/providers/database_providers.dart';
import 'package:pure_pantry/features/meal_plan/presentation/screens/planner_screen.dart';

import '../../../helpers/test_database.dart';

void main() {
  testWidgets('shows each upcoming plan with its own meals', (tester) async {
    final db = createTestDatabase();
    addTearDown(() => tester.runAsync(db.close));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    DateTime day(int offset) =>
        DateTime(today.year, today.month, today.day + offset);

    Future<void> addPlan(String id, int startOffset, List<String> meals) async {
      await db.mealPlanDao.insertPlan(
        MealPlansCompanion(
          id: Value(id),
          createdAt: Value(now),
          startDate: Value(day(startOffset)),
          endDate: Value(day(startOffset + meals.length - 1)),
        ),
      );
      for (final (i, name) in meals.indexed) {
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
        for (final (i, name) in meals.indexed)
          MealPlanDaysCompanion(
            id: Value('$id-d$i'),
            planId: Value(id),
            recipeId: Value('$id-r$i'),
            recipeName: Value(name),
            date: Value(day(startOffset + i)),
          ),
      ]);
    }

    // The database runs on real async; the widget test clock is fake.
    await tester.runAsync(() async {
      await addPlan('weekend', 0, ['Weekend Tacos', 'Weekend Pasta']);
      await addPlan('vacation', 20, ['Beach Fish']);
    });

    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: PlannerScreen()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    FlutterError.onError = previous;

    for (final e in errors) {
      debugPrint(e.toString());
    }
    expect(errors, isEmpty);
    expect(find.text('Weekend Tacos'), findsOneWidget);
    expect(find.text('Weekend Pasta'), findsOneWidget);
    expect(find.text('Beach Fish'), findsOneWidget);
    expect(
      find.text('Press and hold a meal to move it to another day'),
      findsOneWidget,
    );
    // Weekend plan comes before the vacation.
    expect(
      tester.getTopLeft(find.text('Weekend Tacos')).dy,
      lessThan(tester.getTopLeft(find.text('Beach Fish')).dy),
    );

    // Close the database's query streams before the test ends.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });
}
