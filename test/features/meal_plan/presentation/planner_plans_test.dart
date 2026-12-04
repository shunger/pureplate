import 'package:flutter_test/flutter_test.dart';
import 'package:pure_pantry/features/meal_plan/domain/models/meal_plan.dart';
import 'package:pure_pantry/features/meal_plan/presentation/providers/meal_plan_providers.dart';
import 'package:pure_pantry/features/meal_plan/presentation/screens/plan_generation_screen.dart';

MealPlan _plan(
  String id,
  DateTime start,
  DateTime end, {
  DateTime? createdAt,
  List<DateTime> extraDays = const [],
}) => MealPlan(
  id: id,
  createdAt: createdAt ?? start,
  startDate: start,
  endDate: end,
  days: [
    for (final (i, date) in extraDays.indexed)
      MealPlanDay(
        id: '$id-$i',
        planId: id,
        date: date,
        recipeId: 'r$i',
        recipeName: 'Recipe $i',
      ),
  ],
);

void main() {
  final today = DateTime(2026, 12, 4); // a Friday

  group('plannerPlans', () {
    test('shows every current and upcoming plan, earliest first', () {
      final vacation = _plan(
        'vacation',
        DateTime(2026, 12, 21),
        DateTime(2026, 12, 27),
      );
      final nextWeek = _plan(
        'week',
        DateTime(2026, 12, 7),
        DateTime(2026, 12, 11),
      );
      final weekend = _plan(
        'weekend',
        DateTime(2026, 12, 4),
        DateTime(2026, 12, 6),
      );
      final over = _plan(
        'over',
        DateTime(2026, 11, 23),
        DateTime(2026, 11, 27),
      );

      final shown = plannerPlans([vacation, over, nextWeek, weekend], today);
      expect(shown.map((p) => p.id), ['weekend', 'week', 'vacation']);
    });

    test('keeps a plan with a meal added after its end date', () {
      final plan = _plan(
        'p',
        DateTime(2026, 11, 30),
        DateTime(2026, 12, 2),
        extraDays: [DateTime(2026, 12, 5)],
      );
      expect(plannerPlans([plan], today).map((p) => p.id), ['p']);
    });

    test('falls back to the most recent plan when all are over', () {
      final older = _plan(
        'older',
        DateTime(2026, 11, 9),
        DateTime(2026, 11, 13),
        createdAt: DateTime(2026, 11, 6),
      );
      final newer = _plan(
        'newer',
        DateTime(2026, 11, 23),
        DateTime(2026, 11, 27),
        createdAt: DateTime(2026, 11, 20),
      );
      expect(plannerPlans([newer, older], today).map((p) => p.id), ['newer']);
    });

    test('is empty when there are no plans', () {
      expect(plannerPlans(const [], today), isEmpty);
    });
  });

  group('plan start default', () {
    test('is the coming Monday', () {
      expect(planStartDefault(today), DateTime(2026, 12, 7));
    });

    test('is today on a Monday', () {
      expect(planStartDefault(DateTime(2026, 12, 7)), DateTime(2026, 12, 7));
    });
  });
}
