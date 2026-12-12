import 'package:flutter_test/flutter_test.dart';

import 'package:rockarea/main.dart';

void main() {
  testWidgets('App smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const RockAreaApp());
    await tester.pump();
    expect(find.text('ROCKAREA LAB'), findsOneWidget);
  });
}
