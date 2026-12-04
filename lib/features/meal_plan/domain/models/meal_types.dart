/// Meal types a plan can hold and event courses, with their labels and the
/// order they're eaten in.
class MealTypes {
  MealTypes._();

  /// Meals a weekend plan can include, in the order a day runs.
  static const weekendChoices = ['breakfast', 'brunch', 'lunch', 'dinner'];

  /// Event courses, in serving order (matches the server's list).
  static const courses = [
    'appetizer',
    'salad',
    'main',
    'side',
    'dessert',
    'drink',
  ];

  static const _order = {
    'breakfast': 0,
    'brunch': 1,
    'lunch': 2,
    'snack': 3,
    'appetizer': 4,
    'salad': 5,
    'dinner': 6,
    'main': 6,
    'side': 7,
    'dessert': 8,
    'drink': 9,
  };

  /// Sort key: breakfast before lunch before dinner (and event courses in
  /// serving order around dinner time).
  static int order(String type) => _order[type] ?? 6;

  static String label(String type) => switch (type) {
    'breakfast' => 'Breakfast',
    'brunch' => 'Brunch',
    'lunch' => 'Lunch',
    'dinner' => 'Dinner',
    'snack' => 'Snack',
    'dessert' => 'Dessert',
    'appetizer' => 'Appetizer',
    'salad' => 'Salad',
    'main' => 'Main',
    'side' => 'Side',
    'drink' => 'Drink',
    '' => 'Meal',
    _ => type[0].toUpperCase() + type.substring(1),
  };

  /// Plural course heading for the event screen ("Appetizers").
  static String courseLabel(String course) => switch (course) {
    'appetizer' => 'Appetizers',
    'salad' => 'Salads',
    'main' => 'Main dishes',
    'side' => 'Sides',
    'dessert' => 'Desserts',
    'drink' => 'Drinks',
    _ => label(course),
  };
}
