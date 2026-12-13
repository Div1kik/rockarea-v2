import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';

import 'package:rockarea/main.dart';

void main() {
  testWidgets('App smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const RockAreaApp());
    await tester.pump();
    expect(find.text('ROCKAREA LAB'), findsOneWidget);
  });

  testWidgets('Home screen fits a phone width', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const RockAreaApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('ИНСТРУМЕНТЫ ЛАБОРАТОРИИ'), findsOneWidget);
    expect(find.text('Планиметрия и нагрузка (ГОСТ)'), findsOneWidget);
  });
}
