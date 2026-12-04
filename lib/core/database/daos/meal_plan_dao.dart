import 'package:drift/drift.dart';
import '../app_database.dart';
import '../tables/meal_plans_table.dart';
import '../tables/meal_plan_days_table.dart';

part 'meal_plan_dao.g.dart';

@DriftAccessor(tables: [MealPlans, MealPlanDays])
class MealPlanDao extends DatabaseAccessor<AppDatabase>
    with _$MealPlanDaoMixin {
  MealPlanDao(super.db);

  // ── Plan queries ────────────────────────────────────────

  Future<List<MealPlan>> getAllPlans() => (select(
    mealPlans,
  )..orderBy([(p) => OrderingTerm.desc(p.createdAt)])).get();

  Stream<List<MealPlan>> watchAllPlans() => (select(
    mealPlans,
  )..orderBy([(p) => OrderingTerm.desc(p.createdAt)])).watch();

  Future<MealPlan?> getLatestPlan() =>
      (select(mealPlans)
            ..orderBy([(p) => OrderingTerm.desc(p.createdAt)])
            ..limit(1))
          .getSingleOrNull();

  // ── Day queries ─────────────────────────────────────────

  Future<List<MealPlanDay>> getDaysForPlan(String planId) =>
      (select(mealPlanDays)
            ..where((d) => d.planId.equals(planId))
            ..orderBy([(d) => OrderingTerm.asc(d.date)]))
          .get();

  Stream<List<MealPlanDay>> watchDaysForPlan(String planId) =>
      (select(mealPlanDays)
            ..where((d) => d.planId.equals(planId))
            ..orderBy([(d) => OrderingTerm.asc(d.date)]))
          .watch();

  /// Get today's meal plan day (if any plan covers today).
  Future<MealPlanDay?> getTodaysMeal() {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = todayStart.add(const Duration(days: 1));
    return (select(mealPlanDays)..where(
          (d) =>
              d.date.isBiggerOrEqualValue(todayStart) &
              d.date.isSmallerThanValue(todayEnd),
        ))
        .getSingleOrNull();
  }

  /// Get all meals planned for today, ordered by sortOrder.
  Future<List<MealPlanDay>> getTodaysMeals() {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = todayStart.add(const Duration(days: 1));
    return (select(mealPlanDays)
          ..where(
            (d) =>
                d.date.isBiggerOrEqualValue(todayStart) &
                d.date.isSmallerThanValue(todayEnd),
          )
          ..orderBy([(d) => OrderingTerm.asc(d.sortOrder)]))
        .get();
  }

  /// Watches every planned meal, in date order then plan order.
  Stream<List<MealPlanDay>> watchAllDays() =>
      (select(mealPlanDays)..orderBy([
            (d) => OrderingTerm.asc(d.date),
            (d) => OrderingTerm.asc(d.sortOrder),
          ]))
          .watch();

  /// Watches every meal planned on or after [from] (a local midnight), in
  /// date order and then plan order. Home uses it for today's meals and the
  /// next one coming up, and it re-emits when a plan is added, moved, swapped
  /// or marked cooked.
  Stream<List<MealPlanDay>> watchMealsFrom(DateTime from) =>
      (select(mealPlanDays)
            ..where((d) => d.date.isBiggerOrEqualValue(from))
            ..orderBy([
              (d) => OrderingTerm.asc(d.date),
              (d) => OrderingTerm.asc(d.sortOrder),
            ]))
          .watch();

  /// Every meal planned from [from] through [to] (local midnights, both
  /// included), in date order.
  Future<List<MealPlanDay>> getMealsBetween(DateTime from, DateTime to) {
    final end = DateTime(to.year, to.month, to.day + 1);
    return (select(mealPlanDays)
          ..where(
            (d) =>
                d.date.isBiggerOrEqualValue(from) &
                d.date.isSmallerThanValue(end),
          )
          ..orderBy([
            (d) => OrderingTerm.asc(d.date),
            (d) => OrderingTerm.asc(d.sortOrder),
          ]))
        .get();
  }

  /// Get all meals planned for tomorrow, ordered by sortOrder.
  Future<List<MealPlanDay>> getTomorrowsMeals() {
    final now = DateTime.now();
    final tomorrowStart = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 1));
    final tomorrowEnd = tomorrowStart.add(const Duration(days: 1));
    return (select(mealPlanDays)
          ..where(
            (d) =>
                d.date.isBiggerOrEqualValue(tomorrowStart) &
                d.date.isSmallerThanValue(tomorrowEnd),
          )
          ..orderBy([(d) => OrderingTerm.asc(d.sortOrder)]))
        .get();
  }

  /// Watch all meal plan days for a given recipe, ordered by date desc.
  Stream<List<MealPlanDay>> watchDaysForRecipe(String recipeId) =>
      (select(mealPlanDays)
            ..where((d) => d.recipeId.equals(recipeId))
            ..orderBy([(d) => OrderingTerm.desc(d.date)]))
          .watch();

  /// Get recent meal plan days for the last N days (for AI context).
  Future<List<MealPlanDay>> getRecentMeals({int withinDays = 14}) {
    final cutoff = DateTime.now().subtract(Duration(days: withinDays));
    return (select(mealPlanDays)
          ..where(
            (d) =>
                d.date.isBiggerOrEqualValue(cutoff) & d.isCooked.equals(true),
          )
          ..orderBy([(d) => OrderingTerm.desc(d.date)]))
        .get();
  }

  // ── Mutations ───────────────────────────────────────────

  Future<void> insertPlan(MealPlansCompanion plan) =>
      into(mealPlans).insertOnConflictUpdate(plan);

  Future<void> insertPlanDays(List<MealPlanDaysCompanion> days) =>
      batch((b) => b.insertAllOnConflictUpdate(mealPlanDays, days));

  Future<void> deletePlan(String id) => transaction(() async {
    await (delete(mealPlanDays)..where((d) => d.planId.equals(id))).go();
    await (delete(mealPlans)..where((p) => p.id.equals(id))).go();
  });

  /// Removes the planned meals [dayIds] (a new plan replaced them). A plan
  /// left with no meals is deleted; the others shrink to the dates they still
  /// cover.
  Future<void> removeDays(Iterable<String> dayIds) => transaction(() async {
    final ids = dayIds.toSet();
    if (ids.isEmpty) return;
    final removed = await (select(
      mealPlanDays,
    )..where((d) => d.id.isIn(ids))).get();
    await (delete(mealPlanDays)..where((d) => d.id.isIn(ids))).go();

    for (final planId in removed.map((d) => d.planId).toSet()) {
      final left = await getDaysForPlan(planId);
      if (left.isEmpty) {
        await (delete(mealPlans)..where((p) => p.id.equals(planId))).go();
        continue;
      }
      await (update(mealPlans)..where((p) => p.id.equals(planId))).write(
        MealPlansCompanion(
          startDate: Value(left.first.date),
          endDate: Value(left.last.date),
        ),
      );
    }
  });

  Future<void> updatePlanDetails(String planId, String detailsJson) =>
      (update(mealPlans)..where((p) => p.id.equals(planId))).write(
        MealPlansCompanion(detailsJson: Value(detailsJson)),
      );

  /// Cooking a planned meal also marks its recipe as one of the user's own.
  Future<void> markCooked(String dayId, bool isCooked) async {
    await (update(mealPlanDays)..where((d) => d.id.equals(dayId))).write(
      MealPlanDaysCompanion(isCooked: Value(isCooked)),
    );
    if (isCooked) {
      await customUpdate(
        'UPDATE recipes SET is_mine = 1 '
        'WHERE id = (SELECT recipe_id FROM meal_plan_days WHERE id = ?)',
        variables: [Variable.withString(dayId)],
        updates: {attachedDatabase.recipes},
        updateKind: UpdateKind.update,
      );
    }
  }

  Future<void> updateDayRecipe(
    String dayId,
    String recipeId,
    String recipeName,
  ) => (update(mealPlanDays)..where((d) => d.id.equals(dayId))).write(
    MealPlanDaysCompanion(
      recipeId: Value(recipeId),
      recipeName: Value(recipeName),
    ),
  );

  /// Shift an entire plan to a new start date, updating the plan's
  /// start/end dates and each day's date by the same number of calendar
  /// days (not hours, so a daylight-saving change can't land a meal at 11 pm
  /// the day before).
  Future<void> shiftPlanStartDate(String planId, DateTime newStart) =>
      transaction(() async {
        final plan = await (select(
          mealPlans,
        )..where((p) => p.id.equals(planId))).getSingle();
        DateTime utcDay(DateTime d) => DateTime.utc(d.year, d.month, d.day);
        final offset = utcDay(
          newStart,
        ).difference(utcDay(plan.startDate)).inDays;
        DateTime shift(DateTime d) =>
            DateTime(d.year, d.month, d.day + offset, d.hour, d.minute);

        await (update(mealPlans)..where((p) => p.id.equals(planId))).write(
          MealPlansCompanion(
            startDate: Value(shift(plan.startDate)),
            endDate: Value(shift(plan.endDate)),
          ),
        );

        final days = await (select(
          mealPlanDays,
        )..where((d) => d.planId.equals(planId))).get();
        for (final day in days) {
          await (update(mealPlanDays)..where((d) => d.id.equals(day.id))).write(
            MealPlanDaysCompanion(date: Value(shift(day.date))),
          );
        }
      });

  /// Swap dates of two plan days (for drag-and-drop reorder).
  Future<void> swapDayDates(String dayId1, String dayId2) =>
      transaction(() async {
        final day1 = await (select(
          mealPlanDays,
        )..where((d) => d.id.equals(dayId1))).getSingle();
        final day2 = await (select(
          mealPlanDays,
        )..where((d) => d.id.equals(dayId2))).getSingle();
        await (update(mealPlanDays)..where((d) => d.id.equals(dayId1))).write(
          MealPlanDaysCompanion(date: Value(day2.date)),
        );
        await (update(mealPlanDays)..where((d) => d.id.equals(dayId2))).write(
          MealPlanDaysCompanion(date: Value(day1.date)),
        );
      });
}
