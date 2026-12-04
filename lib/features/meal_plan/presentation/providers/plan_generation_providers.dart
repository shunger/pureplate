import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/database/app_database.dart' as db;
import '../../../../core/database/daos/meal_plan_dao.dart';
import '../../../../core/database/daos/preferences_dao.dart';
import '../../../../core/database/daos/recipe_dao.dart';
import '../../../../core/database/daos/shopping_list_dao.dart';
import '../../../../core/database/daos/family_profile_dao.dart';
import '../../../../core/database/daos/feedback_dao.dart';
import '../../../../core/database/daos/pantry_dao.dart';
import '../../../../core/providers/database_providers.dart';
import '../../data/repositories/ai_plan_repository.dart';
import '../../domain/models/ai_quota.dart';
import 'quota_providers.dart';
import '../../data/datasources/preference_summary_builder.dart';
import '../../data/datasources/meal_plan_mapper.dart';
import '../../../recipes/data/datasources/recipe_mapper.dart';
import '../../../../shared/models/dietary_restriction.dart';
import '../../../../shared/models/product_category.dart';
import '../../domain/models/event_details.dart';
import '../../domain/models/family_profile.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/meal_types.dart';
import '../../../recipes/domain/models/recipe.dart';
import '../../../pantry/domain/models/pantry_item.dart';

/// State for the plan generation flow.
class PlanGenerationState {
  final bool isGenerating;
  final String? planId;
  final String? errorMessage;

  const PlanGenerationState({
    this.isGenerating = false,
    this.planId,
    this.errorMessage,
  });

  PlanGenerationState copyWith({
    bool? isGenerating,
    String? planId,
    String? errorMessage,
  }) {
    return PlanGenerationState(
      isGenerating: isGenerating ?? this.isGenerating,
      planId: planId ?? this.planId,
      errorMessage: errorMessage,
    );
  }
}

/// Manages the full plan generation lifecycle:
/// 1. Build preference summary from local data.
/// 2. Call AI backend via AiPlanRepository.
/// 3. Save results to local DB.
/// 4. Trigger auto-shopping-list generation.
class PlanGenerationNotifier extends StateNotifier<PlanGenerationState> {
  final AiPlanRepository _aiRepo;
  final PreferenceSummaryBuilder _summaryBuilder;
  final MealPlanDao _mealPlanDao;
  final PreferencesDao _preferencesDao;
  final RecipeDao _recipeDao;
  final ShoppingListDao _shoppingListDao;
  final FamilyProfileDao _familyProfileDao;
  final PantryDao _pantryDao;
  final FeedbackDao _feedbackDao;

  /// Called with the weekly usage the backend reports after each generation,
  /// so the planner can show what is left before the next attempt.
  final void Function(AiQuotaStatus?)? _onQuota;

  PlanGenerationNotifier({
    required AiPlanRepository aiRepo,
    required PreferenceSummaryBuilder summaryBuilder,
    required MealPlanDao mealPlanDao,
    required PreferencesDao preferencesDao,
    required RecipeDao recipeDao,
    required ShoppingListDao shoppingListDao,
    required FamilyProfileDao familyProfileDao,
    required PantryDao pantryDao,
    required FeedbackDao feedbackDao,
    void Function(AiQuotaStatus?)? onQuota,
  }) : _aiRepo = aiRepo,
       _summaryBuilder = summaryBuilder,
       _mealPlanDao = mealPlanDao,
       _preferencesDao = preferencesDao,
       _recipeDao = recipeDao,
       _shoppingListDao = shoppingListDao,
       _familyProfileDao = familyProfileDao,
       _pantryDao = pantryDao,
       _feedbackDao = feedbackDao,
       _onQuota = onQuota,
       super(const PlanGenerationState());

  /// Generate a plan for [numDays] days, starting on [startDate] (next Monday
  /// when not given).
  ///
  /// [mealTypes] makes a weekend-style plan with each of those meals every
  /// day; otherwise each day gets the user's usual meal type. Once the plan
  /// is saved, the meals [replaceDayIds] (clashes the user chose to replace)
  /// are removed.
  ///
  /// Returns the plan ID on success, null on failure.
  Future<String?> generate({
    required int numDays,
    String userPrompt = '',
    DateTime? startDate,
    List<String>? mealTypes,
    Iterable<String> replaceDayIds = const [],
  }) async {
    state = state.copyWith(isGenerating: true, errorMessage: null);

    try {
      final summary = await _buildSummary(userPrompt: userPrompt);

      // Day labels from the chosen first day.
      final start = startDate ?? _nextMonday(DateTime.now());
      final firstDay = DateTime(start.year, start.month, start.day);
      final dayLabels = List.generate(
        numDays,
        (i) => DateFormat(
          'EEEE',
        ).format(DateTime(firstDay.year, firstDay.month, firstDay.day + i)),
      );

      final weekend = mealTypes != null && mealTypes.isNotEmpty;
      final userPrefs = await _preferencesDao.getPreferences();
      final result = await _aiRepo.generatePlan(
        numDays: numDays,
        dayLabels: dayLabels,
        preferenceSummary: summary,
        mealType: userPrefs.mealType,
        mealTypes: weekend ? mealTypes : null,
        planType: weekend ? PlanType.weekend : PlanType.quick,
        startDate: firstDay,
      );
      _onQuota?.call(result.quota);

      await _save(
        result,
        listName: 'Meal Plan - ${DateFormat('MMM d').format(firstDay)}',
        replaceDayIds: replaceDayIds,
      );
      state = state.copyWith(isGenerating: false, planId: result.plan.id);
      return result.plan.id;
    } on AiPlanException catch (e) {
      state = state.copyWith(isGenerating: false, errorMessage: e.message);
      return null;
    } catch (e, stackTrace) {
      debugPrint('PlanGeneration error: $e');
      debugPrint('PlanGeneration stack: $stackTrace');
      state = state.copyWith(
        isGenerating: false,
        errorMessage: 'Something went wrong. Please try again.',
      );
      return null;
    }
  }

  /// Plan an event menu (party, birthday, holiday meal) on [date].
  ///
  /// Returns the plan ID on success, null on failure.
  Future<String?> generateEvent({
    required EventDetails details,
    required DateTime date,
    Iterable<String> replaceDayIds = const [],
  }) async {
    state = state.copyWith(isGenerating: true, errorMessage: null);
    try {
      final summary = await _buildSummary();
      final result = await _aiRepo.generateEvent(
        details: details,
        date: date,
        preferenceSummary: summary,
      );
      _onQuota?.call(result.quota);

      await _save(
        result,
        listName: '${details.occasion} - ${DateFormat('MMM d').format(date)}',
        replaceDayIds: replaceDayIds,
      );
      state = state.copyWith(isGenerating: false, planId: result.plan.id);
      return result.plan.id;
    } on AiPlanException catch (e) {
      state = state.copyWith(isGenerating: false, errorMessage: e.message);
      return null;
    } catch (e, stackTrace) {
      debugPrint('Event generation error: $e');
      debugPrint('Event generation stack: $stackTrace');
      state = state.copyWith(
        isGenerating: false,
        errorMessage: 'Something went wrong. Please try again.',
      );
      return null;
    }
  }

  /// Saves the recipes, the plan and its meals, removes the meals it
  /// replaces, and makes a shopping list from the AI's suggestions.
  Future<void> _save(
    GeneratedPlanResult result, {
    required String listName,
    Iterable<String> replaceDayIds = const [],
  }) async {
    // Recipes first (the plan's meals reference them).
    await _recipeDao.insertRecipes(
      result.recipes.map(RecipeMapper.toCompanion).toList(),
    );
    await _mealPlanDao.insertPlan(MealPlanMapper.planToCompanion(result.plan));
    await _mealPlanDao.insertPlanDays(
      result.plan.days.map(MealPlanMapper.dayToCompanion).toList(),
    );
    // Only after the new plan is safely saved, so a failed generation never
    // loses the meals the user already had.
    await _mealPlanDao.removeDays(replaceDayIds);

    if (result.suggestedShoppingItems.isEmpty) return;
    final uuid = const Uuid();
    final listId = uuid.v4();
    final now = DateTime.now();

    await _shoppingListDao.insertList(
      db.ShoppingListsCompanion(
        id: Value(listId),
        name: Value(listName),
        source: const Value('mealPlan'),
        mealPlanId: Value(result.plan.id),
        isActive: const Value(true),
        createdAt: Value(now),
        updatedAt: Value(now),
      ),
    );

    final itemCompanions = result.suggestedShoppingItems
        .map(
          (item) => db.ShoppingListItemsCompanion(
            id: Value(uuid.v4()),
            listId: Value(listId),
            name: Value(item.name),
            category: Value(item.category ?? 'other'),
            quantity: Value(double.tryParse(item.quantity ?? '1') ?? 1),
            unitType: Value(item.unit ?? 'count'),
            addedAt: Value(now),
            updatedAt: Value(now),
          ),
        )
        .toList();
    await _shoppingListDao.insertItems(itemCompanions);
  }

  /// Builds the preference summary the AI plans from: family profile,
  /// pantry, recent meals and feedback, plus what the user typed and meals
  /// to [avoid].
  Future<Map<String, dynamic>> _buildSummary({
    String userPrompt = '',
    List<String> avoid = const [],
  }) async {
    final dbProfile = await _familyProfileDao.getProfile();
    final profile = dbProfile != null
        ? _profileFromDb(dbProfile)
        : FamilyProfile(id: 'default');

    final pantryItems = await _pantryDao.getAllItems();
    final domainPantryItems = pantryItems
        .map(
          (item) => PantryItem(
            id: item.id,
            name: item.name,
            category: _parsePantryCategory(item.category),
            quantity: item.quantity,
            unitType: item.unitType,
            expiresAt: item.expiresAt,
            isStaple: item.isStaple,
            reorderThreshold: item.reorderThreshold.toDouble(),
            createdAt: item.createdAt,
          ),
        )
        .toList();

    final recentMeals = await _mealPlanDao.getRecentMeals();
    final domainRecentMeals = recentMeals.map(MealPlanMapper.dayFromDb).toList();

    // Feedback-cuisine pairs for auto-adjusting cuisine affinities.
    final allFeedback = await _feedbackDao.getAllFeedback();
    final feedbackWithCuisine = <FeedbackCuisine>[];
    for (final fb in allFeedback) {
      final recipe = await _recipeDao.getRecipeById(fb.recipeId);
      if (recipe != null && recipe.cuisine.isNotEmpty) {
        feedbackWithCuisine.add(
          FeedbackCuisine(feedback: fb.feedback, cuisine: recipe.cuisine),
        );
      }
    }

    final summary = _summaryBuilder.build(
      profile: profile,
      pantryItems: domainPantryItems,
      recentMeals: domainRecentMeals,
      feedbackWithCuisine: feedbackWithCuisine,
    );

    if (userPrompt.trim().isNotEmpty) {
      summary['user_request'] = userPrompt.trim();
    }
    if (avoid.isNotEmpty) {
      final existing = summary['recent_suggestions'] as List? ?? [];
      summary['recent_suggestions'] = [...existing, ...avoid];
    }
    return summary;
  }

  /// Regenerate only specific meals of an existing plan.
  ///
  /// [plan] — the existing plan to update.
  /// [daysToReplace] — the MealPlanDay entries to regenerate.
  /// [keptMealNames] — names of meals the user is keeping (so the AI avoids them).
  Future<bool> regeneratePartial({
    required MealPlan plan,
    required List<db.MealPlanDay> daysToReplace,
    required List<String> keptMealNames,
  }) async {
    if (daysToReplace.isEmpty) return true;

    state = state.copyWith(isGenerating: true, errorMessage: null);

    try {
      final event = plan.event;
      if (event != null) {
        await _regenerateEventDishes(plan, event, daysToReplace, keptMealNames);
      } else {
        // One request per meal type, so each day keeps its brunch or dinner.
        final byType = <String, List<db.MealPlanDay>>{};
        for (final day in daysToReplace) {
          (byType[day.mealType] ??= []).add(day);
        }
        final chosen = [...keptMealNames];
        for (final entry in byType.entries) {
          final days = entry.value..sort((a, b) => a.date.compareTo(b.date));
          final summary = await _buildSummary(avoid: chosen);
          final result = await _aiRepo.generatePlan(
            numDays: days.length,
            dayLabels: days
                .map((d) => DateFormat('EEEE').format(d.date))
                .toList(),
            preferenceSummary: summary,
            mealType: entry.key,
          );
          _onQuota?.call(result.quota);
          await _replaceRecipes(days, result.recipes);
          chosen.addAll(result.recipes.map((r) => r.name));
        }
      }

      state = state.copyWith(isGenerating: false, planId: plan.id);
      return true;
    } on AiPlanException catch (e) {
      state = state.copyWith(isGenerating: false, errorMessage: e.message);
      return false;
    } catch (e, stackTrace) {
      debugPrint('PlanGeneration partial error: $e');
      debugPrint('PlanGeneration partial stack: $stackTrace');
      state = state.copyWith(
        isGenerating: false,
        errorMessage: 'Something went wrong. Please try again.',
      );
      return false;
    }
  }

  /// New dishes for the unchecked courses of an event. The AI sees the kept
  /// dishes so the new ones fit the menu, and returns a prep timeline for the
  /// whole menu, which replaces the old one.
  Future<void> _regenerateEventDishes(
    MealPlan plan,
    EventDetails event,
    List<db.MealPlanDay> daysToReplace,
    List<String> keptMealNames,
  ) async {
    final counts = <String, int>{};
    for (final day in daysToReplace) {
      counts[day.mealType] = (counts[day.mealType] ?? 0) + 1;
    }
    final courses = [
      for (final course in MealTypes.courses)
        if (counts[course] != null) EventCourse(course, counts[course]!),
    ];
    final kept = keptMealNames.join(', ');
    final request = EventDetails(
      occasion: event.occasion,
      theme: event.theme,
      adults: event.adults,
      kids: event.kids,
      courses: courses,
      budget: event.budget,
      makeAhead: event.makeAhead,
      kidFriendly: event.kidFriendly,
      notes: [
        event.notes,
        if (kept.isNotEmpty)
          'Already on the menu (keep these, do not repeat them, make the new '
              'dishes go with them, and include them in the prep timeline): '
              '$kept',
      ].where((s) => s.isNotEmpty).join('\n'),
    );

    final result = await _aiRepo.generateEvent(
      details: request,
      date: plan.startDate,
      preferenceSummary: await _buildSummary(),
    );
    _onQuota?.call(result.quota);

    // Match new dishes to the replaced ones course by course.
    final newDays = List.of(result.plan.days);
    final recipesById = {for (final r in result.recipes) r.id: r};
    final notes = Map.of(event.makeAheadNotes)
      ..removeWhere((id, _) => daysToReplace.any((d) => d.recipeId == id));
    final newEvent = result.plan.event;
    await _recipeDao.insertRecipes(
      result.recipes.map(RecipeMapper.toCompanion).toList(),
    );
    for (final old in daysToReplace) {
      final i = newDays.indexWhere((d) => d.mealType == old.mealType);
      if (i < 0) continue;
      final fresh = newDays.removeAt(i);
      await _mealPlanDao.updateDayRecipe(
        old.id,
        fresh.recipeId,
        recipesById[fresh.recipeId]?.name ?? fresh.recipeName,
      );
      final note = newEvent?.makeAheadNotes[fresh.recipeId];
      if (note != null) notes[fresh.recipeId] = note;
    }
    await _mealPlanDao.updatePlanDetails(
      plan.id,
      event
          .copyWith(
            prepTimeline: newEvent?.prepTimeline.isNotEmpty == true
                ? newEvent!.prepTimeline
                : event.prepTimeline,
            makeAheadNotes: notes,
          )
          .toJsonString(),
    );
  }

  /// Saves [recipes] and puts them on [days], in order.
  Future<void> _replaceRecipes(
    List<db.MealPlanDay> days,
    List<Recipe> recipes,
  ) async {
    await _recipeDao.insertRecipes(
      recipes.map(RecipeMapper.toCompanion).toList(),
    );
    for (var i = 0; i < days.length && i < recipes.length; i++) {
      await _mealPlanDao.updateDayRecipe(
        days[i].id,
        recipes[i].id,
        recipes[i].name,
      );
    }
  }

  DateTime _nextMonday(DateTime from) {
    final daysUntilMonday = (DateTime.monday - from.weekday + 7) % 7;
    if (daysUntilMonday == 0) return from;
    return DateTime(from.year, from.month, from.day + daysUntilMonday);
  }

  FamilyProfile _profileFromDb(db.FamilyProfile row) {
    final parsedRestrictions = _parseDietaryRestrictions(
      row.dietaryRestrictionsJson,
    );
    return FamilyProfile(
      id: row.id,
      adults: row.adults,
      kids: row.kids,
      dietaryRestrictions: parsedRestrictions.enumRestrictions,
      customDietaryRestrictions: parsedRestrictions.customRestrictions,
      skillLevel:
          SkillLevel.values
              .where((s) => s.name == row.skillLevel)
              .firstOrNull ??
          SkillLevel.comfortable,
      spiceTolerance:
          SpiceTolerance.values
              .where((s) => s.name == row.spiceTolerance)
              .firstOrNull ??
          SpiceTolerance.medium,
      varietyPreference:
          VarietyPreference.values
              .where((v) => v.name == row.varietyPreference)
              .firstOrNull ??
          VarietyPreference.mixed,
      dislikedIngredients: _parseJsonList(row.dislikedIngredientsJson),
    );
  }

  ({List<DietaryRestriction> enumRestrictions, List<String> customRestrictions})
  _parseDietaryRestrictions(String json) {
    try {
      final list = jsonDecode(json) as List<dynamic>;
      final enumRestrictions = <DietaryRestriction>[];
      final customRestrictions = <String>[];
      for (final item in list) {
        final name = item.toString();
        final dr = DietaryRestriction.values
            .where((d) => d.name == name)
            .firstOrNull;
        if (dr != null) {
          enumRestrictions.add(dr);
        } else {
          customRestrictions.add(name);
        }
      }
      return (
        enumRestrictions: enumRestrictions,
        customRestrictions: customRestrictions,
      );
    } catch (_) {
      return (
        enumRestrictions: <DietaryRestriction>[],
        customRestrictions: <String>[],
      );
    }
  }

  List<String> _parseJsonList(String json) {
    try {
      return (jsonDecode(json) as List<dynamic>)
          .map((e) => e.toString())
          .toList();
    } catch (_) {
      return [];
    }
  }

  // Simple category string passthrough — PantryItem uses ProductCategory enum
  // but the DB stores a plain string. We just pass it through.
  ProductCategory _parsePantryCategory(String category) {
    return ProductCategory.values.firstWhere(
      (c) => c.name == category,
      orElse: () => ProductCategory.other,
    );
  }
}

/// Provider for plan generation state.
final planGenerationStateProvider =
    StateNotifierProvider<PlanGenerationNotifier, PlanGenerationState>((ref) {
      return PlanGenerationNotifier(
        aiRepo: ref.watch(aiPlanRepositoryProvider),
        summaryBuilder: ref.watch(preferenceSummaryBuilderProvider),
        mealPlanDao: ref.watch(mealPlanDaoProvider),
        preferencesDao: ref.watch(preferencesDaoProvider),
        recipeDao: ref.watch(recipeDaoProvider),
        shoppingListDao: ref.watch(shoppingListDaoProvider),
        familyProfileDao: ref.watch(familyProfileDaoProvider),
        pantryDao: ref.watch(pantryDaoProvider),
        feedbackDao: ref.watch(feedbackDaoProvider),
        onQuota: (quota) => ref.read(planQuotaProvider.notifier).update(quota),
      );
    });
