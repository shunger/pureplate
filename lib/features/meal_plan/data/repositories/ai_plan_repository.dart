import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:intl/intl.dart';

import '../../domain/models/ai_quota.dart';
import '../../domain/models/event_details.dart';
import '../../domain/models/meal_plan.dart';
import '../../../recipes/domain/models/recipe.dart';
import '../../../recipes/domain/models/ingredient.dart';
import '../../../recipes/domain/models/instruction_step.dart';
import '../../../recipes/domain/models/nutrition_info.dart';

/// Repository that calls the Cloud Function to generate AI meal plans.
///
/// The Cloud Function handles:
/// - Security (auth, rate limit, quota, blocklist, kill switch)
/// - Prompt construction from preference summary
/// - AWS Bedrock / vLLM invocation
/// - Response validation
///
/// This repository only handles serialization and local persistence.
class AiPlanRepository {
  final FirebaseFunctions _functions;
  final Uuid _uuid = const Uuid();

  AiPlanRepository(this._functions);

  /// A 12-recipe weekend or event menu takes the AI about two minutes; the
  /// default 60 s would give up while the server is still working.
  static const callTimeout = Duration(seconds: 300);

  HttpsCallable get _callable => _functions.httpsCallable(
    'generatePlan',
    options: HttpsCallableOptions(timeout: callTimeout),
  );

  /// Generate a meal plan for [numDays] days.
  ///
  /// [preferenceSummary] is the JSON blob from PreferenceSummaryBuilder.
  /// [dayLabels] are the day names ("Monday", "Tuesday", ...).
  /// [mealTypes] asks for several meals a day (a weekend plan), each day
  /// getting one recipe per type; otherwise each day gets one [mealType].
  ///
  /// Returns a [GeneratedPlanResult] with the meal plan and recipes.
  /// Throws [AiPlanException] on failure.
  Future<GeneratedPlanResult> generatePlan({
    required int numDays,
    required List<String> dayLabels,
    required Map<String, dynamic> preferenceSummary,
    String mealType = 'dinner',
    List<String>? mealTypes,
    PlanType planType = PlanType.quick,
    DateTime? startDate,
  }) async {
    final multi = mealTypes != null && mealTypes.isNotEmpty;
    final data = await _call({
      'feature': multi ? 'weekend_plan' : 'quick_plan',
      'days': numDays,
      'dayLabels': dayLabels,
      'mealType': multi ? mealTypes.first : mealType,
      if (multi) 'mealTypes': mealTypes,
      'preferenceSummary': preferenceSummary,
    });
    try {
      return _parseResponse(data, numDays, startDate, mealType, planType);
    } catch (e, stackTrace) {
      throw _parseFailure(e, stackTrace);
    }
  }

  /// Plan one menu for an event on [date].
  Future<GeneratedPlanResult> generateEvent({
    required EventDetails details,
    required DateTime date,
    required Map<String, dynamic> preferenceSummary,
  }) async {
    final data = await _call({
      'feature': 'event',
      'mode': 'event',
      'event': details.toRequest(DateFormat('EEEE, MMMM d').format(date)),
      'preferenceSummary': preferenceSummary,
    });
    try {
      return _parseEvent(data, details, date);
    } catch (e, stackTrace) {
      throw _parseFailure(e, stackTrace);
    }
  }

  Future<Map<String, dynamic>> _call(Map<String, dynamic> request) async {
    try {
      final result = await _callable.call(request);
      return _deepCast(result.data);
    } on FirebaseFunctionsException catch (e) {
      throw AiPlanException(
        _userFriendlyMessage(e.code, e.message),
        code: e.code,
      );
    } catch (e, stackTrace) {
      throw _parseFailure(e, stackTrace);
    }
  }

  AiPlanException _parseFailure(Object e, StackTrace stackTrace) {
    debugPrint('AiPlanRepository error: $e');
    debugPrint('AiPlanRepository stack: $stackTrace');
    return const AiPlanException(
      'Something went wrong generating your plan. Try again?',
      code: 'unknown',
    );
  }

  GeneratedPlanResult _parseResponse(
    Map<String, dynamic> data,
    int numDays,
    DateTime? requestedStart,
    String mealType,
    PlanType planType,
  ) {
    final planData = data['plan'] as Map<String, dynamic>;
    final daysData = planData['days'] as List<dynamic>;

    final planId = _uuid.v4();
    final now = DateTime.now();
    final start = requestedStart ?? _nextMonday(now);
    final startDate = DateTime(start.year, start.month, start.day);

    final recipes = <Recipe>[];
    final planDays = <MealPlanDay>[];

    for (var i = 0; i < daysData.length; i++) {
      final dayMap = daysData[i] as Map<String, dynamic>;
      // A weekend plan has several meals a day; a weekday plan has one.
      final meals = dayMap['meals'] is List
          ? (dayMap['meals'] as List).cast<Map<String, dynamic>>()
          : [dayMap['meal'] as Map<String, dynamic>];
      final date = DateTime(startDate.year, startDate.month, startDate.day + i);

      for (final mealMap in meals) {
        final recipe = _recipe(mealMap, planId, recipes.length, now);
        recipes.add(recipe);
        planDays.add(
          MealPlanDay(
            id: _uuid.v4(),
            planId: planId,
            date: date,
            recipeId: recipe.id,
            recipeName: recipe.name,
            sortOrder: planDays.length,
            mealType: mealMap['meal_type'] as String? ?? mealType,
          ),
        );
      }
    }

    final plan = MealPlan(
      id: planId,
      createdAt: now,
      startDate: startDate,
      endDate: DateTime(
        startDate.year,
        startDate.month,
        startDate.day + numDays - 1,
      ),
      planType: planType,
      days: planDays,
    );

    return GeneratedPlanResult(
      plan: plan,
      recipes: recipes,
      suggestedShoppingItems: _shoppingItems(data),
      quota: AiQuotaStatus.fromJson(data['quota'] as Map<String, dynamic>?),
    );
  }

  GeneratedPlanResult _parseEvent(
    Map<String, dynamic> data,
    EventDetails details,
    DateTime date,
  ) {
    final eventData = data['event'] as Map<String, dynamic>;
    final dishes = (eventData['dishes'] as List).cast<Map<String, dynamic>>();

    final planId = _uuid.v4();
    final now = DateTime.now();
    final day = DateTime(date.year, date.month, date.day);

    final recipes = <Recipe>[];
    final planDays = <MealPlanDay>[];
    final makeAhead = <String, String>{};
    for (final dish in dishes) {
      final recipe = _recipe(dish, planId, recipes.length, now);
      recipes.add(recipe);
      final note = dish['make_ahead'];
      if (note is String && note.trim().isNotEmpty) makeAhead[recipe.id] = note;
      planDays.add(
        MealPlanDay(
          id: _uuid.v4(),
          planId: planId,
          date: day,
          recipeId: recipe.id,
          recipeName: recipe.name,
          sortOrder: planDays.length,
          mealType: dish['course'] as String? ?? 'main',
        ),
      );
    }

    final timeline = [
      for (final s in (eventData['prep_timeline'] as List? ?? const []))
        if (s is String) s,
    ];

    final plan = MealPlan(
      id: planId,
      createdAt: now,
      startDate: day,
      endDate: day,
      planType: PlanType.event,
      days: planDays,
      title: details.occasion,
      detailsJson: details
          .copyWith(prepTimeline: timeline, makeAheadNotes: makeAhead)
          .toJsonString(),
    );

    return GeneratedPlanResult(
      plan: plan,
      recipes: recipes,
      suggestedShoppingItems: _shoppingItems(data),
      quota: AiQuotaStatus.fromJson(data['quota'] as Map<String, dynamic>?),
    );
  }

  Recipe _recipe(
    Map<String, dynamic> mealMap,
    String planId,
    int index,
    DateTime now,
  ) {
    return Recipe(
      id: _uuid.v4(),
      name: mealMap['name'] as String,
      description: mealMap['description'] as String?,
      cuisine: mealMap['cuisine'] as String?,
      prepTimeMinutes: (mealMap['prep_time'] as num?)?.toInt() ?? 0,
      cookTimeMinutes: (mealMap['cook_time'] as num?)?.toInt() ?? 0,
      servings: (mealMap['servings'] as num?)?.toInt() ?? 4,
      ingredients: _parseIngredients(mealMap['ingredients'] as List?),
      instructions: _parseInstructions(mealMap['instructions'] as List?),
      nutrition: mealMap['nutrition'] != null
          ? NutritionInfo.fromJson(mealMap['nutrition'])
          : null,
      source: RecipeSource.aiGenerated,
      aiMetadata: {'plan_id': planId, 'day_index': index},
      createdAt: now,
    );
  }

  /// The AI-suggested shopping list items.
  List<AiShoppingItem> _shoppingItems(Map<String, dynamic> data) {
    final shoppingData = data['shopping_list'] as List<dynamic>?;
    return shoppingData
            ?.cast<Map<String, dynamic>>()
            .map(
              (item) => AiShoppingItem(
                name: item['name'] as String,
                quantity: item['quantity'] as String?,
                unit: item['unit'] as String?,
                category: item['category'] as String?,
              ),
            )
            .toList() ??
        [];
  }

  List<Ingredient> _parseIngredients(List<dynamic>? data) {
    if (data == null) return [];
    return data.cast<Map<String, dynamic>>().map((m) {
      return Ingredient(
        name: m['name'] as String,
        quantity: m['quantity']?.toString(),
        unit: m['unit'] as String?,
        category: m['category'] as String?,
        optional: m['optional'] as bool? ?? false,
      );
    }).toList();
  }

  List<InstructionStep> _parseInstructions(List<dynamic>? data) {
    if (data == null) return [];
    return data.cast<Map<String, dynamic>>().map((m) {
      return InstructionStep(
        stepNumber: m['step_number'] as int? ?? 0,
        instruction: m['instruction'] as String,
        timeMinutes: m['time_minutes'] as int?,
        tip: m['tip'] as String?,
      );
    }).toList();
  }

  /// Recursively converts Firebase response data (which may contain
  /// Map<Object?, Object?> on iOS) to Map<String, dynamic>.
  Map<String, dynamic> _deepCast(dynamic data) {
    if (data is Map) {
      return data.map(
        (key, value) => MapEntry(
          key.toString(),
          value is Map
              ? _deepCast(value)
              : value is List
              ? _deepCastList(value)
              : value,
        ),
      );
    }
    throw ArgumentError('Expected Map, got ${data.runtimeType}');
  }

  List<dynamic> _deepCastList(List<dynamic> list) {
    return list.map((item) {
      if (item is Map) return _deepCast(item);
      if (item is List) return _deepCastList(item);
      return item;
    }).toList();
  }

  DateTime _nextMonday(DateTime from) {
    final daysUntilMonday = (DateTime.monday - from.weekday + 7) % 7;
    if (daysUntilMonday == 0) return from;
    return DateTime(from.year, from.month, from.day + daysUntilMonday);
  }

  String _userFriendlyMessage(String code, String? serverMessage) {
    switch (code) {
      case 'invalid-argument':
        // The server explains what to fix ("A meal plan can be 1 to 14 days…").
        return (serverMessage != null && serverMessage.isNotEmpty)
            ? serverMessage
            : 'Something went wrong generating your plan. Try again?';
      case 'resource-exhausted':
        // The server says why ("Your 14-day free trial has ended…").
        return (serverMessage != null && serverMessage.isNotEmpty)
            ? serverMessage
            : 'Your free trial has ended. Upgrade to Premium to keep using AI meal plans.';
      case 'unavailable':
        return "The meal planner is temporarily unavailable. Try again in a moment.";
      case 'permission-denied':
        return 'Your account has been restricted. Contact support for help.';
      case 'deadline-exceeded':
        return 'The request timed out. Check your connection and try again.';
      default:
        return 'Something went wrong generating your plan. Try again?';
    }
  }
}

/// Result of a plan generation call.
class GeneratedPlanResult {
  final MealPlan plan;
  final List<Recipe> recipes;
  final List<AiShoppingItem> suggestedShoppingItems;

  /// Weekly usage after this call, or null if the backend did not report it.
  final AiQuotaStatus? quota;

  const GeneratedPlanResult({
    required this.plan,
    required this.recipes,
    required this.suggestedShoppingItems,
    this.quota,
  });
}

/// A shopping item suggested by the AI (before pantry deduction).
class AiShoppingItem {
  final String name;
  final String? quantity;
  final String? unit;
  final String? category;

  const AiShoppingItem({
    required this.name,
    this.quantity,
    this.unit,
    this.category,
  });
}

class AiPlanException implements Exception {
  final String message;
  final String code;
  const AiPlanException(this.message, {required this.code});

  @override
  String toString() => message;
}

/// Provider for the AI plan repository.
final aiPlanRepositoryProvider = Provider<AiPlanRepository>((ref) {
  return AiPlanRepository(FirebaseFunctions.instance);
});
