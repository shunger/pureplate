import 'package:drift/drift.dart';

/// MealPlans table — generated meal plans spanning multiple days.
/// From MealPlannerAI.
class MealPlans extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get startDate => dateTime()();
  DateTimeColumn get endDate => dateTime()();

  // Plan type: 'quick', 'chat', 'inventory', 'weekend', 'event'.
  TextColumn get planType => text().withDefault(const Constant('quick'))();

  /// An event's name ("Emma's birthday"); null for ordinary plans.
  TextColumn get title => text().nullable()();

  /// An event's guests, options and prep timeline, as JSON.
  TextColumn get detailsJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
