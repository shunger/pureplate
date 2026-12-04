import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/database/app_database.dart' as db;
import '../../domain/models/meal_types.dart';

enum ClashChoice { replace, keepBoth }

/// Asks what to do with meals the new plan would double up on. Returns null
/// when the user cancels.
Future<ClashChoice?> askAboutClashes(
  BuildContext context,
  List<db.MealPlanDay> clashes,
) {
  final fmt = DateFormat('EEE, MMM d');
  final sorted = List.of(clashes)
    ..sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate != 0
          ? byDate
          : MealTypes.order(a.mealType).compareTo(MealTypes.order(b.mealType));
    });
  const shown = 6;

  return showDialog<ClashChoice>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Already planned'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              sorted.length == 1
                  ? 'This meal is already planned:'
                  : 'These meals are already planned:',
            ),
            const SizedBox(height: 8),
            for (final m in sorted.take(shown))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '${fmt.format(m.date)} · ${MealTypes.label(m.mealType)} — '
                  '${m.recipeName ?? 'Planned meal'}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            if (sorted.length > shown)
              Text('and ${sorted.length - shown} more'),
            const SizedBox(height: 12),
            const Text(
              'Replace them with the new plan, or keep both? They are only '
              'replaced once the new plan is ready.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(ClashChoice.keepBoth),
          child: const Text('Keep both'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(ClashChoice.replace),
          child: const Text('Replace'),
        ),
      ],
    ),
  );
}
