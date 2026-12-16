import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'auth_service.dart';

/// Папка хаба (например, «Объект-1», «Партия-1»).
class HubFolder {
  final String id;
  String name;
  String description;
  final int createdAtMs;
  int updatedAtMs;

  HubFolder({
    required this.id,
    required this.name,
    this.description = '',
    int? createdAtMs,
    this.updatedAtMs = 0,
  }) : createdAtMs = createdAtMs ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
      };

  factory HubFolder.fromItem(String id, Map<String, dynamic> p) => HubFolder(
        id: id,
        name: (p['name'] as String? ?? '').trim(),
        description: p['description'] as String? ?? '',
        createdAtMs: (p['createdAtMs'] as num?)?.toInt(),
        updatedAtMs: (p['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// Партия внутри папки хаба.
class HubBatch {
  final String id;
  String folderId;
  String title;
  String note;
  final int createdAtMs;
  int updatedAtMs;

  /// Связь с локальной партией приложения (если партия импортирована из «Проработки партии»).
  String sourceProjectId;
  String summaryFileId;
  String summaryFileName;

  HubBatch({
    required this.id,
    required this.folderId,
    required this.title,
    this.note = '',
    int? createdAtMs,
    this.updatedAtMs = 0,
    this.sourceProjectId = '',
    this.summaryFileId = '',
    this.summaryFileName = '',
  }) : createdAtMs = createdAtMs ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
        'id': id,
        'folderId': folderId,
        'title': title,
        'note': note,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
        'sourceProjectId': sourceProjectId,
        'summaryFileId': summaryFileId,
        'summaryFileName': summaryFileName,
      };

  factory HubBatch.fromItem(String id, Map<String, dynamic> p) => HubBatch(
        id: id,
        folderId: p['folderId'] as String? ?? '',
        title: (p['title'] as String? ?? '').trim(),
        note: p['note'] as String? ?? '',
        createdAtMs: (p['createdAtMs'] as num?)?.toInt(),
        updatedAtMs: (p['updatedAtMs'] as num?)?.toInt() ?? 0,
        sourceProjectId: p['sourceProjectId'] as String? ?? '',
        summaryFileId: p['summaryFileId'] as String? ?? '',
        summaryFileName: p['summaryFileName'] as String? ?? '',
      );
}

/// Фотография с обязательной подписью.
class HubPhoto {
  final String id;
  String batchId;
  String folderId;
  final String fileId;
  String caption;
  String author;
  final String createdAt;
  int updatedAtMs;

  /// Шифр испытания/образца, к которому относится фото (если известно).
  String cipher;

  /// Ключ источника для миграции локальных фото (probeId/sampleNo),
  /// чтобы повторный импорт не создавал дубликаты.
  String sourceKey;

  HubPhoto({
    required this.id,
    required this.batchId,
    required this.folderId,
    required this.fileId,
    required this.caption,
    this.author = '',
    this.createdAt = '',
    this.updatedAtMs = 0,
    this.cipher = '',
    this.sourceKey = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'batchId': batchId,
        'folderId': folderId,
        'fileId': fileId,
        'caption': caption,
        'author': author,
        'createdAt': createdAt,
        'updatedAtMs': updatedAtMs,
        'cipher': cipher,
        'sourceKey': sourceKey,
      };

  factory HubPhoto.fromItem(String id, Map<String, dynamic> p) => HubPhoto(
        id: id,
        batchId: p['batchId'] as String? ?? '',
        folderId: p['folderId'] as String? ?? '',
        fileId: p['fileId'] as String? ?? '',
        caption: p['caption'] as String? ?? '',
        author: p['author'] as String? ?? '',
        createdAt: p['createdAt'] as String? ?? '',
        updatedAtMs: (p['updatedAtMs'] as num?)?.toInt() ?? 0,
        cipher: p['cipher'] as String? ?? '',
        sourceKey: p['sourceKey'] as String? ?? '',
      );
}

/// Настройки хаба на устройстве (хранятся в SharedPreferences).
class HubSettings {
  static const String autoFolderKey = 'rockarea_hub_auto_folder_id';

  static Future<String> getAutoFolderId() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(autoFolderKey) ?? '').trim();
  }

  static Future<void> setAutoFolderId(String folderId) async {
    final prefs = await SharedPreferences.getInstance();
    if (folderId.trim().isEmpty) {
      await prefs.remove(autoFolderKey);
    } else {
      await prefs.setString(autoFolderKey, folderId.trim());
    }
  }
}

/// Работа с хабом лаборатории на сервере RockArea.
/// Метаданные (папки, партии, фото с подписями) хранятся в коллекциях
/// hub_folders / hub_batches / hub_photos, сами изображения — в /api/files.
class HubService {
  static const String collectionFolders = 'hub_folders';
  static const String collectionBatches = 'hub_batches';
  static const String collectionPhotos = 'hub_photos';

  static ApiClient _client() {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn) {
      throw const ApiException(401, 'Требуется вход в аккаунт (хаб работает через сервер)');
    }
    return auth.client;
  }

  static String _newId(String prefix) =>
      '${prefix}_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(0xFFFF).toRadixString(16)}';

  static Future<List<Map<String, dynamic>>> _listItems(String collection) async {
    final data = await _client().get('/api/collections/$collection');
    final raw = data['items'];
    final out = <Map<String, dynamic>>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
    }
    return out;
  }

  static Future<Map<String, dynamic>> _putItem(
    String collection,
    String id,
    Map<String, dynamic> payload,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    payload['updatedAtMs'] = now;
    final data = await _client().put(
      '/api/collections/$collection/${Uri.encodeComponent(id)}',
      body: {'payload': payload, 'updatedAtMs': now},
    );
    final item = data['item'];
    return item is Map ? Map<String, dynamic>.from(item) : <String, dynamic>{};
  }

  // --- папки ---

  static Future<List<HubFolder>> listFolders() async {
    final items = await _listItems(collectionFolders);
    final out = <HubFolder>[];
    for (final item in items) {
      final id = item['id'] as String? ?? '';
      if (id.isEmpty || item['deleted'] == true) continue;
      final payload = item['payload'];
      if (payload is! Map) continue;
      out.add(HubFolder.fromItem(id, Map<String, dynamic>.from(payload)));
    }
    out.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    return out;
  }

  static Future<HubFolder> createFolder({required String name, String description = ''}) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw const ApiException(400, 'Укажите название папки');
    final folder = HubFolder(
      id: _newId('folder'),
      name: trimmed,
      description: description.trim(),
    );
    await _putItem(collectionFolders, folder.id, folder.toJson());
    return folder;
  }

  static Future<void> renameFolder(HubFolder folder, {String? name, String? description}) async {
    if (name != null) {
      final trimmed = name.trim();
      if (trimmed.isEmpty) throw const ApiException(400, 'Укажите название папки');
      folder.name = trimmed;
    }
    if (description != null) folder.description = description.trim();
    await _putItem(collectionFolders, folder.id, folder.toJson());
  }

  static Future<void> deleteFolder(HubFolder folder) async {
    await _client().delete('/api/collections/$collectionFolders/${Uri.encodeComponent(folder.id)}');
  }

  // --- партии ---

  static Future<List<HubBatch>> listBatches(String folderId) async {
    final items = await _listItems(collectionBatches);
    final out = <HubBatch>[];
    for (final item in items) {
      final id = item['id'] as String? ?? '';
      if (id.isEmpty || item['deleted'] == true) continue;
      final payload = item['payload'];
      if (payload is! Map) continue;
      final batch = HubBatch.fromItem(id, Map<String, dynamic>.from(payload));
      if (batch.folderId != folderId) continue;
      out.add(batch);
    }
    out.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    return out;
  }

  static Future<HubBatch> createBatch({
    required String folderId,
    required String title,
    String note = '',
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) throw const ApiException(400, 'Укажите название партии');
    final batch = HubBatch(
      id: _newId('batch'),
      folderId: folderId,
      title: trimmed,
      note: note.trim(),
    );
    await _putItem(collectionBatches, batch.id, batch.toJson());
    return batch;
  }

  static Future<void> updateBatch(HubBatch batch) async {
    await _putItem(collectionBatches, batch.id, batch.toJson());
  }

  static Future<void> deleteBatch(HubBatch batch) async {
    await _client().delete('/api/collections/$collectionBatches/${Uri.encodeComponent(batch.id)}');
  }

  // --- фото ---

  static Future<List<HubPhoto>> listPhotos(String batchId) async {
    final items = await _listItems(collectionPhotos);
    final out = <HubPhoto>[];
    for (final item in items) {
      final id = item['id'] as String? ?? '';
      if (id.isEmpty || item['deleted'] == true) continue;
      final payload = item['payload'];
      if (payload is! Map) continue;
      final photo = HubPhoto.fromItem(id, Map<String, dynamic>.from(payload));
      if (photo.batchId != batchId) continue;
      out.add(photo);
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  static String _guessContentType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    if (lower.endsWith('.heic')) return 'image/heic';
    return 'image/jpeg';
  }

  /// Загружает произвольный файл в файловое хранилище сервера и возвращает fileId.
  static Future<String> uploadFileBytes({
    required List<int> bytes,
    required String fileName,
    String? contentType,
  }) async {
    if (bytes.isEmpty) {
      throw const ApiException(400, 'Пустой файл');
    }
    final fileId = _newId('img');
    await _client().putBytes(
      '/api/files/$fileId',
      bytes,
      contentType: contentType ?? _guessContentType(fileName),
    );
    return fileId;
  }

  /// Загружает фото в файловое хранилище и создаёт запись с обязательной подписью.
  static Future<HubPhoto> uploadPhoto({
    required HubBatch batch,
    required List<int> bytes,
    required String fileName,
    required String caption,
    String cipher = '',
    String sourceKey = '',
  }) async {
    final trimmed = caption.trim();
    if (trimmed.isEmpty) {
      throw const ApiException(400, 'Подпись к фотографии обязательна');
    }
    final fileId = await uploadFileBytes(bytes: bytes, fileName: fileName);
    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final auth = AuthService.instance;
    final photo = HubPhoto(
      id: _newId('photo'),
      batchId: batch.id,
      folderId: batch.folderId,
      fileId: fileId,
      caption: trimmed,
      author: auth.user?.displayName.isNotEmpty == true ? auth.user!.displayName : (auth.user?.username ?? ''),
      createdAt: stamp,
      cipher: cipher,
      sourceKey: sourceKey,
    );
    photo.updatedAtMs = now.millisecondsSinceEpoch;
    await _putItem(collectionPhotos, photo.id, photo.toJson());
    return photo;
  }

  static Future<List<int>> downloadPhoto(String fileId) =>
      _client().getBytes('/api/files/${Uri.encodeComponent(fileId)}');

  static Future<void> updateCaption(HubPhoto photo, String caption) async {
    final trimmed = caption.trim();
    if (trimmed.isEmpty) {
      throw const ApiException(400, 'Подпись к фотографии обязательна');
    }
    photo.caption = trimmed;
    await _putItem(collectionPhotos, photo.id, photo.toJson());
  }

  static Future<void> deletePhoto(HubPhoto photo) async {
    final client = _client();
    await client.delete('/api/collections/$collectionPhotos/${Uri.encodeComponent(photo.id)}');
    try {
      await client.delete('/api/files/${Uri.encodeComponent(photo.fileId)}');
    } on ApiException {
      // Файл мог остаться (например, инженер удаляет не свой файл) — запись уже скрыта.
    }
  }
}
