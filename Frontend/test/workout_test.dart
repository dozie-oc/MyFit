import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
import 'package:myfit_app/models/models.dart';
import 'package:myfit_app/screens/exercises_screen.dart';
import 'package:myfit_app/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

String day(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

class FakeServer {
  final workouts = <Map<String, Object?>>[];
  final exercises = <Map<String, Object?>>[];
  final patches = <Object?>[];
  bool failPatches = false;

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path == '/exercises') return json(exercises);
    if (path == '/exercises/sessions' && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      workouts.insert(0, {
        'id': 100,
        'date': body['date'],
        'started_at': DateTime.now().toUtc().toIso8601String(),
        'status': 'active',
      });
      return json(workouts.first, 201);
    }
    if (path == '/exercises/sessions') return json(workouts);
    if (path.startsWith('/exercises/sessions/')) {
      if (failPatches) return json({'detail': 'Server is down'}, 500);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      patches.add(body);
      final workout =
          workouts.singleWhere((w) => path.endsWith('/${w['id']}'));
      workout.addAll(body);
      if (body['status'] == 'completed') {
        workout['completed_at'] = DateTime.now().toUtc().toIso8601String();
      }
      return json(workout);
    }
    return json(<String, Object>{});
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'auth_token': 'token'}));

  Future<void> run(WidgetTester tester, FakeServer server,
      Future<void> Function() body) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(theme: appTheme, home: const ExercisesScreen()));
      await settle(tester);
      await body();
    }, () => MockClient(server.handle));
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('an empty workout can be started and cancelled', (tester) async {
    final server = FakeServer();
    await run(tester, server, () async {
      await tap(tester, find.text('Start workout'));
      expect(server.workouts.single['date'], day(DateTime.now()));
      expect(find.text('Workout in progress'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^0:\d\d · 0 exercises$')),
          findsOneWidget);
      expect(find.text('Start workout'), findsNothing);
      expect(find.text('Finish'), findsNothing);

      await tap(tester, find.text('Cancel'));
      expect(server.patches, [
        {'status': 'abandoned'}
      ]);
      expect(find.text('Workout in progress'), findsNothing);
      expect(find.text('Start workout'), findsOneWidget);
    });
  });

  testWidgets('finishing saves the notes, and a failure can be retried',
      (tester) async {
    final now = DateTime.now();
    // Not before midnight, or it would count as logged for another day.
    final start = [
      now.subtract(const Duration(minutes: 42)),
      DateTime(now.year, now.month, now.day),
    ].reduce((a, b) => a.isAfter(b) ? a : b);
    final server = FakeServer()
      ..failPatches = true
      ..workouts.add({
        'id': 5,
        'date': day(now),
        'started_at': start.toUtc().toIso8601String(),
        'status': 'active',
      })
      ..exercises.add({
        'id': 1,
        'date': day(now),
        'name': 'Squat',
        'workout_session_id': 5,
        'calories_burned': 90,
      });
    await run(tester, server, () async {
      expect(find.textContaining('· 1 exercise'), findsWidgets);
      expect(find.textContaining('In progress'), findsOneWidget);

      await tap(tester, find.text('Finish'));
      await tester.enterText(find.byType(TextField), ' Felt strong ');
      await tap(tester, find.text('Finish').last);
      expect(find.textContaining("Couldn't save"), findsOneWidget);

      server.failPatches = false;
      await tap(tester, find.text('Try again'));
      expect(server.patches, [
        {'notes': 'Felt strong', 'status': 'completed'}
      ]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Workout in progress'), findsNothing);
      expect(find.text('Felt strong'), findsOneWidget);
      final minutes = now.difference(start).inMinutes;
      if (minutes > 0) {
        expect(find.text('1 exercise · $minutes min · 90 kcal'), findsOneWidget);
      }
    });
  });

  testWidgets('history is grouped by workout', (tester) async {
    Map<String, Object?> exercise(int id, String name, int? workout,
            {String date = '2025-03-04'}) =>
        {
          'id': id,
          'date': date,
          'name': name,
          'category': name == 'Run' ? 'cardio' : 'strength',
          'workout_session_id': workout,
          'calories_burned': 50,
        };
    Map<String, Object?> workout(int id, DateTime start, int minutes) => {
          'id': id,
          'date': '2025-03-04',
          'started_at': start.toUtc().toIso8601String(),
          'completed_at':
              start.add(Duration(minutes: minutes)).toUtc().toIso8601String(),
          'status': 'completed',
        };
    final server = FakeServer()
      ..workouts.addAll([
        workout(2, DateTime(2025, 3, 4, 18), 30),
        workout(1, DateTime(2025, 3, 4, 7, 5), 45),
      ])
      ..exercises.addAll([
        exercise(4, 'Run', 2),
        exercise(3, 'Squat', 1),
        exercise(2, 'Bench', 1),
        exercise(1, 'Plank', null, date: '2025-03-01'),
      ]);
    await run(tester, server, () async {
      double y(String text) => tester.getTopLeft(find.text(text)).dy;
      final order = [
        'Tue 4 Mar 2025, 18:00',
        '1 exercise · 30 min · 50 kcal',
        'Run',
        'Tue 4 Mar 2025, 07:05',
        '2 exercises · 45 min · 100 kcal',
        'Squat',
        'Bench',
        'Sat 1 Mar 2025',
        '1 exercise · 50 kcal',
        'Plank',
      ];
      for (var i = 1; i < order.length; i++) {
        expect(y(order[i]), greaterThan(y(order[i - 1])), reason: order[i]);
      }

      await tap(tester, find.text('Cardio'));
      expect(find.text('Run'), findsOneWidget);
      expect(find.text('Tue 4 Mar 2025, 07:05'), findsNothing);
    });
  });

  group('WorkoutSession', () {
    WorkoutSession at(DateTime start, {String? date, DateTime? end}) =>
        WorkoutSession(
          id: 1,
          date: date ?? day(start),
          startedAt: start,
          completedAt: end,
          status: end == null ? 'active' : 'completed',
        );
    final late = DateTime(2026, 1, 10, 23, 40);

    test('keeps going past midnight', () {
      expect(at(late).isInProgress(DateTime(2026, 1, 11, 0, 20)), isTrue);
      expect(at(late, end: DateTime(2026, 1, 11, 0, 20)).duration,
          const Duration(minutes: 40));
    });

    test('a forgotten workout is no longer in progress and has no duration',
        () {
      final next = DateTime(2026, 1, 11, 9);
      expect(at(late).isInProgress(next), isFalse);
      expect(at(late, end: next).duration, isNull);
    });

    test('exercises logged for an earlier day are not a running workout', () {
      final workout = at(late, date: '2026-01-05');
      expect(workout.isInProgress(late), isFalse);
      expect(workout.startTime, isNull);
    });

    test('reads server times as UTC', () {
      final workout = WorkoutSession.fromJson({
        'id': 1,
        'date': '2026-01-10',
        'started_at': '2026-01-10T12:00:00+00:00',
      });
      expect(workout.startedAt!.toUtc(), DateTime.utc(2026, 1, 10, 12));
      expect(workout.startedAt!.isUtc, isFalse);
    });
  });
}
