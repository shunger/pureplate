import 'package:flutter_test/flutter_test.dart';
import 'package:pure_pantry/core/database/app_database.dart';
import 'package:pure_pantry/features/home/presentation/providers/home_providers.dart';

MealPlanDay _meal(String id, DateTime date, {bool cooked = false}) =>
    MealPlanDay(
      id: id,
      planId: 'p1',
      date: date,
      recipeId: 'r-$id',
      recipeName: 'Recipe $id',
      isCooked: cooked,
      sortOrder: 0,
      mealType: 'dinner',
    );

void main() {
  final today = DateTime(2026, 12, 3);

  test("separates today's meals from the next one", () {
    final meals = HomeMeals.from([
      _meal('today', DateTime(2026, 12, 3, 18)),
      _meal('mon', DateTime(2026, 12, 7)),
      _meal('tue', DateTime(2026, 12, 8)),
    ], today);
    expect(meals.today.map((m) => m.id), ['today']);
    expect(meals.next?.id, 'mon');
  });

  test('finds the next meal when nothing is planned today', () {
    final meals = HomeMeals.from([_meal('mon', DateTime(2026, 12, 7))], today);
    expect(meals.today, isEmpty);
    expect(meals.next?.id, 'mon');
  });

  test('skips meals already marked cooked', () {
    final meals = HomeMeals.from([
      _meal('mon', DateTime(2026, 12, 7), cooked: true),
      _meal('tue', DateTime(2026, 12, 8)),
    ], today);
    expect(meals.next?.id, 'tue');
  });

  test('has nothing when no meals are planned', () {
    final meals = HomeMeals.from(const [], today);
    expect(meals.today, isEmpty);
    expect(meals.next, isNull);
  });
}
