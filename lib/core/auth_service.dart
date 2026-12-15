import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';

/// Роли пользователей. Порядок отражает уровень прав: viewer < engineer < admin.
enum UserRole {
  viewer,
  engineer,
  admin;

  static UserRole fromServer(String? value) {
    switch (value) {
      case 'admin':
        return UserRole.admin;
      case 'engineer':
        return UserRole.engineer;
      default:
        return UserRole.viewer;
    }
  }

  String get serverValue => name;

  String get label {
    switch (this) {
      case UserRole.viewer:
        return 'Наблюдатель';
      case UserRole.engineer:
        return 'Инженер';
      case UserRole.admin:
        return 'Администратор';
    }
  }

  String get description {
    switch (this) {
      case UserRole.viewer:
        return 'Просмотр расчётов и загруженных с сервера данных. Отправка изменений на сервер и удаление записей недоступны.';
      case UserRole.engineer:
        return 'Создание и редактирование партий и записей, отправка данных на сервер и загрузка с сервера. Управление пользователями недоступно.';
      case UserRole.admin:
        return 'Полный доступ: инженерные операции, удаление данных и управление пользователями (роли, отключение, удаление).';
    }
  }
}

class AuthUser {
  final int id;
  final String username;
  final String displayName;
  final UserRole role;
  final bool active;
  final String createdAt;

  const AuthUser({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    this.active = true,
    this.createdAt = '',
  });

  factory AuthUser.fromJson(Map<String, dynamic> json) => AuthUser(
        id: (json['id'] as num?)?.toInt() ?? 0,
        username: json['username'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
        role: UserRole.fromServer(json['role'] as String?),
        active: json['active'] as bool? ?? true,
        createdAt: json['createdAt'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'displayName': displayName,
        'role': role.serverValue,
        'active': active,
        'createdAt': createdAt,
      };
}

/// Глобальное состояние сессии и настроек сервера.
///
/// Если пользователь не вошёл (локальный режим), приложение работает как раньше —
/// все данные хранятся только на устройстве и все действия разрешены.
/// После входа права ограничиваются ролью пользователя на сервере.
class AuthService extends ChangeNotifier {
  AuthService._();

  static final AuthService instance = AuthService._();

  static const String prefsServerUrlKey = 'rockarea_server_url';
  static const String prefsTokenKey = 'rockarea_auth_token';
  static const String prefsUserKey = 'rockarea_auth_user';

  String _serverUrl = '';
  String? _token;
  AuthUser? _user;
  bool _initialized = false;

  String get serverUrl => _serverUrl;
  String? get token => _token;
  AuthUser? get user => _user;
  bool get initialized => _initialized;

  bool get isLoggedIn => _token != null && _token!.isNotEmpty && _user != null;
  bool get isLocalMode => !isLoggedIn;
  UserRole? get role => _user?.role;

  /// Редактирование архивных записей и партий. В локальном режиме — разрешено.
  bool get canEditData => !isLoggedIn || _user!.role != UserRole.viewer;

  /// Удаление данных. В локальном режиме — разрешено, иначе только администратор.
  bool get canDeleteData => !isLoggedIn || _user!.role == UserRole.admin;

  /// Управление пользователями — только администратор.
  bool get canManageUsers => isLoggedIn && _user!.role == UserRole.admin;

  /// Отправка данных на сервер — инженер и администратор.
  bool get canPushToServer => isLoggedIn && _user!.role != UserRole.viewer;

  /// Загрузка данных с сервера — любой авторизованный пользователь.
  bool get canPullFromServer => isLoggedIn;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = ApiClient.normalizeBaseUrl(prefs.getString(prefsServerUrlKey) ?? '');
    _token = prefs.getString(prefsTokenKey);
    final rawUser = prefs.getString(prefsUserKey);
    if (rawUser != null && rawUser.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawUser);
        if (decoded is Map<String, dynamic>) {
          _user = AuthUser.fromJson(decoded);
        }
      } catch (_) {
        _user = null;
      }
    }
    if (_user == null) _token = null;
    _initialized = true;
    notifyListeners();
  }

  /// Клиент API с текущими адресом сервера и токеном.
  ApiClient get client => ApiClient(baseUrl: _serverUrl, token: _token);

  Future<void> setServerUrl(String raw) async {
    final normalized = ApiClient.normalizeBaseUrl(raw);
    if (normalized == _serverUrl) return;
    _serverUrl = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsServerUrlKey, _serverUrl);
    notifyListeners();
  }

  Future<void> register({
    required String username,
    required String password,
    String displayName = '',
  }) async {
    _ensureServerUrl();
    final api = ApiClient(baseUrl: _serverUrl);
    final data = await api.post(
      '/api/auth/register',
      auth: false,
      body: {
        'username': username.trim(),
        'password': password,
        'displayName': displayName.trim(),
      },
    );
    await _applySession(data);
  }

  Future<void> login({required String username, required String password}) async {
    _ensureServerUrl();
    final api = ApiClient(baseUrl: _serverUrl);
    final data = await api.post(
      '/api/auth/login',
      auth: false,
      body: {'username': username.trim(), 'password': password},
    );
    await _applySession(data);
  }

  Future<AuthUser> refreshMe() async {
    if (!isLoggedIn) {
      throw const ApiException(401, 'Вы не вошли в аккаунт');
    }
    try {
      final data = await client.get('/api/auth/me');
      final rawUser = data['user'];
      if (rawUser is! Map<String, dynamic>) {
        throw const ApiException(0, 'Некорректный ответ сервера');
      }
      _user = AuthUser.fromJson(rawUser);
      await _persist();
      notifyListeners();
      return _user!;
    } on ApiException catch (e) {
      if (e.isUnauthorized) {
        await clearLocalSession();
      }
      rethrow;
    }
  }

  Future<void> logout() async {
    if (_token != null && _token!.isNotEmpty && _serverUrl.isNotEmpty) {
      try {
        await client.post('/api/auth/logout');
      } catch (_) {
        // Сервер может быть недоступен — локально сессию всё равно закрываем.
      }
    }
    await clearLocalSession();
  }

  /// Сбрасывает токен и пользователя локально (без обращения к серверу).
  Future<void> clearLocalSession() async {
    _token = null;
    _user = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsTokenKey);
    await prefs.remove(prefsUserKey);
    notifyListeners();
  }

  void _ensureServerUrl() {
    if (_serverUrl.isEmpty) {
      throw const ApiException(0, 'Сначала укажите адрес сервера');
    }
  }

  Future<void> _applySession(Map<String, dynamic> data) async {
    final rawToken = data['token'];
    final rawUser = data['user'];
    if (rawToken is! String || rawToken.isEmpty || rawUser is! Map<String, dynamic>) {
      throw const ApiException(0, 'Некорректный ответ сервера при авторизации');
    }
    _token = rawToken;
    _user = AuthUser.fromJson(rawUser);
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    if (_token != null) {
      await prefs.setString(prefsTokenKey, _token!);
    } else {
      await prefs.remove(prefsTokenKey);
    }
    if (_user != null) {
      await prefs.setString(prefsUserKey, jsonEncode(_user!.toJson()));
    } else {
      await prefs.remove(prefsUserKey);
    }
  }

  /// Только для тестов: сброс состояния в памяти.
  @visibleForTesting
  void resetForTests() {
    _serverUrl = '';
    _token = null;
    _user = null;
    _initialized = false;
  }

  /// Только для тестов: прямое заполнение сессии.
  @visibleForTesting
  void setSessionForTests({String serverUrl = 'http://127.0.0.1:8080', String? token, AuthUser? user}) {
    _serverUrl = serverUrl;
    _token = token;
    _user = user;
    _initialized = true;
    notifyListeners();
  }
}
