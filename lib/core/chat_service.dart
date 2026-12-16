import 'api_client.dart';
import 'auth_service.dart';

class ChatMessage {
  final int id;
  final int userId;
  final String username;
  final String displayName;
  final String text;
  final int createdAtMs;
  final String createdAt;

  const ChatMessage({
    required this.id,
    required this.userId,
    required this.username,
    required this.displayName,
    required this.text,
    required this.createdAtMs,
    required this.createdAt,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: (json['id'] as num?)?.toInt() ?? 0,
        userId: (json['userId'] as num?)?.toInt() ?? 0,
        username: json['username'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
        text: json['text'] as String? ?? '',
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
        createdAt: json['createdAt'] as String? ?? '',
      );

  String get timeLabel {
    if (createdAtMs <= 0) return createdAt;
    final dt = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    final now = DateTime.now();
    if (now.year == dt.year && now.month == dt.month && now.day == dt.day) {
      return '$hh:$mi';
    }
    return '$dd.$mm $hh:$mi';
  }
}

/// Встроенный чат сотрудников (хранится на сервере RockArea).
class ChatService {
  static ApiClient _client() {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn) {
      throw const ApiException(401, 'Требуется вход в аккаунт (чат работает через сервер)');
    }
    return auth.client;
  }

  /// Возвращает сообщения с id > [afterId] (по возрастанию).
  static Future<List<ChatMessage>> fetchMessages({int afterId = 0, int limit = 100}) async {
    final data = await _client().get('/api/chat?after=$afterId&limit=$limit');
    final raw = data['messages'];
    final out = <ChatMessage>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) out.add(ChatMessage.fromJson(Map<String, dynamic>.from(e)));
      }
    }
    return out;
  }

  static Future<ChatMessage> sendMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const ApiException(400, 'Сообщение не может быть пустым');
    }
    final data = await _client().post('/api/chat', body: {'text': trimmed});
    final msg = data['message'];
    if (msg is! Map) throw const ApiException(0, 'Некорректный ответ сервера');
    return ChatMessage.fromJson(Map<String, dynamic>.from(msg));
  }
}
