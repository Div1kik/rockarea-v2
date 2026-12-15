import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/core/auth_service.dart';
import 'package:rockarea/features/account/account_screen.dart';

void main() {
  setUp(() {
    AuthService.instance.resetForTests();
  });

  tearDown(() {
    AuthService.instance.resetForTests();
  });

  testWidgets('Account screen shows server settings and login form', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AccountScreen()));
    await tester.pump();

    expect(find.text('Аккаунт и сервер'), findsOneWidget);
    expect(find.text('Сервер RockArea'), findsOneWidget);
    expect(find.text('Вход в аккаунт'), findsOneWidget);
    expect(find.text('Войти'), findsOneWidget);

    await tester.tap(find.text('Регистрация'));
    await tester.pump();
    expect(find.text('Зарегистрироваться'), findsOneWidget);
    expect(find.text('Повторите пароль'), findsOneWidget);
  });

  testWidgets('Account screen shows profile for logged-in viewer', (tester) async {
    AuthService.instance.setSessionForTests(
      token: 'demo-token',
      user: const AuthUser(id: 5, username: 'viewer', displayName: 'Петров П.П.', role: UserRole.viewer),
    );
    await tester.pumpWidget(const MaterialApp(home: AccountScreen()));
    await tester.pump();

    expect(find.text('Профиль'), findsOneWidget);
    expect(find.text('Петров П.П.'), findsOneWidget);
    expect(find.text('@viewer'), findsOneWidget);
    expect(find.text('Наблюдатель'), findsOneWidget);
    expect(find.text('Пользователи'), findsNothing);
    expect(find.text('Выйти'), findsOneWidget);
  });

  testWidgets('Account screen shows users button for admin', (tester) async {
    AuthService.instance.setSessionForTests(
      token: 'demo-token',
      user: const AuthUser(id: 1, username: 'admin', displayName: 'Админ', role: UserRole.admin),
    );
    await tester.pumpWidget(const MaterialApp(home: AccountScreen()));
    await tester.pump();

    expect(find.text('Администратор'), findsOneWidget);
    expect(find.text('Пользователи'), findsOneWidget);
  });
}
