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

  testWidgets('Home modules form a balanced multi-column grid on desktop', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const RockAreaApp());
    await tester.pump();

    final Offset first = tester.getTopLeft(find.text('Планиметрия и нагрузка (ГОСТ)'));
    final Offset second = tester.getTopLeft(find.text('Геометрия сечения керна'));
    final Offset third = tester.getTopLeft(find.text('Деформации (E, E₀, ν, μ)'));

    expect(second.dy, closeTo(first.dy, 1));
    expect(third.dy, closeTo(first.dy, 1));
    expect(second.dx, greaterThan(first.dx));
    expect(third.dx, greaterThan(second.dx));
  });
}
