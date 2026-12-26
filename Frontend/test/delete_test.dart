import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:myfit_app/screens/exercises_screen.dart';
import 'package:myfit_app/screens/meals_screen.dart';
import 'package:myfit_app/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

/// One meal and one exercise that disappear once deleted.
class FakeServer {
  bool failDeletes = false;
  final deleted = <String>[];

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (request.method == 'DELETE') {
      if (failDeletes) return json({'detail': 'Server is down'}, 500);
      deleted.add(path);
      return http.Response('', 204);
    }
    if (path == '/meals') {
      return json([
        if (!deleted.contains('/meals/7'))
          {'id': 7, 'date': '2026-12-26', 'meal_type': 'lunch', 'calories': 450},
      ]);
    }
    if (path == '/exercises') {
      return json([
        if (!deleted.contains('/exercises/9'))
          {'id': 9, 'date': '2026-12-26', 'name': 'Squat'},
      ]);
    }
    if (path == '/exercises/sessions') return json(<Object>[]);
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

  Future<void> run(WidgetTester tester, Widget screen, FakeServer server,
          Future<void> Function() body) =>
      http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(theme: appTheme, home: screen));
        await settle(tester);
        await body();
      }, () => MockClient(server.handle));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('a meal is only deleted after confirming', (tester) async {
    final server = FakeServer();
    await run(tester, const MealsScreen(), server, () async {
      await tap(tester, find.text('LUNCH'));
      await tap(tester, find.byIcon(Icons.delete_outline));
      expect(find.text('Delete this meal?'), findsOneWidget);

      await tap(tester, find.text('Cancel'));
      expect(server.deleted, isEmpty);

      await tap(tester, find.byIcon(Icons.delete_outline));
      await tap(tester, find.text('Delete'));
      expect(server.deleted, ['/meals/7']);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('LUNCH'), findsNothing);
      expect(find.textContaining('No meals logged yet'), findsOneWidget);
    });
  });

  testWidgets('a failed delete says so and can be retried', (tester) async {
    final server = FakeServer()..failDeletes = true;
    await run(tester, const ExercisesScreen(), server, () async {
      await tap(tester, find.byIcon(Icons.delete_outline));
      await tap(tester, find.text('Delete'));
      expect(find.textContaining("Couldn't delete"), findsOneWidget);
      expect(find.text('Squat'), findsOneWidget);

      server.failDeletes = false;
      await tap(tester, find.text('Try again'));
      expect(server.deleted, ['/exercises/9']);
      expect(find.text('Squat'), findsNothing);
    });
  });
}
