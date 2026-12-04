import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/app_database.dart';

import '../../../../core/providers/database_providers.dart';
import '../../../../core/providers/today_provider.dart';
import '../../../meal_plan/domain/models/meal_types.dart';

/// Stats computed from pantry items for the home dashboard.
class PantryStats {
  final int totalItems;
  final int expiringCount;
  final int lowStockCount;

  const PantryStats({
    this.totalItems = 0,
    this.expiringCount = 0,
    this.lowStockCount = 0,
  });
}

/// Computes pantry stats from the pantry items stream.
/// Works with Drift DB PantryItem rows (not domain model).
final pantryStatsProvider = Provider<AsyncValue<PantryStats>>((ref) {
  final pantryAsync = ref.watch(pantryItemsProvider);
  return pantryAsync.whenData((items) {
    final now = DateTime.now();
    final expiring = items.where((i) {
      if (i.expiresAt == null) return false;
      final days = i.expiresAt!.difference(now).inDays;
      return days >= 0 && days <= 7;
    }).length;
    final lowStock = items
        .where((i) => i.isStaple && i.quantity <= i.reorderThreshold)
        .length;
    return PantryStats(
      totalItems: items.length,
      expiringCount: expiring,
      lowStockCount: lowStock,
    );
  });
});

/// Today's meal from the meal plan (one-shot future, not a stream).
final todaysMealProvider = FutureProvider((ref) async {
  final dao = ref.watch(mealPlanDaoProvider);
  return dao.getTodaysMeal();
});

/// What Home shows under "Up next": the meals planned for today, and the
/// first uncooked meal after today (shown when today has nothing planned).
class HomeMeals {
  final List<MealPlanDay> today;
  final MealPlanDay? next;

  const HomeMeals({this.today = const [], this.next});

  /// Splits [upcoming] (meals from [today] on, in date order) into today's
  /// meals and the next one after today.
  factory HomeMeals.from(List<MealPlanDay> upcoming, DateTime today) {
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    return HomeMeals(
      // Breakfast before lunch before dinner, whichever plan they're from.
      today: upcoming.where((m) => m.date.isBefore(tomorrow)).toList()
        ..sort(
          (a, b) => MealTypes.order(a.mealType).compareTo(
            MealTypes.order(b.mealType),
          ),
        ),
      next: upcoming
          .where((m) => !m.date.isBefore(tomorrow) && !m.isCooked)
          .firstOrNull,
    );
  }
}

/// Today's meals and the next planned one, kept up to date as plans change
/// and as the day turns over.
final homeMealsProvider = StreamProvider<HomeMeals>((ref) {
  final today =
      ref.watch(todayProvider).valueOrNull ?? dateOnly(DateTime.now());
  return ref
      .watch(mealPlanDaoProvider)
      .watchMealsFrom(today)
      .map((upcoming) => HomeMeals.from(upcoming, today));
});
