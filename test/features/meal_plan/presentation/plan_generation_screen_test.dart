import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:pure_pantry/core/providers/database_providers.dart';
import 'package:pure_pantry/features/meal_plan/data/repositories/ai_plan_repository.dart';
import 'package:pure_pantry/features/meal_plan/presentation/screens/plan_generation_screen.dart';
import 'package:pure_pantry/features/settings/presentation/providers/settings_providers.dart';

import '../../../helpers/mock_firebase.dart';
import '../../../helpers/test_database.dart';

void main() {
  Future<void> pumpScreen(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = createTestDatabase();
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          aiPlanRepositoryProvider.overrideWithValue(
            AiPlanRepository(MockFirebaseFunctions()),
          ),
          isPremiumProvider.overrideWithValue(const AsyncValue.data(false)),
        ],
        child: const MaterialApp(home: PlanGenerationScreen()),
      ),
    );
    await tester.pump();
  }

  for (final (name, size) in [
    ('iPhone SE', const Size(375, 667)),
    ('iPhone Pro Max', const Size(430, 932)),
  ]) {
    testWidgets('lays out with the start choice on $name', (tester) async {
      await pumpScreen(tester, size);
      expect(tester.takeException(), isNull);
      expect(find.text('Starting'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Tomorrow'), findsOneWidget);
      expect(find.text('Pick a date'), findsOneWidget);
    });
  }

  testWidgets('choosing Today shows the dates the plan covers', (tester) async {
    await pumpScreen(tester, const Size(430, 932));
    await tester.tap(find.text('Today'));
    await tester.pump();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final format = DateFormat('EEE, MMM d');
    final last = DateTime(today.year, today.month, today.day + 4);
    expect(
      find.text('${format.format(today)} – ${format.format(last)}'),
      findsOneWidget,
    );
  });
}
