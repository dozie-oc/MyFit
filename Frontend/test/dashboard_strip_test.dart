import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myfit_app/models/models.dart';
import 'package:myfit_app/screens/dashboard_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('calendar strip highlights only the selected day', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const MaterialApp(home: DashboardScreen(user: UserProfile.empty())),
    );
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    final highlighted = find.byWidgetPredicate((w) {
      if (w is! AnimatedContainer) return false;
      final d = w.decoration;
      return d is BoxDecoration &&
          d.color != null &&
          d.color != Colors.transparent;
    });
    expect(highlighted, findsOneWidget);
    expect(
      find.descendant(
          of: highlighted, matching: find.text('${DateTime.now().day}')),
      findsOneWidget,
    );
  });
}
