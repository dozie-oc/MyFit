import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:myfit_app/widgets/food_picker_sheet.dart';
import 'package:myfit_app/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

Map<String, Object?> food(int id, String name, {String kind = 'catalog'}) => {
      'id': id,
      'name': name,
      'kind': kind,
      'calories_per_100g': 100,
      'protein_per_100g': 5,
      'carbs_per_100g': 10,
      'fat_per_100g': 2,
      'portions': [
        if (id == 3)
          {
            'id': 31,
            'name': '1 cup',
            'quantity': 1,
            'unit': 'cup',
            'gram_weight': 195,
          },
      ],
    };

final foods = [
  food(1, 'Apple'),
  food(2, 'Oats'),
  food(3, 'Rice'),
  food(4, 'Stew', kind: 'recipe'),
];

final recent = [
  {'food': foods[2], 'quantity': 1.5, 'unit': 'cup', 'portion_id': 31},
  {'food': foods[3], 'quantity': 350, 'unit': 'g', 'portion_id': null},
];

http.Response serve(http.Request request) {
  final query = request.url.queryParameters['q']?.toLowerCase() ?? '';
  return switch (request.url.path) {
    '/foods/recent' => json(recent),
    '/foods' => json(foods),
    '/foods/search' => json([
        for (final f in foods)
          if ((f['name'] as String).toLowerCase().contains(query)) f,
      ]),
    _ => json(<String, Object>{}),
  };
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

  /// Opens the picker, runs [body], and returns the food that was picked.
  Future<PickedFoodItem?> pick(
    WidgetTester tester,
    Future<void> Function() body, {
    bool excludeRecipes = false,
    http.Response Function(http.Request) server = serve,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    PickedFoodItem? picked;
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => FoodPickerSheet(excludeRecipes: excludeRecipes),
            ),
            child: const Text('Open'),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await settle(tester);
      await body();
      await settle(tester);
    }, () => MockClient((request) async => server(request)));
    return picked;
  }

  List<String> listed(WidgetTester tester) {
    final names = {for (final f in foods) f['name']};
    final rows = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .where(names.contains);
    return rows.cast<String>().toList();
  }

  testWidgets('foods logged often come first, once each', (tester) async {
    await pick(tester, () async {
      expect(listed(tester), ['Rice', 'Stew', 'Apple', 'Oats']);
      expect(find.text('Last time: 1.5 × 1 cup'), findsOneWidget);
      expect(find.text('Last time: 350 g'), findsOneWidget);
    });
  });

  testWidgets('a recent food is added with its last amount in two taps',
      (tester) async {
    final picked = await pick(tester, () async {
      await tester.tap(find.text('Rice'));
      await settle(tester);
      await tester.tap(find.text('Add to Meal'));
    });
    expect(picked!.food.name, 'Rice');
    expect(picked.quantity, 1.5);
    expect(picked.portionId, 31);
    expect(picked.gramWeight, 292.5);
  });

  testWidgets('searching keeps matching recent foods first', (tester) async {
    await pick(tester, () async {
      await tester.enterText(find.byType(TextField), 'ST');
      await settle(tester);
      await settle(tester);
      expect(listed(tester), ['Stew']);
    });
  });

  testWidgets('recipes stay out when building a recipe', (tester) async {
    await pick(tester, excludeRecipes: true, () async {
      expect(listed(tester), ['Rice', 'Apple', 'Oats']);
    });
  });

  testWidgets('the list still works when recent foods fail to load',
      (tester) async {
    await pick(
      tester,
      () async => expect(listed(tester), ['Apple', 'Oats', 'Rice', 'Stew']),
      server: (request) => request.url.path == '/foods/recent'
          ? json({'detail': 'nope'}, 500)
          : serve(request),
    );
  });
}
