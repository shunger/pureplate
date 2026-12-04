import '../../../core/database/app_database.dart' as db;

/// The already-planned meals a new plan would double up on: meals of the
/// same type on its dates (dinner and dinner), or, for an event, any meal on
/// the event's day. Meals already cooked are history and never clash.
List<db.MealPlanDay> planClashes({
  required List<db.MealPlanDay> existing,
  required DateTime start,
  required int numDays,
  Set<String> mealTypes = const {},
  bool isEvent = false,
}) {
  final first = DateTime(start.year, start.month, start.day);
  final end = DateTime(first.year, first.month, first.day + numDays);
  return [
    for (final meal in existing)
      if (!meal.isCooked &&
          !meal.date.isBefore(first) &&
          meal.date.isBefore(end) &&
          (isEvent || mealTypes.contains(meal.mealType)))
        meal,
  ];
}
