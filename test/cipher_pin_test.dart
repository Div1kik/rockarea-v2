import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/core/auth_service.dart';
import 'package:rockarea/core/pin_service.dart';
import 'package:rockarea/core/test_cipher.dart';
import 'package:rockarea/features/batch_routing/batch_routing_screen.dart';
import 'package:rockarea/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('TestCipher', () {
    test('шифр образца: объект + проба - образец + испытание + состояние', () {
      expect(
        TestCipher.sampleCipher(
          objectName: 'N',
          probeCode: 'Проба 5',
          sampleNo: '1',
          testCode: TestCipher.compression,
          condition: 'w',
        ),
        'N5-1Сw',
      );
    });

    test('коды состояний и номер пробы из кода', () {
      expect(TestCipher.conditionCode('n'), 'n');
      expect(TestCipher.conditionCode('w'), 'w');
      expect(TestCipher.conditionCode('d'), 'c');
      expect(TestCipher.probeNumber('Проба 5'), '5');
      expect(TestCipher.probeNumber('12'), '12');
      expect(TestCipher.probeNumber('СКВ-7'), '7');
      expect(TestCipher.probeNumber('Проба'), 'Проба');
    });

    test('коды испытаний по маршрутам и типу пресса', () {
      expect(TestCipher.routeCode(TestRouteType.moisture), 'В');
      expect(TestCipher.routeCode(TestRouteType.waterDensity), 'П');
      expect(TestCipher.routeCode(TestRouteType.press, pressKind: PressTestKind.compression), 'С');
      expect(TestCipher.routeCode(TestRouteType.press, pressKind: PressTestKind.tension), 'Р');
      expect(TestCipher.routeCode(TestRouteType.press, pressKind: PressTestKind.brazilian), 'Б');
      expect(TestCipher.routeCode(TestRouteType.press, pressKind: PressTestKind.spheres), 'Ш');
      expect(TestCipher.routeCode(TestRouteType.ultrasonic), 'У');
      expect(TestCipher.routeCode(TestRouteType.protodyakonov), 'К');
      expect(TestRouteType.values.contains(TestRouteType.shearAlong), isTrue);
      expect(TestRouteType.values.contains(TestRouteType.deformation), isTrue);
      expect(TestCipher.routeCode(TestRouteType.shearAlong), 'Сд');
      expect(TestCipher.routeCode(TestRouteType.deformation), 'Д');
    });

    test('код испытания образца выбирается по маршрутам пробы', () {
      final probe = ProbeGroup(
        id: 'p1',
        code: 'Проба 1',
        routes: {TestRouteType.press},
        samples: [],
      );
      final sample = RoutedSample(sampleNo: '2', condition: 'd', pressKind: PressTestKind.spheres);
      expect(TestCipher.testCodeForSample(probe, sample), 'Ш');
      final probe2 = ProbeGroup(id: 'p2', code: 'Проба 2', routes: {TestRouteType.deformation}, samples: []);
      expect(TestCipher.testCodeForSample(probe2, RoutedSample(sampleNo: '1')), 'Д');
    });
  });

  group('PinService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('создание, проверка и очистка 4-значного PIN', () async {
      expect(PinService.isValidPin('0228'), isTrue);
      expect(PinService.isValidPin('02281'), isFalse);
      expect(PinService.isValidPin('abcd'), isFalse);
      expect(await PinService.hasPin(), isFalse);

      await PinService.setPin('0228');
      expect(await PinService.hasPin(), isTrue);
      expect(await PinService.verifyPin('0228'), isTrue);
      expect(await PinService.verifyPin('0229'), isFalse);
      expect(await PinService.verifyPin('1234'), isFalse);

      await PinService.clearPin();
      expect(await PinService.hasPin(), isFalse);
      expect(await PinService.verifyPin('0228'), isFalse);

      expect(() => PinService.setPin('12a4'), throwsArgumentError);
    });

    test('флаг первого запуска', () async {
      expect(await PinService.isOnboardingDone(), isFalse);
      await PinService.markOnboardingDone();
      expect(await PinService.isOnboardingDone(), isTrue);
    });
  });

  group('Первый запуск и PIN-гейт', () {
    setUp(() {
      AuthService.instance.resetForTests();
    });

    testWidgets('первый запуск показывает регистрацию/авторизацию', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await tester.pumpWidget(const RockAreaApp());
      await tester.pumpAndSettle();
      expect(find.text('ROCKAREA LAB'), findsOneWidget);
      expect(find.text('Регистрация'), findsOneWidget);
      expect(find.text('Войти'), findsOneWidget);
      expect(find.text('Проработка партии'), findsNothing);
    });

    testWidgets('после онбординга с PIN показывается экран ввода PIN', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        PinService.onboardingDoneKey: true,
      });
      await PinService.setPin('0228');
      await tester.pumpWidget(const RockAreaApp());
      await tester.pumpAndSettle();
      expect(find.text('Введите PIN'), findsOneWidget);
      expect(find.text('Проработка партии'), findsNothing);

      await tester.enterText(find.byType(TextField), '0228');
      await tester.pumpAndSettle();
      expect(find.text('Проработка партии'), findsOneWidget);
    });

    testWidgets('после онбординга без PIN сразу открывается главный экран', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        PinService.onboardingDoneKey: true,
      });
      await tester.pumpWidget(const RockAreaApp());
      await tester.pumpAndSettle();
      expect(find.text('Проработка партии'), findsOneWidget);
    });
  });
}
