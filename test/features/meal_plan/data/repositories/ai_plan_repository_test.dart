import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pure_pantry/features/meal_plan/data/repositories/ai_plan_repository.dart';
import 'package:pure_pantry/features/meal_plan/domain/models/event_details.dart';
import 'package:pure_pantry/features/meal_plan/domain/models/meal_plan.dart';

import '../../../../helpers/mock_firebase.dart';

void main() {
  late MockFirebaseFunctions mockFunctions;
  late MockHttpsCallable mockCallable;
  late AiPlanRepository repository;

  setUpAll(() => registerFallbackValue(HttpsCallableOptions()));

  setUp(() {
    mockFunctions = MockFirebaseFunctions();
    mockCallable = MockHttpsCallable();
    repository = AiPlanRepository(mockFunctions);

    when(() => mockFunctions.httpsCallable(
          'generatePlan',
          options: any(named: 'options'),
        )).thenReturn(mockCallable);
  });

  Map<String, dynamic> _makeSuccessResponse({int dayCount = 3}) {
    return {
      'plan': {
        'days': List.generate(dayCount, (i) => {
              'day_label': 'Day ${i + 1}',
              'meal': {
                'name': 'Recipe ${i + 1}',
                'description': 'A tasty recipe',
                'cuisine': 'Italian',
                'prep_time': 10,
                'cook_time': 20,
                'servings': 4,
                'ingredients': [
                  {
                    'name': 'Ingredient ${i + 1}',
                    'quantity': '1',
                    'unit': 'cup',
                  },
                ],
                'instructions': [
                  {
                    'step_number': 1,
                    'instruction': 'Cook it',
                  },
                ],
              },
            }),
      },
      'shopping_list': [
        {'name': 'Item 1', 'quantity': '2', 'unit': 'cups', 'category': 'produce'},
        {'name': 'Item 2', 'quantity': '1', 'unit': 'lb', 'category': 'meat'},
      ],
    };
  }

  group('AiPlanRepository', () {
    group('generatePlan - success', () {
      test('returns correct number of days', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(_makeSuccessResponse(dayCount: 5));
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        final result = await repository.generatePlan(
          numDays: 5,
          dayLabels: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri'],
          preferenceSummary: {},
        );

        expect(result.plan.days.length, 5);
      });

      test('parses recipes correctly', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(_makeSuccessResponse(dayCount: 2));
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        final result = await repository.generatePlan(
          numDays: 2,
          dayLabels: ['Mon', 'Tue'],
          preferenceSummary: {},
        );

        expect(result.recipes.length, 2);
        expect(result.recipes.first.name, 'Recipe 1');
        expect(result.recipes.first.ingredients.length, 1);
        expect(result.recipes.first.instructions.length, 1);
      });

      test('parses shopping items', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(_makeSuccessResponse());
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        final result = await repository.generatePlan(
          numDays: 3,
          dayLabels: ['Mon', 'Tue', 'Wed'],
          preferenceSummary: {},
        );

        expect(result.suggestedShoppingItems.length, 2);
        expect(result.suggestedShoppingItems.first.name, 'Item 1');
      });

      test('plan type is quick', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(_makeSuccessResponse());
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        final result = await repository.generatePlan(
          numDays: 3,
          dayLabels: ['Mon', 'Tue', 'Wed'],
          preferenceSummary: {},
        );

        expect(result.plan.planType, PlanType.quick);
      });

      test('start date is next Monday', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(_makeSuccessResponse());
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        final result = await repository.generatePlan(
          numDays: 3,
          dayLabels: ['Mon', 'Tue', 'Wed'],
          preferenceSummary: {},
        );

        // startDate should be a Monday (weekday 1) or today if today is Monday.
        final weekday = result.plan.startDate.weekday;
        final today = DateTime.now();
        if (today.weekday == DateTime.monday) {
          expect(weekday, DateTime.monday);
        } else {
          expect(weekday, DateTime.monday);
          expect(result.plan.startDate.isAfter(today), isTrue);
        }
      });

      test('starts on the chosen day, one calendar day per meal', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(_makeSuccessResponse());
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        // Spans the end of daylight saving time (Nov 1, 2026 in the US):
        // every meal must still land on its own midnight.
        final result = await repository.generatePlan(
          numDays: 3,
          dayLabels: ['Saturday', 'Sunday', 'Monday'],
          preferenceSummary: {},
          startDate: DateTime(2026, 10, 31, 15, 30),
        );

        expect(result.plan.startDate, DateTime(2026, 10, 31));
        expect(result.plan.endDate, DateTime(2026, 11, 2));
        expect(result.plan.days.map((d) => d.date), [
          DateTime(2026, 10, 31),
          DateTime(2026, 11, 1),
          DateTime(2026, 11, 2),
        ]);
      });
    });

    group('weekend and event plans', () {
      Map<String, dynamic> recipe(String name, [Map<String, dynamic>? extra]) =>
          {'name': name, 'servings': 14, 'ingredients': [], 'instructions': [],
            ...?extra};

      test('a lunch plan tags every day as lunch', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(_makeSuccessResponse(dayCount: 2));
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        final result = await repository.generatePlan(
          numDays: 2,
          dayLabels: ['Mon', 'Tue'],
          preferenceSummary: {},
          mealType: 'lunch',
        );
        expect(result.plan.days.map((d) => d.mealType), ['lunch', 'lunch']);
      });

      test('a weekend plan has each meal type every day', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn({
          'plan': {
            'days': [
              {'meals': [
                recipe('Pancakes', {'meal_type': 'brunch'}),
                recipe('Steak', {'meal_type': 'dinner'}),
              ]},
              {'meals': [
                recipe('Frittata', {'meal_type': 'brunch'}),
                recipe('Pasta', {'meal_type': 'dinner'}),
              ]},
            ],
          },
          'shopping_list': [],
        });
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        final result = await repository.generatePlan(
          numDays: 2,
          dayLabels: ['Saturday', 'Sunday'],
          preferenceSummary: {},
          mealTypes: ['brunch', 'dinner'],
          planType: PlanType.weekend,
          startDate: DateTime(2026, 12, 5),
        );

        final sent = verify(() => mockCallable.call(captureAny())).captured.single
            as Map;
        expect(sent['mealTypes'], ['brunch', 'dinner']);
        expect(result.plan.planType, PlanType.weekend);
        expect(result.recipes.map((r) => r.name),
            ['Pancakes', 'Steak', 'Frittata', 'Pasta']);
        expect(result.plan.days.map((d) => (d.date.day, d.mealType)), [
          (5, 'brunch'), (5, 'dinner'), (6, 'brunch'), (6, 'dinner'),
        ]);
        expect(result.plan.days.map((d) => d.sortOrder), [0, 1, 2, 3]);
      });

      test('an event is one day of courses with its details', () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn({
          'event': {
            'title': 'Taco Fiesta',
            'dishes': [
              recipe('Guacamole', {'course': 'appetizer',
                'make_ahead': 'Make 2 hours ahead.'}),
              recipe('Tacos', {'course': 'main', 'make_ahead': null}),
            ],
            'prep_timeline': ['1 day before: salsa', 'At 5pm: fry'],
          },
          'shopping_list': [
            {'name': 'Avocados', 'quantity': '6', 'unit': 'count',
              'category': 'produce'},
          ],
        });
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        const details = EventDetails(
          occasion: "Emma's birthday",
          adults: 6,
          kids: 8,
          courses: [EventCourse('appetizer'), EventCourse('main')],
        );
        final result = await repository.generateEvent(
          details: details,
          date: DateTime(2026, 12, 12, 15),
          preferenceSummary: {},
        );

        final sent = verify(() => mockCallable.call(captureAny())).captured.single
            as Map;
        expect(sent['mode'], 'event');
        expect((sent['event'] as Map)['dateLabel'], 'Saturday, December 12');
        expect((sent['event'] as Map)['kids'], 8);

        final plan = result.plan;
        expect(plan.planType, PlanType.event);
        expect(plan.title, "Emma's birthday");
        expect(plan.startDate, DateTime(2026, 12, 12));
        expect(plan.endDate, DateTime(2026, 12, 12));
        expect(plan.days.map((d) => d.mealType), ['appetizer', 'main']);
        expect(plan.days.every((d) => d.date == DateTime(2026, 12, 12)), isTrue);
        expect(result.recipes.first.servings, 14);
        expect(plan.event!.prepTimeline, ['1 day before: salsa', 'At 5pm: fry']);
        expect(plan.event!.makeAheadNotes, {
          result.recipes.first.id: 'Make 2 hours ahead.',
        });
        expect(result.suggestedShoppingItems.single.name, 'Avocados');
      });

      test('calls the function with a timeout long enough for big menus',
          () async {
        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(_makeSuccessResponse());
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);
        await repository.generatePlan(
          numDays: 3,
          dayLabels: ['Mon', 'Tue', 'Wed'],
          preferenceSummary: {},
        );
        final options = verify(() => mockFunctions.httpsCallable(
              'generatePlan',
              options: captureAny(named: 'options'),
            )).captured.single as HttpsCallableOptions;
        expect(options.timeout, const Duration(seconds: 300));
      });
    });

    group('generatePlan - null shopping_list', () {
      test('handles null shopping_list in response', () async {
        final response = _makeSuccessResponse();
        response.remove('shopping_list');

        final mockResult = MockHttpsCallableResult<dynamic>();
        when(() => mockResult.data).thenReturn(response);
        when(() => mockCallable.call(any())).thenAnswer((_) async => mockResult);

        final result = await repository.generatePlan(
          numDays: 3,
          dayLabels: ['Mon', 'Tue', 'Wed'],
          preferenceSummary: {},
        );

        expect(result.suggestedShoppingItems, isEmpty);
      });
    });

    group('generatePlan - error mapping', () {
      test('resource-exhausted maps to quota message', () async {
        when(() => mockCallable.call(any())).thenThrow(
          TestFirebaseFunctionsException('resource-exhausted'),
        );

        expect(
          () => repository.generatePlan(
            numDays: 3,
            dayLabels: ['Mon', 'Tue', 'Wed'],
            preferenceSummary: {},
          ),
          throwsA(isA<AiPlanException>().having(
            (e) => e.code,
            'code',
            'resource-exhausted',
          )),
        );
      });

      test('resource-exhausted shows why, from the server', () async {
        const why = 'Your 14-day free trial has ended. Upgrade to Premium to '
            'keep using AI meal plans.';
        when(() => mockCallable.call(any())).thenThrow(
          TestFirebaseFunctionsException('resource-exhausted', message: why),
        );

        expect(
          () => repository.generatePlan(
            numDays: 3,
            dayLabels: ['Mon', 'Tue', 'Wed'],
            preferenceSummary: {},
          ),
          throwsA(isA<AiPlanException>().having((e) => e.message, 'message', why)),
        );
      });

      test('unavailable maps to unavailable message', () async {
        when(() => mockCallable.call(any())).thenThrow(
          TestFirebaseFunctionsException('unavailable'),
        );

        expect(
          () => repository.generatePlan(
            numDays: 3,
            dayLabels: [],
            preferenceSummary: {},
          ),
          throwsA(isA<AiPlanException>().having(
            (e) => e.code,
            'code',
            'unavailable',
          )),
        );
      });

      test('permission-denied maps correctly', () async {
        when(() => mockCallable.call(any())).thenThrow(
          TestFirebaseFunctionsException('permission-denied'),
        );

        expect(
          () => repository.generatePlan(
            numDays: 3,
            dayLabels: [],
            preferenceSummary: {},
          ),
          throwsA(isA<AiPlanException>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          )),
        );
      });

      test('deadline-exceeded maps correctly', () async {
        when(() => mockCallable.call(any())).thenThrow(
          TestFirebaseFunctionsException('deadline-exceeded'),
        );

        expect(
          () => repository.generatePlan(
            numDays: 3,
            dayLabels: [],
            preferenceSummary: {},
          ),
          throwsA(isA<AiPlanException>().having(
            (e) => e.code,
            'code',
            'deadline-exceeded',
          )),
        );
      });

      test('invalid-argument shows the server\'s explanation', () async {
        when(() => mockCallable.call(any())).thenThrow(
          TestFirebaseFunctionsException('invalid-argument',
              message: 'A meal plan can be 1 to 14 days long.'),
        );

        expect(
          () => repository.generatePlan(
            numDays: 30,
            dayLabels: [],
            preferenceSummary: {},
          ),
          throwsA(isA<AiPlanException>()
              .having((e) => e.code, 'code', 'invalid-argument')
              .having((e) => e.message, 'message',
                  'A meal plan can be 1 to 14 days long.')),
        );
      });

      test('invalid-argument without an explanation maps to generic message',
          () async {
        when(() => mockCallable.call(any())).thenThrow(
          TestFirebaseFunctionsException('invalid-argument', message: ''),
        );

        expect(
          () => repository.generatePlan(
            numDays: 3,
            dayLabels: [],
            preferenceSummary: {},
          ),
          throwsA(isA<AiPlanException>().having(
            (e) => e.message,
            'message',
            'Something went wrong generating your plan. Try again?',
          )),
        );
      });

      test('unknown error maps to generic message', () async {
        when(() => mockCallable.call(any()))
            .thenThrow(Exception('random error'));

        expect(
          () => repository.generatePlan(
            numDays: 3,
            dayLabels: [],
            preferenceSummary: {},
          ),
          throwsA(isA<AiPlanException>().having(
            (e) => e.code,
            'code',
            'unknown',
          )),
        );
      });
    });
  });
}
