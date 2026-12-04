import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/routing/route_names.dart';
import '../../../../core/providers/database_providers.dart';
import '../../domain/models/meal_types.dart';
import '../../domain/plan_clashes.dart';
import '../providers/plan_generation_providers.dart';
import '../widgets/plan_calendar_sheet.dart';
import '../widgets/plan_clash_dialog.dart';
import '../providers/quota_providers.dart';
import '../widgets/quota_hint.dart';
import 'package:pure_pantry/shared/widgets/home_button.dart';

/// Screen where users configure and trigger AI meal plan generation.
///
/// Flow:
/// 1. Week: number of days (3, 5, or 7) and the first day (today, tomorrow,
///    next Monday or any date on the plan calendar, e.g. a vacation).
///    Weekend: Sat–Sun or Fri–Sun, and which meals (breakfast, brunch,
///    lunch, dinner) each day.
/// 1b. If the plan doubles up on meals already planned, ask whether to
///    replace them or keep both.
/// 2. Pantry context is shown (expiring items highlighted).
/// 3. User taps "Generate" → calls Cloud Function via AiPlanRepository.
/// 4. Progress indicator with fun food facts while waiting.
/// 5. On success → navigate to planner calendar view.
/// The default first day of a new plan: the coming Monday, or today when
/// today is Monday.
DateTime planStartDefault(DateTime today) {
  final daysUntilMonday = (DateTime.monday - today.weekday + 7) % 7;
  return DateTime(today.year, today.month, today.day + daysUntilMonday);
}

/// First day of the next weekend that hasn't started yet: its Saturday, or
/// its Friday [withFriday]. On a Saturday that's today (Sat–Sun) or next
/// Friday (Fri–Sun, since this Friday has passed).
DateTime weekendStart(DateTime today, {required bool withFriday}) {
  final day = DateTime(today.year, today.month, today.day);
  final saturday = DateTime(
    day.year,
    day.month,
    day.day + (DateTime.saturday - day.weekday) % 7,
  );
  if (!withFriday) return saturday;
  final friday = DateTime(saturday.year, saturday.month, saturday.day - 1);
  return friday.isBefore(day)
      ? DateTime(friday.year, friday.month, friday.day + 7)
      : friday;
}

class PlanGenerationScreen extends ConsumerStatefulWidget {
  const PlanGenerationScreen({super.key});

  @override
  ConsumerState<PlanGenerationScreen> createState() =>
      _PlanGenerationScreenState();
}

class _PlanGenerationScreenState extends ConsumerState<PlanGenerationScreen> {
  int _selectedDays = 5;

  /// First day of the plan. Next Monday by default, as before.
  late DateTime _startDate = planStartDefault(_today());

  /// Weekend plan instead of a week of dinners.
  bool _weekend = false;
  bool _withFriday = false;
  final _weekendMeals = <String>{'brunch', 'dinner'};

  /// Weeks after the coming weekend, or null when [_weekendCustom] is used.
  int? _weekendWeeksAhead = 0;
  DateTime? _weekendCustom;

  int get _numDays => _weekend ? (_withFriday ? 3 : 2) : _selectedDays;

  DateTime get _firstDay {
    if (!_weekend) return _startDate;
    if (_weekendWeeksAhead == null && _weekendCustom != null) {
      return _weekendCustom!;
    }
    final start = weekendStart(_today(), withFriday: _withFriday);
    return DateTime(
      start.year,
      start.month,
      start.day + 7 * (_weekendWeeksAhead ?? 0),
    );
  }

  /// Weekend meals in the order a day runs.
  List<String> get _orderedWeekendMeals => [
    for (final m in MealTypes.weekendChoices)
      if (_weekendMeals.contains(m)) m,
  ];

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  final _promptController = TextEditingController();

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final generationState = ref.watch(planGenerationStateProvider);

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(_weekend ? 'Plan Your Weekend' : 'Plan Your Week'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
          tooltip: 'Close',
        ),
        actions: const [HomeButton()],
      ),
      body: generationState.isGenerating
          ? _buildGeneratingView(context)
          : _buildConfigView(context),
    );
  }

  Widget _buildConfigView(BuildContext context) {
    final generationState = ref.watch(planGenerationStateProvider);

    // Scrolls on small phones; on taller ones the button still sits at the
    // bottom (the Spacer fills the leftover height).
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - 40).clamp(0, double.infinity),
          ),
          child: IntrinsicHeight(
            child: _buildConfigColumn(context, generationState),
          ),
        ),
      ),
    );
  }

  Widget _buildConfigColumn(
    BuildContext context,
    PlanGenerationState generationState,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: false,
                label: Text('Week'),
                icon: Icon(Icons.view_week_outlined),
              ),
              ButtonSegment(
                value: true,
                label: Text('Weekend'),
                icon: Icon(Icons.weekend_outlined),
              ),
            ],
            selected: {_weekend},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _weekend = v.first),
          ),
        ),
        const SizedBox(height: 20),

        // Header
        Text(
          _weekend ? 'Which meals?' : 'How many days?',
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _weekend
              ? 'Relaxed weekend meals, each day, planned around your pantry '
                    'and preferences.'
              : 'AI will create a personalized plan based on your pantry, '
                    'preferences, and what needs to be used soon.',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 24),

        if (_weekend) ...[
          _buildWeekendMeals(context),
          const SizedBox(height: 24),
          _buildWeekendDays(context),
        ] else ...[
          _buildDaySelector(context),
          const SizedBox(height: 24),
          // First day
          _buildStartPicker(context),
        ],
        const SizedBox(height: 24),

        // User prompt
        TextField(
          controller: _promptController,
          maxLines: 2,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText:
                'e.g. comfort food, quick weeknight meals, use up the chicken...',
            hintStyle: TextStyle(
              color: Theme.of(
                context,
              ).colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              fontSize: 14,
            ),
            labelText: 'Any requests?',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Pantry context preview
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.kitchen, color: AppColors.sage, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      'AI will prioritize',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _ContextRow(
                  icon: Icons.schedule,
                  color: AppColors.warning,
                  text: '3 items expiring soon',
                ),
                _ContextRow(
                  icon: Icons.inventory_2,
                  color: AppColors.sage,
                  text: '47 pantry items available',
                ),
                _ContextRow(
                  icon: Icons.favorite,
                  color: AppColors.coral,
                  text: 'Your cuisine preferences & feedback',
                ),
              ],
            ),
          ),
        ),

        // Error message
        if (generationState.errorMessage != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.error.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.error_outline,
                  color: AppColors.error,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    generationState.errorMessage!,
                    style: const TextStyle(
                      color: AppColors.error,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        const Spacer(),

        QuotaHint(provider: planQuotaProvider, unit: 'plan'),
        const SizedBox(height: 8),

        // Generate button
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () => _generatePlan(),
            icon: const Icon(Icons.auto_awesome, size: 20),
            label: const Text('Generate My Plan'),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              textStyle: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton.icon(
            onPressed: () => context.push(Routes.eventPlan),
            icon: const Icon(Icons.celebration_outlined, size: 18),
            label: const Text('Planning a party or special occasion?'),
          ),
        ),
        Center(
          child: TextButton(
            onPressed: () => context.push(Routes.chat),
            child: Text(
              'Or chat with AI for a custom plan',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDaySelector(BuildContext context) {
    return Row(
          children: [3, 5, 7].map((days) {
            final isSelected = _selectedDays == days;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  left: days == 3 ? 0 : 6,
                  right: days == 7 ? 0 : 6,
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => setState(() => _selectedDays = days),
                    borderRadius: BorderRadius.circular(14),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.coral
                            : Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected
                              ? AppColors.coral
                              : Theme.of(context).colorScheme.outline,
                          width: isSelected ? 2 : 1,
                        ),
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: AppColors.coral.withValues(
                                    alpha: 0.25,
                                  ),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ]
                            : null,
                      ),
                      child: Column(
                        children: [
                          Text(
                            '$days',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              color: isSelected
                                  ? Colors.white
                                  : Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'days',
                            style: TextStyle(
                              fontSize: 14,
                              color: isSelected
                                  ? Colors.white70
                                  : Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
  }

  /// "Starting" choice: Today, Tomorrow, next Monday, or any date (a
  /// vacation, say), with the dates the plan will cover.
  Widget _buildStartPicker(BuildContext context) {
    final theme = Theme.of(context);
    final today = _today();
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final monday = planStartDefault(today);
    final dayFormat = DateFormat('EEE, MMM d');

    final presets = <(String, DateTime)>[
      ('Today', today),
      ('Tomorrow', tomorrow),
      if (monday != today && monday != tomorrow) ('Next Monday', monday),
    ];
    final isPreset = presets.any((p) => p.$2 == _startDate);
    final lastDay = DateTime(
      _startDate.year,
      _startDate.month,
      _startDate.day + _selectedDays - 1,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Starting',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, date) in presets)
              ChoiceChip(
                label: Text(label),
                selected: _startDate == date,
                onSelected: (_) => setState(() => _startDate = date),
              ),
            ChoiceChip(
              avatar: const Icon(Icons.calendar_month_outlined, size: 18),
              label: Text(
                isPreset ? 'Pick a date' : dayFormat.format(_startDate),
              ),
              selected: !isPreset,
              onSelected: (_) => _pickStartDate(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _selectedDays == 1
              ? dayFormat.format(_startDate)
              : '${dayFormat.format(_startDate)} – ${dayFormat.format(lastDay)}',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Future<void> _pickStartDate() async {
    final mealType = (await ref.read(preferencesDaoProvider).getPreferences())
        .mealType;
    if (!mounted) return;
    final picked = await showPlanCalendar(
      context,
      initial: _startDate,
      numDays: _selectedDays,
      mealTypes: {mealType},
    );
    if (picked == null || !mounted) return;
    setState(() => _startDate = picked);
  }

  /// Breakfast, brunch, lunch and dinner chips for a weekend plan.
  Widget _buildWeekendMeals(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final meal in MealTypes.weekendChoices)
          FilterChip(
            label: Text(MealTypes.label(meal)),
            selected: _weekendMeals.contains(meal),
            onSelected: (on) => setState(() {
              if (on) {
                _weekendMeals.add(meal);
              } else if (_weekendMeals.length > 1) {
                _weekendMeals.remove(meal);
              }
            }),
          ),
      ],
    );
  }

  /// Sat–Sun or Fri–Sun, and which weekend.
  Widget _buildWeekendDays(BuildContext context) {
    final theme = Theme.of(context);
    final dayFormat = DateFormat('EEE, MMM d');
    final first = _firstDay;
    final last = DateTime(first.year, first.month, first.day + _numDays - 1);
    final meals = _orderedWeekendMeals.length * _numDays;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Days',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Sat – Sun'),
              selected: !_withFriday,
              onSelected: (_) => setState(() => _withFriday = false),
            ),
            ChoiceChip(
              label: const Text('Fri – Sun'),
              selected: _withFriday,
              onSelected: (_) => setState(() => _withFriday = true),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'Which weekend',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('This weekend'),
              selected: _weekendWeeksAhead == 0,
              onSelected: (_) => setState(() => _weekendWeeksAhead = 0),
            ),
            ChoiceChip(
              label: const Text('Next weekend'),
              selected: _weekendWeeksAhead == 1,
              onSelected: (_) => setState(() => _weekendWeeksAhead = 1),
            ),
            ChoiceChip(
              avatar: const Icon(Icons.calendar_month_outlined, size: 18),
              label: Text(
                _weekendWeeksAhead == null && _weekendCustom != null
                    ? dayFormat.format(_weekendCustom!)
                    : 'Pick a date',
              ),
              selected: _weekendWeeksAhead == null,
              onSelected: (_) => _pickWeekendDate(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${dayFormat.format(first)} – ${dayFormat.format(last)} · '
          '$meals meal${meals == 1 ? '' : 's'}',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Future<void> _pickWeekendDate() async {
    final picked = await showPlanCalendar(
      context,
      initial: _firstDay,
      numDays: _numDays,
      mealTypes: _weekendMeals,
      title: 'First day of the weekend',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _weekendWeeksAhead = null;
      _weekendCustom = picked;
    });
  }

  Widget _buildGeneratingView(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 64,
              height: 64,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: AppColors.coral,
              ),
            ),
            const SizedBox(height: 32),
            Text(
              _weekend
                  ? 'Creating your weekend plan...'
                  : 'Creating your meal plan...',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Checking your pantry, matching your preferences,\n'
              'and finding the best recipes for you.\n'
              'Bigger plans can take a minute or two.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 14,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _generatePlan() async {
    final first = _firstDay;
    final numDays = _numDays;
    final mealTypes = _weekend
        ? _orderedWeekendMeals
        : [(await ref.read(preferencesDaoProvider).getPreferences()).mealType];

    // Meals the new plan would double up on: ask before generating.
    final dao = ref.read(mealPlanDaoProvider);
    final existing = await dao.getMealsBetween(
      first,
      DateTime(first.year, first.month, first.day + numDays - 1),
    );
    final clashes = planClashes(
      existing: existing,
      start: first,
      numDays: numDays,
      mealTypes: mealTypes.toSet(),
    );
    var replaceIds = const <String>[];
    if (clashes.isNotEmpty) {
      if (!mounted) return;
      final choice = await askAboutClashes(context, clashes);
      if (choice == null) return;
      if (choice == ClashChoice.replace) {
        replaceIds = [for (final c in clashes) c.id];
      }
    }

    final notifier = ref.read(planGenerationStateProvider.notifier);
    final planId = await notifier.generate(
      numDays: numDays,
      userPrompt: _promptController.text,
      startDate: first,
      mealTypes: _weekend ? mealTypes : null,
      replaceDayIds: replaceIds,
    );

    if (planId != null && mounted) {
      context.go(Routes.planner);
    }
  }
}

class _ContextRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;

  const _ContextRow({
    required this.icon,
    required this.color,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
