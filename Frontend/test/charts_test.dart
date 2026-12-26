import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:myfit_app/auth_state.dart';
import 'package:myfit_app/models/models.dart';
import 'package:myfit_app/screens/exercise_progress_screen.dart';
import 'package:myfit_app/screens/exercises_screen.dart';
import 'package:myfit_app/screens/profile_screen.dart';
import 'package:myfit_app/theme.dart';
import 'package:myfit_app/widgets/line_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response json(Object body) => http.Response(jsonEncode(body), 200,
    headers: {'content-type': 'application/json'});

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'auth_token': 'token'}));

  Future<void> run(WidgetTester tester, Widget screen,
      Map<String, Object> responses, Future<void> Function() body) async {
    // Wide, as the test font is far wider than the real one.
    tester.view.physicalSize = const Size(1600, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await http.runWithClient(
        () async {
          await tester
              .pumpWidget(MaterialApp(theme: appTheme, home: screen));
          await settle(tester);
          await body();
        },
        () => MockClient((request) async =>
            json(responses[request.url.path] ?? <String, Object>{})));
  }

  Future<void> showChart(WidgetTester tester, List<double> values,
          {double? target}) =>
      tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: LineChart(
            dates: [
              for (var i = 0; i < values.length; i++) DateTime(2026, 1, 1 + i),
            ],
            series: [ChartSeries('Weight', Colors.blue, values)],
            target: target,
          ),
        ),
      ));

  testWidgets('touching the chart shows the values of that date',
      (tester) async {
    await showChart(tester, [82, 81.5, 80]);
    expect(find.text('3 Jan 2026'), findsOneWidget);
    expect(find.text('80 kg'), findsOneWidget);

    final plot = tester.getRect(find.byWidgetPredicate(
        (w) => w is CustomPaint && w.size.height == 170));
    await tester.tapAt(plot.center);
    await tester.pump();
    expect(find.text('2 Jan 2026'), findsOneWidget);
    expect(find.text('81.5 kg'), findsOneWidget);

    await tester.tapAt(plot.centerLeft + const Offset(2, 0));
    await tester.pump();
    expect(find.text('82 kg'), findsOneWidget);
  });

  testWidgets('draws unchanged, distant and very many values', (tester) async {
    await showChart(tester, [70, 70]);
    expect(tester.takeException(), isNull);
    await showChart(tester, [95.4, 94.9], target: 0.5);
    expect(tester.takeException(), isNull);
    await showChart(tester, [for (var i = 0; i < 800; i++) 90 - i / 100],
        target: 75);
    expect(tester.takeException(), isNull);
  });

  Map<String, Object> profile(List<Map<String, Object>> weights) => {
        '/auth/me': {'id': 1, 'username': 'sam', 'weight': 80, 'height': 180},
        '/weight': weights,
        '/summary': <Object>[],
        '/goals': {'goal_type': 'lose_weight', 'target_weight': 75},
      };

  testWidgets('the profile charts weight against the target', (tester) async {
    await run(
        tester,
        ProfileScreen(authState: AuthState()),
        profile([
          {'id': 2, 'date': '2026-02-01', 'weight': 80},
          {'id': 1, 'date': '2026-01-01', 'weight': 84.5},
        ]), () async {
      final chart = tester.widget<LineChart>(find.byType(LineChart));
      expect(chart.dates, [DateTime(2026), DateTime(2026, 2)]);
      expect(chart.series.single.values, [84.5, 80]);
      expect(chart.target, 75);
      expect(
          find.bySemanticsLabel('Weight went from 84.5 kg on 1 Jan 2026 to '
              '80 kg on 1 Feb 2026. Target 75 kg.'),
          findsOneWidget);
    });
  });

  testWidgets('one weight is not enough for a chart', (tester) async {
    await run(
        tester,
        ProfileScreen(authState: AuthState()),
        profile([
          {'id': 1, 'date': '2026-01-01', 'weight': 84.5},
        ]), () async {
      expect(find.text('84.5 kg'), findsWidgets);
      expect(find.byType(LineChart), findsNothing);
    });
  });

  testWidgets('progress opens from a weighted exercise', (tester) async {
    await run(tester, const ExercisesScreen(), {
      '/exercises': [
        {'id': 2, 'date': '2026-01-08', 'name': 'Squat', 'weight_kg': 90},
        {'id': 1, 'date': '2026-01-08', 'name': 'Plank'},
      ],
      '/exercises/sessions': <Object>[],
      '/exercises/progress': [
        {'date': '2026-01-01', 'best_weight_kg': 80, 'best_est_1rm': 93.3},
        {'date': '2026-01-08', 'best_weight_kg': 90, 'best_est_1rm': 105},
      ],
    }, () async {
      await tester.tap(find.byIcon(Icons.show_chart));
      await settle(tester);
      final chart = tester.widget<LineChart>(find.byType(LineChart));
      expect([for (final s in chart.series) s.name],
          ['Best weight', 'Estimated max']);
      // Newest first in the list below the chart.
      expect(
          tester.getTopLeft(find.text('Thu 8 Jan 2026')).dy,
          lessThan(tester.getTopLeft(find.text('Thu 1 Jan 2026')).dy));
    });
  });

  testWidgets('progress explains itself when there is too little to chart',
      (tester) async {
    const squat =
        Exercise(id: 1, date: '2026-01-01', name: 'Squat', caloriesBurned: 0);
    await run(tester, const ExerciseProgressScreen(exercise: squat), {
      '/exercises/progress': [
        {'date': '2026-01-01', 'best_weight_kg': 80, 'best_est_1rm': 93.3},
      ],
    }, () async {
      expect(find.textContaining('on another day'), findsOneWidget);
      expect(find.byType(LineChart), findsNothing);
    });
    await tester.pumpWidget(const SizedBox());
    await run(tester, const ExerciseProgressScreen(exercise: squat),
        {'/exercises/progress': <Object>[]}, () async {
      expect(find.textContaining('with a weight'), findsOneWidget);
    });
  });
}
