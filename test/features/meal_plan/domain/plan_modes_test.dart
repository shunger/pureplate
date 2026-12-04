import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_pantry/core/database/app_database.dart';
import 'package:pure_pantry/features/meal_plan/domain/models/event_details.dart';
import 'package:pure_pantry/features/meal_plan/domain/models/meal_types.dart';
import 'package:pure_pantry/features/meal_plan/domain/plan_clashes.dart';
import 'package:pure_pantry/features/meal_plan/presentation/screens/event_plan_screen.dart';
import 'package:pure_pantry/features/meal_plan/presentation/screens/plan_generation_screen.dart';

import '../../../helpers/test_database.dart';

MealPlanDay meal(
  String id,
  DateTime date, {
  String type = 'dinner',
  bool cooked = false,
  String planId = 'p1',
}) => MealPlanDay(
  id: id,
  planId: planId,
  date: date,
  recipeId: 'r$id',
  recipeName: 'Recipe $id',
  isCooked: cooked,
  sortOrder: 0,
  mealType: type,
);

void main() {
  group('planClashes', () {
    final fri = DateTime(2026, 12, 4);
    final sat = DateTime(2026, 12, 5);
    final sun = DateTime(2026, 12, 6);
    final mon = DateTime(2026, 12, 7);
    final existing = [
      meal('a', fri),
      meal('b', sat, type: 'lunch'),
      meal('c', sat),
      meal('d', sun, cooked: true),
      meal('e', mon),
    ];

    test('only the same meal type on the new dates clashes', () {
      final clashes = planClashes(
        existing: existing,
        start: sat,
        numDays: 2,
        mealTypes: {'dinner'},
      );
      expect(clashes.map((m) => m.id), ['c']);
    });

    test('lunch and dinner on the same day do not clash', () {
      expect(
        planClashes(
          existing: [meal('x', sat)],
          start: sat,
          numDays: 1,
          mealTypes: {'lunch'},
        ),
        isEmpty,
      );
    });

    test('cooked meals never clash', () {
      expect(
        planClashes(
          existing: existing,
          start: sun,
          numDays: 1,
          mealTypes: {'dinner'},
        ),
        isEmpty,
      );
    });

    test('an event clashes with every meal still to cook that day', () {
      final clashes = planClashes(
        existing: existing,
        start: sat,
        numDays: 1,
        isEvent: true,
      );
      expect(clashes.map((m) => m.id), ['b', 'c']);
    });
  });

  group('default dates', () {
    test('weekendStart picks the coming Saturday, or Friday', () {
      final wednesday = DateTime(2026, 12, 2);
      expect(weekendStart(wednesday, withFriday: false), DateTime(2026, 12, 5));
      expect(weekendStart(wednesday, withFriday: true), DateTime(2026, 12, 4));
    });

    test('on a Friday, this weekend starts today', () {
      final friday = DateTime(2026, 12, 4, 9, 15);
      expect(weekendStart(friday, withFriday: true), DateTime(2026, 12, 4));
      expect(weekendStart(friday, withFriday: false), DateTime(2026, 12, 5));
    });

    test('on a Saturday, Sat–Sun is today and Fri–Sun is next week', () {
      final saturday = DateTime(2026, 12, 5);
      expect(weekendStart(saturday, withFriday: false), saturday);
      expect(weekendStart(saturday, withFriday: true), DateTime(2026, 12, 11));
    });

    test('on a Sunday, it is next weekend', () {
      expect(
        weekendStart(DateTime(2026, 12, 6), withFriday: false),
        DateTime(2026, 12, 12),
      );
    });

    test('an event defaults to the coming Saturday', () {
      expect(eventDateDefault(DateTime(2026, 12, 4)), DateTime(2026, 12, 5));
      expect(eventDateDefault(DateTime(2026, 12, 5)), DateTime(2026, 12, 5));
    });
  });

  group('EventDetails', () {
    test('round-trips through JSON', () {
      const details = EventDetails(
        occasion: "Emma's birthday",
        theme: 'tacos',
        adults: 6,
        kids: 8,
        courses: [EventCourse('appetizer', 2), EventCourse('main')],
        budget: 'budget',
        makeAhead: true,
        kidFriendly: true,
        notes: 'One guest is gluten-free',
        prepTimeline: ['1 day before: salsa'],
        makeAheadNotes: {'r1': 'Make the day before'},
      );
      final back = EventDetails.tryParse(details.toJsonString())!;
      expect(back.occasion, details.occasion);
      expect(back.guests, 14);
      expect(back.courses, details.courses);
      expect(back.dishCount, 3);
      expect(back.makeAhead, isTrue);
      expect(back.prepTimeline, details.prepTimeline);
      expect(back.makeAheadNotes, details.makeAheadNotes);
      expect(details.toRequest('Saturday')['courses'], [
        {'course': 'appetizer', 'count': 2},
        {'course': 'main', 'count': 1},
      ]);
    });

    test('ignores missing or broken JSON', () {
      expect(EventDetails.tryParse(null), isNull);
      expect(EventDetails.tryParse('not json'), isNull);
    });
  });

  test('meal types sort in the order a day runs', () {
    final types = ['dinner', 'drink', 'brunch', 'lunch', 'main', 'breakfast']
      ..sort((a, b) => MealTypes.order(a).compareTo(MealTypes.order(b)));
    expect(types, ['breakfast', 'brunch', 'lunch', 'dinner', 'main', 'drink']);
    expect(MealTypes.label('brunch'), 'Brunch');
    expect(MealTypes.label('appetizer'), 'Appetizer');
  });

  group('MealPlanDao.removeDays', () {
    late AppDatabase db;
    setUp(() => db = createTestDatabase());
    tearDown(() => db.close());

    Future<void> plan(String id, List<(String, DateTime)> days) async {
      final now = DateTime.now();
      await db.mealPlanDao.insertPlan(
        MealPlansCompanion(
          id: Value(id),
          createdAt: Value(now),
          startDate: Value(days.first.$2),
          endDate: Value(days.last.$2),
        ),
      );
      for (final (dayId, _) in days) {
        await db
            .into(db.recipes)
            .insert(
              RecipesCompanion(
                id: Value('r$dayId'),
                name: Value('Recipe $dayId'),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            );
      }
      await db.mealPlanDao.insertPlanDays([
        for (final (dayId, date) in days)
          MealPlanDaysCompanion(
            id: Value(dayId),
            planId: Value(id),
            date: Value(date),
            recipeId: Value('r$dayId'),
            recipeName: Value('Recipe $dayId'),
          ),
      ]);
    }

    test(
      'shrinks a plan to the days it keeps, deletes an emptied one',
      () async {
        await plan('week', [
          ('w1', DateTime(2026, 12, 3)),
          ('w2', DateTime(2026, 12, 4)),
          ('w3', DateTime(2026, 12, 5)),
        ]);
        await plan('old', [('o1', DateTime(2026, 12, 5))]);

        await db.mealPlanDao.removeDays(['w3', 'o1']);

        final plans = await db.mealPlanDao.getAllPlans();
        expect(plans.map((p) => p.id), ['week']);
        expect(plans.single.startDate, DateTime(2026, 12, 3));
        expect(plans.single.endDate, DateTime(2026, 12, 4));
        final left = await db.mealPlanDao.getMealsBetween(
          DateTime(2026, 12, 1),
          DateTime(2026, 12, 31),
        );
        expect(left.map((d) => d.id), ['w1', 'w2']);
      },
    );

    test(
      'moving a plan across the end of daylight saving keeps midnights',
      () async {
        await plan('p', [
          ('a', DateTime(2026, 10, 30)),
          ('b', DateTime(2026, 10, 31)),
        ]);
        await db.mealPlanDao.shiftPlanStartDate('p', DateTime(2026, 11, 1));
        final days = await db.mealPlanDao.getDaysForPlan('p');
        expect(days.map((d) => d.date), [
          DateTime(2026, 11, 1),
          DateTime(2026, 11, 2),
        ]);
        final moved = (await db.mealPlanDao.getAllPlans()).single;
        expect(moved.startDate, DateTime(2026, 11, 1));
        expect(moved.endDate, DateTime(2026, 11, 2));
      },
    );

    test('getMealsBetween includes the whole last day', () async {
      await plan('p', [
        ('a', DateTime(2026, 12, 4)),
        ('b', DateTime(2026, 12, 5, 23)),
        ('c', DateTime(2026, 12, 6)),
      ]);
      final meals = await db.mealPlanDao.getMealsBetween(
        DateTime(2026, 12, 4),
        DateTime(2026, 12, 5),
      );
      expect(meals.map((d) => d.id), ['a', 'b']);
    });
  });
}
