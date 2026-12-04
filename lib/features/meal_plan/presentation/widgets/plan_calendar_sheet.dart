import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/database/app_database.dart' as db;
import '../../../../core/theme/app_colors.dart';
import '../../domain/models/meal_types.dart';
import '../../domain/plan_clashes.dart';
import '../providers/meal_plan_providers.dart';

/// Color of a meal type's dot on the plan calendar.
Color mealTypeColor(String type) => switch (type) {
  'breakfast' || 'brunch' => AppColors.sage,
  'lunch' => const Color(0xFF4A90E2),
  'dinner' => AppColors.coral,
  _ => const Color(0xFFE08A2E), // event courses, snacks, desserts
};

/// Opens the plan calendar and returns the chosen first day, or null.
///
/// Planned meals show as dots; tapping a day selects it and lists what's
/// planned then. The [numDays] the new plan would cover are shaded, and days
/// where it would double up on a meal ([mealTypes], or any meal for an
/// event) are flagged.
Future<DateTime?> showPlanCalendar(
  BuildContext context, {
  required DateTime initial,
  required int numDays,
  Set<String> mealTypes = const {},
  bool isEvent = false,
  String title = 'First day of the plan',
}) {
  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => PlanCalendarSheet(
      initial: initial,
      numDays: numDays,
      mealTypes: mealTypes,
      isEvent: isEvent,
      title: title,
    ),
  );
}

class PlanCalendarSheet extends ConsumerStatefulWidget {
  final DateTime initial;
  final int numDays;
  final Set<String> mealTypes;
  final bool isEvent;
  final String title;

  /// Today; tests pass a fixed day.
  final DateTime? today;

  const PlanCalendarSheet({
    super.key,
    required this.initial,
    required this.numDays,
    this.mealTypes = const {},
    this.isEvent = false,
    this.title = 'First day of the plan',
    this.today,
  });

  @override
  ConsumerState<PlanCalendarSheet> createState() => _PlanCalendarSheetState();
}

class _PlanCalendarSheetState extends ConsumerState<PlanCalendarSheet> {
  late final DateTime _today = _dateOnly(widget.today ?? DateTime.now());
  late final DateTime _last = DateTime(
    _today.year + 1,
    _today.month,
    _today.day,
  );
  late DateTime _selected = _dateOnly(
    widget.initial.isBefore(_today) ? _today : widget.initial,
  );
  late DateTime _month = DateTime(_selected.year, _selected.month);

  static DateTime _dateOnly(DateTime t) => DateTime(t.year, t.month, t.day);

  DateTime _day(DateTime d, int offset) =>
      DateTime(d.year, d.month, d.day + offset);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meals = ref.watch(allPlannedMealsProvider).valueOrNull ?? const [];
    final plans = ref.watch(allPlansByIdProvider).valueOrNull ?? const {};

    final byDay = <DateTime, List<db.MealPlanDay>>{};
    for (final m in meals) {
      (byDay[_dateOnly(m.date)] ??= []).add(m);
    }
    for (final list in byDay.values) {
      list.sort(
        (a, b) =>
            MealTypes.order(a.mealType).compareTo(MealTypes.order(b.mealType)),
      );
    }

    final clashes = planClashes(
      existing: meals,
      start: _selected,
      numDays: widget.numDays,
      mealTypes: widget.mealTypes,
      isEvent: widget.isEvent,
    );
    final clashDays = clashes.map((m) => _dateOnly(m.date)).toSet();
    final lastDay = _day(_selected, widget.numDays - 1);
    final fmt = DateFormat('EEE, MMM d');

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            _monthHeader(theme),
            _weekdayRow(theme),
            _grid(theme, byDay, clashDays, lastDay),
            const SizedBox(height: 8),
            _legend(theme),
            const Divider(height: 24),
            _dayDetails(theme, byDay[_selected] ?? const [], plans),
            const SizedBox(height: 12),
            if (clashes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.isEvent
                            ? 'Meals are already planned that day. You can '
                                  'replace them or keep both.'
                            : '${clashDays.length} '
                                  '${clashDays.length == 1 ? 'day already has' : 'days already have'} '
                                  'these meals planned. You can replace them '
                                  'or keep both.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(_selected),
                child: Text(
                  widget.numDays == 1
                      ? 'Choose ${fmt.format(_selected)}'
                      : 'Plan ${fmt.format(_selected)} – ${fmt.format(lastDay)}',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _monthHeader(ThemeData theme) {
    final first = DateTime(_today.year, _today.month);
    final last = DateTime(_last.year, _last.month);
    final canBack = _month.isAfter(first);
    final canForward = _month.isBefore(last);
    return Row(
      children: [
        Expanded(
          child: Text(
            DateFormat('MMMM y').format(_month),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Previous month',
          onPressed: canBack
              ? () => setState(
                  () => _month = DateTime(_month.year, _month.month - 1),
                )
              : null,
          icon: const Icon(Icons.chevron_left),
        ),
        IconButton(
          tooltip: 'Next month',
          onPressed: canForward
              ? () => setState(
                  () => _month = DateTime(_month.year, _month.month + 1),
                )
              : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  Widget _weekdayRow(ThemeData theme) {
    // Sunday first; Jan 4 2026 is a Sunday.
    return Row(
      children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Center(
              child: Text(
                DateFormat('EEEEE').format(DateTime(2026, 1, 4 + i)),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _grid(
    ThemeData theme,
    Map<DateTime, List<db.MealPlanDay>> byDay,
    Set<DateTime> clashDays,
    DateTime lastDay,
  ) {
    final leading = DateTime(_month.year, _month.month).weekday % 7;
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final cells = leading + daysInMonth;
    final rows = (cells / 7).ceil();

    return Column(
      children: [
        for (var r = 0; r < rows; r++)
          Row(
            children: [
              for (var c = 0; c < 7; c++)
                Expanded(
                  child: _cell(
                    theme,
                    r * 7 + c - leading + 1,
                    daysInMonth,
                    byDay,
                    clashDays,
                    lastDay,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _cell(
    ThemeData theme,
    int dayNumber,
    int daysInMonth,
    Map<DateTime, List<db.MealPlanDay>> byDay,
    Set<DateTime> clashDays,
    DateTime lastDay,
  ) {
    if (dayNumber < 1 || dayNumber > daysInMonth) {
      return const SizedBox(height: 48);
    }
    final date = DateTime(_month.year, _month.month, dayNumber);
    final enabled = !date.isBefore(_today) && !date.isAfter(_last);
    final isStart = date == _selected;
    final inRange = !date.isBefore(_selected) && !date.isAfter(lastDay);
    final clash = inRange && clashDays.contains(date);
    final meals = byDay[date] ?? const [];
    final isToday = date == _today;

    final label = DateFormat('EEEE, MMMM d').format(date);
    final planned = meals.isEmpty
        ? 'nothing planned'
        : '${meals.length} planned';

    return Semantics(
      button: true,
      selected: isStart,
      label: '$label, $planned',
      excludeSemantics: true,
      child: InkWell(
        onTap: enabled ? () => setState(() => _selected = date) : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 48,
          margin: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            color: isStart
                ? AppColors.coral
                : inRange
                ? AppColors.coral.withValues(alpha: 0.15)
                : null,
            borderRadius: BorderRadius.circular(10),
            border: clash
                ? Border.all(color: AppColors.warning, width: 2)
                : isToday && !isStart
                ? Border.all(color: theme.colorScheme.outline)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '$dayNumber',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: isStart || isToday
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: !enabled
                      ? theme.colorScheme.onSurface.withValues(alpha: 0.3)
                      : isStart
                      ? Colors.white
                      : theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              SizedBox(
                height: 6,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final m in meals.take(3))
                      Container(
                        width: 5,
                        height: 5,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isStart
                              ? Colors.white
                              : mealTypeColor(
                                  m.mealType,
                                ).withValues(alpha: enabled ? 1 : 0.4),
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

  Widget _legend(ThemeData theme) {
    Widget item(Color color, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(text, style: theme.textTheme.labelSmall),
      ],
    );
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        item(mealTypeColor('breakfast'), 'Breakfast/brunch'),
        item(mealTypeColor('lunch'), 'Lunch'),
        item(mealTypeColor('dinner'), 'Dinner'),
        item(mealTypeColor('main'), 'Event & other'),
      ],
    );
  }

  Widget _dayDetails(
    ThemeData theme,
    List<db.MealPlanDay> meals,
    Map<String, db.MealPlan> plans,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          DateFormat('EEEE, MMMM d').format(_selected),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        if (meals.isEmpty)
          Text(
            'Nothing planned yet',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          for (final m in meals)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: mealTypeColor(m.mealType),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        '${MealTypes.label(m.mealType)} — '
                            '${m.recipeName ?? 'Planned meal'}',
                        if (plans[m.planId]?.title case final t?) '($t)',
                        if (m.isCooked) '· cooked',
                      ].join(' '),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        decoration: m.isCooked
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
