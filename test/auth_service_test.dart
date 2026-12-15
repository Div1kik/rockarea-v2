import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/core/api_client.dart';
import 'package:rockarea/core/auth_service.dart';

void main() {
  tearDown(() {
    AuthService.instance.resetForTests();
  });

  group('UserRole', () {
    test('parses server values with safe fallback', () {
      expect(UserRole.fromServer('admin'), UserRole.admin);
      expect(UserRole.fromServer('engineer'), UserRole.engineer);
      expect(UserRole.fromServer('viewer'), UserRole.viewer);
      expect(UserRole.fromServer('unknown'), UserRole.viewer);
      expect(UserRole.fromServer(null), UserRole.viewer);
    });

    test('serializes back to server values', () {
      expect(UserRole.admin.serverValue, 'admin');
      expect(UserRole.engineer.serverValue, 'engineer');
      expect(UserRole.viewer.serverValue, 'viewer');
    });
  });

  test('AuthUser JSON round-trip', () {
    const user = AuthUser(
      id: 7,
      username: 'ivanov',
      displayName: 'Иванов И.И.',
      role: UserRole.engineer,
      active: true,
      createdAt: '2026-01-01T00:00:00Z',
    );
    final restored = AuthUser.fromJson(user.toJson());
    expect(restored.id, 7);
    expect(restored.username, 'ivanov');
    expect(restored.displayName, 'Иванов И.И.');
    expect(restored.role, UserRole.engineer);
    expect(restored.active, isTrue);
    expect(restored.createdAt, '2026-01-01T00:00:00Z');
  });

  group('AuthService permissions', () {
    test('local mode (not logged in) allows everything as before', () {
      final auth = AuthService.instance..resetForTests();
      expect(auth.isLocalMode, isTrue);
      expect(auth.canEditData, isTrue);
      expect(auth.canDeleteData, isTrue);
      expect(auth.canManageUsers, isFalse);
      expect(auth.canPushToServer, isFalse);
      expect(auth.canPullFromServer, isFalse);
    });

    test('viewer: read-only, cannot push/delete/manage users', () {
      final auth = AuthService.instance
        ..setSessionForTests(
          token: 't',
          user: const AuthUser(id: 2, username: 'v', displayName: 'V', role: UserRole.viewer),
        );
      expect(auth.isLoggedIn, isTrue);
      expect(auth.canEditData, isFalse);
      expect(auth.canDeleteData, isFalse);
      expect(auth.canManageUsers, isFalse);
      expect(auth.canPushToServer, isFalse);
      expect(auth.canPullFromServer, isTrue);
    });

    test('engineer: can edit and push, cannot delete or manage users', () {
      final auth = AuthService.instance
        ..setSessionForTests(
          token: 't',
          user: const AuthUser(id: 3, username: 'e', displayName: 'E', role: UserRole.engineer),
        );
      expect(auth.canEditData, isTrue);
      expect(auth.canDeleteData, isFalse);
      expect(auth.canManageUsers, isFalse);
      expect(auth.canPushToServer, isTrue);
      expect(auth.canPullFromServer, isTrue);
    });

    test('admin: full access', () {
      final auth = AuthService.instance
        ..setSessionForTests(
          token: 't',
          user: const AuthUser(id: 1, username: 'a', displayName: 'A', role: UserRole.admin),
        );
      expect(auth.canEditData, isTrue);
      expect(auth.canDeleteData, isTrue);
      expect(auth.canManageUsers, isTrue);
      expect(auth.canPushToServer, isTrue);
      expect(auth.canPullFromServer, isTrue);
    });
  });

  group('ApiClient.normalizeBaseUrl', () {
    test('adds scheme and strips trailing slashes', () {
      expect(ApiClient.normalizeBaseUrl(' 192.168.1.50:8080/ '), 'http://192.168.1.50:8080');
      expect(ApiClient.normalizeBaseUrl('http://127.0.0.1:8080///'), 'http://127.0.0.1:8080');
      expect(ApiClient.normalizeBaseUrl('https://lab.local/'), 'https://lab.local');
      expect(ApiClient.normalizeBaseUrl('   '), '');
    });
  });
}
