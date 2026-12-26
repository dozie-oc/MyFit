import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:myfit_app/models/models.dart';
import 'package:myfit_app/screens/dashboard_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

/// Pumps the dashboard against a fake server and returns the request paths.
Future<List<String>> pumpDashboard(
  WidgetTester tester, {
  Map<String, Object?> summary = const {},
  List<Object> meals = const [],
  List<Object> exercises = const [],
  Future<void> Function()? then,
}) async {
  SharedPreferences.setMockInitialValues({'auth_token': 'token'});
  final requests = <String>[];
  final client = MockClient((request) async {
    final path = request.url.path;
    requests.add(path);
    if (path.startsWith('/summary/')) {
      return json({
        'date': path.split('/').last,
        'calories_in': 0,
        'calories_out': 0,
        'net_calories': 0,
        ...summary,
      });
    }
    if (path == '/meals') return json(meals);
    if (path == '/exercises') return json(exercises);
    if (path.startsWith('/recommendations')) return json(<String, Object>{});
    return json(<Object>[]);
  });
  await http.runWithClient(() async {
    await tester.pumpWidget(
      const MaterialApp(home: DashboardScreen(user: UserProfile.empty())),
    );
    await settle(tester);
    await then?.call();
  }, () => client);
  return requests;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Map<String, Object> meal({required double calories, required double protein}) =>
    {'id': 1, 'date': '2026-12-26', 'calories': calories, 'protein': protein};

void main() {
  testWidgets('shows progress towards the daily targets', (tester) async {
    await pumpDashboard(
      tester,
      summary: {
        'calories_in': 1450,
        'calorie_target': 2100,
        'protein_target': 140,
      },
      meals: [meal(calories: 1450, protein: 100)],
    );

    expect(find.text('1450 of 2100 kcal'), findsOneWidget);
    expect(find.text('650 kcal left'), findsOneWidget);
    expect(find.text('100 of 140 g'), findsOneWidget);
    expect(find.text('40 g left'), findsOneWidget);
  });

  testWidgets('going over warns for calories but not for protein',
      (tester) async {
    await pumpDashboard(
      tester,
      summary: {
        'calories_in': 2300,
        'calorie_target': 2100,
        'protein_target': 140,
      },
      meals: [meal(calories: 2300, protein: 150)],
    );

    expect(find.text('200 kcal over'), findsOneWidget);
    expect(find.text('Target reached'), findsOneWidget);
  });

  testWidgets('asks for a weight when there are no targets', (tester) async {
    await pumpDashboard(tester);

    expect(find.textContaining('Add your weight in Profile'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('counts exercises as logged, not as sessions', (tester) async {
    await pumpDashboard(tester, exercises: [
      {'id': 1, 'name': 'Squat', 'date': '2026-12-26'},
      {'id': 2, 'name': 'Row', 'date': '2026-12-26'},
    ]);

    expect(find.text('2 logged'), findsOneWidget);
    expect(find.textContaining('sessions'), findsNothing);
  });

  testWidgets('pulling down reloads the day', (tester) async {
    final requests = await pumpDashboard(tester, then: () async {
      await tester.dragFrom(const Offset(400, 400), const Offset(0, 350));
      await tester.pump();
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      await settle(tester);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });
    expect(requests.where((p) => p.startsWith('/summary/')), hasLength(2));
  });

  testWidgets('refresh button is reachable without a status bar',
      (tester) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final requests = await pumpDashboard(tester, then: () async {
      expect(find.byTooltip('Refresh').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Refresh'));
      await settle(tester);
    });
    final summaries = requests.where((p) => p.startsWith('/summary/')).toList();
    expect(summaries, hasLength(2));
    expect(summaries.first, summaries.last); // still on the same day
  });
}
