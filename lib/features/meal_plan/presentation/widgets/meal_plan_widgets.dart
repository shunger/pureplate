import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/models/meal_plan.dart';

/// Header showing plan date range and completion progress.
class PlanSummaryHeader extends StatelessWidget {
  final MealPlan plan;
  final VoidCallback? onDateTap;
  final VoidCallback? onRetry;
  final String? retryLabel;

  const PlanSummaryHeader({
    super.key,
    required this.plan,
    this.onDateTap,
    this.onRetry,
    this.retryLabel,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dateFormat = DateFormat('MMM d');
    final event = plan.event;
    final range = event != null || plan.startDate == plan.endDate
        ? DateFormat('EEE, MMM d').format(plan.startDate)
        : '${dateFormat.format(plan.startDate)} - ${dateFormat.format(plan.endDate)}';
    final percent = (plan.completionPercent * 100).round();
    final title = switch (plan.planType) {
      PlanType.event => plan.title ?? 'Event',
      PlanType.weekend => 'Weekend',
      _ => null,
    };
    final guests = event == null
        ? null
        : [
            '${event.guests} guest${event.guests == 1 ? '' : 's'}',
            if (event.theme.isNotEmpty) event.theme,
          ].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null) ...[
                Row(
                  children: [
                    Icon(
                      event != null
                          ? Icons.celebration_outlined
                          : Icons.weekend_outlined,
                      size: 20,
                      color: AppColors.coral,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (guests != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 28, top: 2),
                    child: Text(
                      guests,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
              ],
              Row(
                children: [
                  // Shrinks (with an ellipsis) rather than overflowing when a
                  // long range and large text don't fit beside "% done".
                  Flexible(
                    child: InkWell(
                      onTap: onDateTap,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 4,
                          horizontal: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.calendar_month,
                              color: AppColors.coral,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                range,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (onDateTap != null) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.edit_calendar,
                                size: 16,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$percent% done',
                    style: TextStyle(
                      color: percent == 100
                          ? AppColors.success
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: plan.completionPercent,
                        backgroundColor: Theme.of(context).colorScheme.outline,
                        color: AppColors.sage,
                        minHeight: 6,
                      ),
                    ),
                  ),
                  if (retryLabel != null) ...[
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(retryLabel!),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.coral,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ],
              ),
              if (event != null && event.prepTimeline.isNotEmpty)
                Theme(
                  data: theme.copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 4),
                    leading: const Icon(
                      Icons.checklist,
                      color: AppColors.sage,
                      size: 20,
                    ),
                    title: Text(
                      'Prep timeline',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    children: [
                      for (final step in event.prepTimeline)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('•  '),
                              Expanded(
                                child: Text(
                                  step,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A card representing a single day in the meal plan.
class MealPlanDayCard extends StatelessWidget {
  final MealPlanDay day;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onApprovalToggle;
  final bool isApproved;
  final bool isCooked;

  /// "Brunch", "Main"…, shown above the recipe when a day has several meals.
  final String? mealTypeLabel;

  /// A short note under the recipe (an event dish's make-ahead tip).
  final String? note;

  /// False for event dishes, which all share the event's date.
  final bool showDate;

  const MealPlanDayCard({
    super.key,
    required this.day,
    this.onTap,
    this.onApprovalToggle,
    this.isApproved = false,
    this.isCooked = false,
    this.mealTypeLabel,
    this.note,
    this.showDate = true,
  });

  @override
  Widget build(BuildContext context) {
    final dayFormat = DateFormat('EEE, MMM d');
    final isToday = _isToday(day.date);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      child: Card(
        color: isCooked
            ? AppColors.sage.withValues(alpha: 0.12)
            : isApproved
            ? AppColors.sage.withValues(alpha: 0.08)
            : isToday
            ? AppColors.coral.withValues(alpha: 0.05)
            : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: isCooked
              ? const BorderSide(color: AppColors.sage, width: 1.5)
              : isApproved
              ? const BorderSide(color: AppColors.sage, width: 1.5)
              : isToday
              ? const BorderSide(color: AppColors.coral, width: 1.5)
              : BorderSide.none,
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                // Date column
                if (showDate) ...[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dayFormat.format(day.date),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isCooked
                              ? Theme.of(context).colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.5)
                              : isToday
                              ? AppColors.coral
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (isToday && !isCooked)
                        const Text(
                          'Today',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.coral,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                ],
                // Recipe name
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (mealTypeLabel != null)
                        Text(
                          mealTypeLabel!,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            color: AppColors.coral,
                          ),
                        ),
                      Text(
                        day.recipeName,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: isCooked
                              ? Theme.of(
                                  context,
                                ).colorScheme.onSurface.withValues(alpha: 0.45)
                              : Theme.of(context).colorScheme.onSurface,
                          decoration: isCooked
                              ? TextDecoration.lineThrough
                              : null,
                          decorationColor: isCooked
                              ? Theme.of(
                                  context,
                                ).colorScheme.onSurface.withValues(alpha: 0.3)
                              : null,
                        ),
                      ),
                      if (note != null && note!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            note!,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // Cooked check or approval checkbox
                if (isCooked)
                  const Icon(
                    Icons.check_circle,
                    color: AppColors.sage,
                    size: 28,
                  )
                else
                  Checkbox(
                    value: isApproved,
                    onChanged: onApprovalToggle != null
                        ? (v) => onApprovalToggle!(v ?? false)
                        : null,
                    activeColor: AppColors.sage,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                // Navigate chevron
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _isToday(DateTime date) {
    final now = DateTime.now();
    return date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
  }
}
