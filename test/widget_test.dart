import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/core/auth_service.dart';
import 'package:rockarea/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{'rockarea_onboarding_done': true});
    AuthService.instance.resetForTests();
  });

  tearDown(() {
    AuthService.instance.resetForTests();
  });

  testWidgets('App smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const RockAreaApp());
    await tester.pumpAndSettle();
    expect(find.text('ROCKAREA LAB'), findsOneWidget);
  });

  testWidgets('Home screen fits a phone width; batch and hub first, tests collapsed', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const RockAreaApp());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('ИНСТРУМЕНТЫ ЛАБОРАТОРИИ'), findsOneWidget);
    expect(find.text('Проработка партии'), findsOneWidget);
    expect(find.text('Хаб лаборатории'), findsOneWidget);
    expect(find.text('Модули испытаний'), findsOneWidget);
    // Модули испытаний скрыты в свёрнутом блоке
    expect(find.text('Планиметрия и нагрузка (ГОСТ)'), findsNothing);

    await tester.ensureVisible(find.text('Модули испытаний'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Модули испытаний'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Закладочные смеси'));
    await tester.pumpAndSettle();
    expect(find.text('Закладочные смеси'), findsOneWidget);
    expect(find.text('Точечная нагрузка (Франклин / Is)'), findsNothing);
  });

  testWidgets('Home primary modules form a balanced grid on desktop', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const RockAreaApp());
    await tester.pumpAndSettle();

    final Offset first = tester.getTopLeft(find.text('Проработка партии'));
    final Offset second = tester.getTopLeft(find.text('Хаб лаборатории'));

    expect(second.dy, closeTo(first.dy, 1));
    expect(second.dx, greaterThan(first.dx));
  });
}
