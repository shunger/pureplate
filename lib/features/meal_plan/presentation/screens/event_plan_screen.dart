import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../core/providers/database_providers.dart';
import '../../../../core/routing/route_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/home_button.dart';
import '../../domain/models/event_details.dart';
import '../../domain/models/meal_types.dart';
import '../../domain/plan_clashes.dart';
import '../providers/plan_generation_providers.dart';
import '../providers/quota_providers.dart';
import '../widgets/plan_calendar_sheet.dart';
import '../widgets/plan_clash_dialog.dart';
import '../widgets/quota_hint.dart';

/// Most dishes one event menu can have (the server's limit).
const maxEventDishes = 12;

/// The coming Saturday (today on a Saturday): parties tend to be then.
DateTime eventDateDefault(DateTime today) {
  final day = DateTime(today.year, today.month, today.day);
  return DateTime(
    day.year,
    day.month,
    day.day + (DateTime.saturday - day.weekday) % 7,
  );
}

/// Plan a menu for a party, birthday, holiday meal or other occasion: the
/// guests, the courses and how many dishes of each, a theme, budget,
/// make-ahead and kid-friendly options, and notes about guests' needs.
class EventPlanScreen extends ConsumerStatefulWidget {
  const EventPlanScreen({super.key});

  @override
  ConsumerState<EventPlanScreen> createState() => _EventPlanScreenState();
}

class _EventPlanScreenState extends ConsumerState<EventPlanScreen> {
  final _occasion = TextEditingController();
  final _theme = TextEditingController();
  final _notes = TextEditingController();

  late DateTime _date = eventDateDefault(DateTime.now());
  int _adults = 6;
  int _kids = 0;

  /// Dishes per course; a course that's missing isn't on the menu.
  final _courses = <String, int>{
    'appetizer': 1,
    'main': 1,
    'side': 2,
    'dessert': 1,
  };
  String _budget = 'moderate';
  bool _makeAhead = false;
  bool _kidFriendly = false;
  bool _showOccasionError = false;

  static const _occasionIdeas = [
    'Birthday party',
    'Holiday dinner',
    'Game day',
    'Dinner party',
    'Potluck',
    'Brunch with friends',
  ];

  int get _dishCount => _courses.values.fold(0, (a, b) => a + b);

  @override
  void dispose() {
    _occasion.dispose();
    _theme.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final generating = ref.watch(planGenerationStateProvider).isGenerating;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Plan an Event'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
          tooltip: 'Close',
        ),
        actions: const [HomeButton()],
      ),
      body: generating ? _buildGenerating(context) : _buildForm(context),
    );
  }

  Widget _section(BuildContext context, String title, [String? subtitle]) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (subtitle != null)
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final theme = Theme.of(context);
    final error = ref.watch(planGenerationStateProvider).errorMessage;
    final tooMany = _dishCount > maxEventDishes;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'A menu for your occasion',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Dishes that go together, sized for your guests, with a shopping '
            'list and a prep timeline.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),

          _section(context, "What's the occasion?"),
          TextField(
            controller: _occasion,
            textCapitalization: TextCapitalization.sentences,
            maxLength: 80,
            onChanged: (_) {
              if (_showOccasionError) {
                setState(() => _showOccasionError = false);
              }
            },
            decoration: InputDecoration(
              hintText: "e.g. Emma's 7th birthday",
              counterText: '',
              errorText: _showOccasionError ? 'Name the occasion' : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final idea in _occasionIdeas)
                ActionChip(
                  label: Text(idea),
                  onPressed: () => setState(() {
                    _occasion.text = idea;
                    _showOccasionError = false;
                  }),
                ),
            ],
          ),

          _section(context, 'When?'),
          OutlinedButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.calendar_month_outlined),
            label: Text(DateFormat('EEEE, MMMM d').format(_date)),
          ),

          _section(context, 'Guests', 'Including your household'),
          _Stepper(
            label: 'Adults',
            value: _adults,
            min: 0,
            max: 100,
            onChanged: (v) => setState(() => _adults = v),
          ),
          _Stepper(
            label: 'Kids',
            value: _kids,
            min: 0,
            max: 100,
            onChanged: (v) => setState(() {
              if (_kids == 0 && v > 0) _kidFriendly = true;
              _kids = v;
            }),
          ),

          _section(
            context,
            'Menu',
            '$_dishCount dish${_dishCount == 1 ? '' : 'es'} · up to '
                '$maxEventDishes',
          ),
          for (final course in MealTypes.courses) _courseRow(context, course),
          if (tooMany)
            Text(
              'That is more than $maxEventDishes dishes. Take a few off.',
              style: const TextStyle(color: AppColors.error, fontSize: 13),
            ),

          _section(context, 'Theme or style', 'Optional'),
          TextField(
            controller: _theme,
            textCapitalization: TextCapitalization.sentences,
            maxLength: 120,
            decoration: InputDecoration(
              hintText: 'e.g. tacos, Italian, backyard BBQ, Thanksgiving',
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),

          _section(context, 'Budget'),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'budget', label: Text('Thrifty')),
                ButtonSegment(value: 'moderate', label: Text('Moderate')),
                ButtonSegment(value: 'splurge', label: Text('Splurge')),
              ],
              selected: {_budget},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _budget = v.first),
            ),
          ),

          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Make-ahead friendly'),
            subtitle: const Text('Most dishes can be made the day before'),
            value: _makeAhead,
            onChanged: (v) => setState(() => _makeAhead = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Kid-friendly'),
            subtitle: const Text('Mild, familiar flavors kids will eat'),
            value: _kidFriendly,
            onChanged: (v) => setState(() => _kidFriendly = v),
          ),

          _section(context, 'Anything else?', 'Optional'),
          TextField(
            controller: _notes,
            maxLines: 3,
            maxLength: 1000,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText:
                  "Guests' allergies or diets, favorite foods, things to "
                  'avoid, a dish you want included...',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),

          if (error != null) ...[
            const SizedBox(height: 12),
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
                      error,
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

          const SizedBox(height: 16),
          QuotaHint(provider: planQuotaProvider, unit: 'plan'),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _dishCount == 0 || tooMany || _adults + _kids == 0
                  ? null
                  : _generate,
              icon: const Icon(Icons.auto_awesome, size: 20),
              label: const Text('Plan My Menu'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                textStyle: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _courseRow(BuildContext context, String course) {
    final count = _courses[course];
    final on = count != null;
    return Row(
      children: [
        Checkbox(
          value: on,
          onChanged: (v) => setState(() {
            if (v == true) {
              _courses[course] = 1;
            } else {
              _courses.remove(course);
            }
          }),
        ),
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() {
              if (on) {
                _courses.remove(course);
              } else {
                _courses[course] = 1;
              }
            }),
            child: Text(
              MealTypes.courseLabel(course),
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
        if (on)
          _CountButtons(
            label: MealTypes.courseLabel(course),
            value: count,
            min: 1,
            max: 4,
            onChanged: (v) => setState(() => _courses[course] = v),
          ),
      ],
    );
  }

  Future<void> _pickDate() async {
    final picked = await showPlanCalendar(
      context,
      initial: _date,
      numDays: 1,
      isEvent: true,
      title: 'Day of the event',
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _generate() async {
    final occasion = _occasion.text.trim();
    if (occasion.isEmpty) {
      setState(() => _showOccasionError = true);
      return;
    }

    final details = EventDetails(
      occasion: occasion,
      theme: _theme.text.trim(),
      adults: _adults,
      kids: _kids,
      courses: [
        for (final course in MealTypes.courses)
          if (_courses[course] case final n?) EventCourse(course, n),
      ],
      budget: _budget,
      makeAhead: _makeAhead,
      kidFriendly: _kidFriendly,
      notes: _notes.text.trim(),
    );

    final existing = await ref
        .read(mealPlanDaoProvider)
        .getMealsBetween(_date, _date);
    final clashes = planClashes(
      existing: existing,
      start: _date,
      numDays: 1,
      isEvent: true,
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

    final planId = await ref
        .read(planGenerationStateProvider.notifier)
        .generateEvent(
          details: details,
          date: _date,
          replaceDayIds: replaceIds,
        );
    if (planId != null && mounted) context.go(Routes.planner);
  }

  Widget _buildGenerating(BuildContext context) {
    final theme = Theme.of(context);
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
              'Planning your menu...',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Pairing dishes, sizing them for $_adults '
              '${_adults == 1 ? 'adult' : 'adults'}'
              '${_kids > 0 ? ' and $_kids ${_kids == 1 ? 'kid' : 'kids'}' : ''}, '
              'and writing your prep timeline.\nThis can take a minute or two.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 14,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Adults  −  6  +" row.
class _Stepper extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  const _Stepper({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodyLarge),
        ),
        _CountButtons(
          label: label,
          value: value,
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _CountButtons extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  const _CountButtons({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Fewer $label',
          onPressed: value > min ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(
          width: 32,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(
          tooltip: 'More $label',
          onPressed: value < max ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }
}
