import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/app_database.dart' as db;
import '../../../../core/providers/database_providers.dart';
import '../../../../core/providers/today_provider.dart';
import '../../data/datasources/meal_plan_mapper.dart';
import '../../domain/models/meal_plan.dart';

/// All meal plans mapped to domain models with their days.
final allMealPlansDomainProvider = StreamProvider<List<MealPlan>>((ref) {
  final mealPlanDao = ref.watch(mealPlanDaoProvider);
  return mealPlanDao.watchAllPlans().asyncMap((plans) async {
    final result = <MealPlan>[];
    for (final plan in plans) {
      final days = await mealPlanDao.getDaysForPlan(plan.id);
      result.add(MealPlanMapper.fromDbWithDays(plan, days));
    }
    return result;
  });
});

/// The most recent meal plan with its days.
///
/// Watches both the `mealPlans` table (for plan create/delete/date shifts)
/// and the `mealPlanDays` table (for reorders, mark-cooked, recipe swaps).
/// Without watching days, drag-and-drop reordering wouldn't trigger a
/// UI rebuild since `swapDayDates` only touches the days table.
final latestMealPlanProvider = StreamProvider<MealPlan?>((ref) {
  final dao = ref.watch(mealPlanDaoProvider);

  StreamSubscription<dynamic>? daysSub;
  final controller = StreamController<MealPlan?>();

  final plansSub = dao.watchAllPlans().listen((plans) {
    daysSub?.cancel();
    if (plans.isEmpty) {
      controller.add(null);
      return;
    }
    final latest = plans.first; // Already sorted by createdAt desc
    daysSub = dao.watchDaysForPlan(latest.id).listen((days) {
      controller.add(MealPlanMapper.fromDbWithDays(latest, days));
    });
  });

  ref.onDispose(() {
    daysSub?.cancel();
    plansSub.cancel();
    controller.close();
  });

  return controller.stream;
});

/// A single meal plan with its days, by ID.
final mealPlanDetailProvider = StreamProvider.family<MealPlan?, String>((
  ref,
  planId,
) {
  final mealPlanDao = ref.watch(mealPlanDaoProvider);
  return mealPlanDao.watchDaysForPlan(planId).asyncMap((days) async {
    final plans = await mealPlanDao.getAllPlans();
    final plan = plans.where((p) => p.id == planId).firstOrNull;
    if (plan == null) return null;
    return MealPlanMapper.fromDbWithDays(plan, days);
  });
});

/// All meal plan days for a given recipe ID (for "Mark Cooked" on detail screen).
final mealPlanDaysForRecipeProvider =
    StreamProvider.family<List<MealPlanDay>, String>((ref, recipeId) {
      final mealPlanDao = ref.watch(mealPlanDaoProvider);
      return mealPlanDao
          .watchDaysForRecipe(recipeId)
          .map((days) => days.map(MealPlanMapper.dayFromDb).toList());
    });

/// Days for a specific plan.
final planDaysProvider = StreamProvider.family<List<MealPlanDay>, String>((
  ref,
  planId,
) {
  final mealPlanDao = ref.watch(mealPlanDaoProvider);
  return mealPlanDao
      .watchDaysForPlan(planId)
      .map((days) => days.map(MealPlanMapper.dayFromDb).toList());
});

/// The plans the Planner shows: every plan that is under way or still to come,
/// earliest first, so a weekend, next week and a vacation can all be planned
/// at once. When none is current, the most recent plan is shown instead, so
/// the Planner isn't empty the day after a plan ends.
List<MealPlan> plannerPlans(List<MealPlan> plans, DateTime today) {
  bool isCurrent(MealPlan plan) =>
      !plan.endDate.isBefore(today) ||
      plan.days.any((d) => !d.date.isBefore(today));

  final current = plans.where(isCurrent).toList()
    ..sort((a, b) => a.startDate.compareTo(b.startDate));
  if (current.isNotEmpty || plans.isEmpty) return current;

  final latest = plans.reduce(
    (a, b) => b.createdAt.isAfter(a.createdAt) ? b : a,
  );
  return [latest];
}

/// [plannerPlans], kept up to date as plans and their meals change and as the
/// day turns over.
final plannerPlansProvider = StreamProvider<List<MealPlan>>((ref) {
  final dao = ref.watch(mealPlanDaoProvider);
  final today =
      ref.watch(todayProvider).valueOrNull ?? dateOnly(DateTime.now());

  final controller = StreamController<List<MealPlan>>();
  List<db.MealPlan>? plans;
  List<db.MealPlanDay>? days;

  void emit() {
    final p = plans, d = days;
    if (p == null || d == null) return;
    final byPlan = <String, List<db.MealPlanDay>>{};
    for (final day in d) {
      (byPlan[day.planId] ??= []).add(day);
    }
    final domain = [
      for (final plan in p)
        MealPlanMapper.fromDbWithDays(plan, byPlan[plan.id] ?? const []),
    ];
    controller.add(plannerPlans(domain, today));
  }

  final plansSub = dao.watchAllPlans().listen((value) {
    plans = value;
    emit();
  });
  final daysSub = dao.watchAllDays().listen((value) {
    days = value;
    emit();
  });
  ref.onDispose(() {
    plansSub.cancel();
    daysSub.cancel();
    controller.close();
  });
  return controller.stream;
});

/// Every planned meal, in date order (the plan calendar marks them).
final allPlannedMealsProvider = StreamProvider<List<db.MealPlanDay>>(
  (ref) => ref.watch(mealPlanDaoProvider).watchAllDays(),
);

/// Every plan by id (the calendar names the event a meal belongs to).
final allPlansByIdProvider = StreamProvider<Map<String, db.MealPlan>>(
  (ref) => ref
      .watch(mealPlanDaoProvider)
      .watchAllPlans()
      .map((plans) => {for (final p in plans) p.id: p}),
);
