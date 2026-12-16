import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Ошибка запроса к серверу RockArea.
class ApiException implements Exception {
  final int statusCode;
  final String message;
  final Map<String, dynamic>? body;

  const ApiException(this.statusCode, this.message, {this.body});

  /// statusCode == 0 — сервер недоступен / таймаут / некорректный адрес.
  bool get isNetworkError => statusCode == 0;
  bool get isUnauthorized => statusCode == 401;
  bool get isForbidden => statusCode == 403;
  bool get isConflict => statusCode == 409;

  @override
  String toString() => message;
}

/// Минимальный HTTP/JSON клиент на dart:io (без внешних зависимостей).
class ApiClient {
  String baseUrl;
  String? token;

  ApiClient({required String baseUrl, this.token}) : baseUrl = normalizeBaseUrl(baseUrl);

  /// Приводит адрес сервера к виду `http://host:port` без хвостового слэша.
  static String normalizeBaseUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return '';
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (baseUrl.isEmpty) {
      throw const ApiException(0, 'Не указан адрес сервера');
    }
    final Uri uri;
    try {
      uri = Uri.parse('$baseUrl$path');
    } on FormatException {
      throw const ApiException(0, 'Некорректный адрес сервера');
    }

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (auth && token != null && token!.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = encoded.length;
        request.add(encoded);
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decodeStream(response).timeout(timeout);
      Map<String, dynamic>? data;
      if (text.isNotEmpty) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map<String, dynamic>) data = decoded;
        } on FormatException {
          data = null;
        }
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final serverMessage = data?['error'];
        final message = serverMessage is String && serverMessage.isNotEmpty
            ? serverMessage
            : 'Ошибка сервера (HTTP ${response.statusCode})';
        throw ApiException(response.statusCode, message, body: data);
      }
      return data ?? <String, dynamic>{};
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(0, 'Сервер не отвечает (превышено время ожидания)');
    } on SocketException catch (e) {
      throw ApiException(0, 'Нет связи с сервером: ${e.message}');
    } on HandshakeException {
      throw const ApiException(0, 'Ошибка защищённого соединения (TLS)');
    } on HttpException catch (e) {
      throw ApiException(0, 'Ошибка HTTP: ${e.message}');
    } on ArgumentError {
      throw const ApiException(0, 'Некорректный адрес сервера');
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> get(String path, {bool auth = true}) =>
      request('GET', path, auth: auth);

  Future<Map<String, dynamic>> post(String path, {Map<String, dynamic>? body, bool auth = true}) =>
      request('POST', path, body: body, auth: auth);

  Future<Map<String, dynamic>> put(String path, {Map<String, dynamic>? body}) =>
      request('PUT', path, body: body);

  Future<Map<String, dynamic>> patch(String path, {Map<String, dynamic>? body}) =>
      request('PATCH', path, body: body);

  Future<Map<String, dynamic>> delete(String path) => request('DELETE', path);

  /// Скачивает бинарные данные (например, фото хаба).
  Future<List<int>> getBytes(String path, {Duration timeout = const Duration(seconds: 30)}) async {
    if (baseUrl.isEmpty) {
      throw const ApiException(0, 'Не указан адрес сервера');
    }
    final uri = Uri.parse('$baseUrl$path');
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.openUrl('GET', uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (token != null && token!.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final response = await request.close().timeout(timeout);
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        String message = 'Ошибка сервера (HTTP ${response.statusCode})';
        try {
          final decoded = jsonDecode(utf8.decode(bytes));
          if (decoded is Map<String, dynamic> && decoded['error'] is String) {
            message = decoded['error'] as String;
          }
        } catch (_) {
          // тело не JSON
        }
        throw ApiException(response.statusCode, message);
      }
      return bytes;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(0, 'Сервер не отвечает (превышено время ожидания)');
    } on SocketException catch (e) {
      throw ApiException(0, 'Нет связи с сервером: ${e.message}');
    } on HttpException catch (e) {
      throw ApiException(0, 'Ошибка HTTP: ${e.message}');
    } finally {
      client.close(force: true);
    }
  }

  /// Загружает бинарные данные (например, фото хаба) методом PUT.
  Future<Map<String, dynamic>> putBytes(
    String path,
    List<int> bytes, {
    String contentType = 'application/octet-stream',
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (baseUrl.isEmpty) {
      throw const ApiException(0, 'Не указан адрес сервера');
    }
    final uri = Uri.parse('$baseUrl$path');
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.openUrl('PUT', uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null && token!.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      request.headers.set(HttpHeaders.contentTypeHeader, contentType);
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close().timeout(timeout);
      final text = await utf8.decodeStream(response).timeout(timeout);
      Map<String, dynamic>? data;
      if (text.isNotEmpty) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map<String, dynamic>) data = decoded;
        } on FormatException {
          data = null;
        }
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final serverMessage = data?['error'];
        final message = serverMessage is String && serverMessage.isNotEmpty
            ? serverMessage
            : 'Ошибка сервера (HTTP ${response.statusCode})';
        throw ApiException(response.statusCode, message, body: data);
      }
      return data ?? <String, dynamic>{};
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(0, 'Сервер не отвечает (превышено время ожидания)');
    } on SocketException catch (e) {
      throw ApiException(0, 'Нет связи с сервером: ${e.message}');
    } on HttpException catch (e) {
      throw ApiException(0, 'Ошибка HTTP: ${e.message}');
    } finally {
      client.close(force: true);
    }
  }
}
