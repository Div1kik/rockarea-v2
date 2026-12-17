import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';
import 'auth_service.dart';
import 'hub_service.dart';

class PhotoboothPhoto {
  final File file;
  final String name; // имя файла с расширением
  final String cipher; // имя без расширения — шифр
  final int modifiedMs;

  const PhotoboothPhoto({
    required this.file,
    required this.name,
    required this.cipher,
    required this.modifiedMs,
  });
}

class PhotoboothUploadResult {
  int uploaded = 0;
  int skipped = 0;
  String message = '';
}

/// Сервис модуля «Фотобудка»:
///   * текущий шифр, отображаемый на экране ПК (через сервер);
///   * локальное хранение обработанных фото (папка «Фотобудка»);
///   * отправка фото на сервер в отдельную папку хаба «Фотобудка».
class PhotoboothService {
  static const String folderName = 'Фотобудка';
  static const String batchTitle = 'Фотобудка';
  static const String sourceKeyPrefix = 'photobooth:';

  static ApiClient _client() {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn) {
      throw const ApiException(401, 'Требуется вход в аккаунт');
    }
    return auth.client;
  }

  /// Шифр, показанный на экране ПК (пустая строка, если не задан).
  static Future<String> fetchScreenCipher() async {
    final data = await _client().get('/api/photobooth/screen');
    final screen = data['screen'];
    if (screen is Map) return (screen['cipher'] as String? ?? '').trim();
    return '';
  }

  /// Установить шифр на «экране Фотобудки» (инженер/администратор).
  static Future<String> pushScreenCipher(String cipher) async {
    final trimmed = cipher.trim();
    if (trimmed.isEmpty) {
      throw const ApiException(400, 'Шифр не может быть пустым');
    }
    final data = await _client().put('/api/photobooth/screen', body: {'cipher': trimmed});
    final screen = data['screen'];
    if (screen is Map && screen['cipher'] is String) return (screen['cipher'] as String).trim();
    return trimmed;
  }

  static String sanitizeFileName(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), '_').replaceAll(RegExp(r'\s+'), '_');
    if (s.isEmpty) s = 'без_шифра';
    return s;
  }

  /// Локальная папка «Фотобудка» для готовых снимков.
  static Future<Directory> localDir() async {
    if (!kIsWeb && Platform.isAndroid) {
      final candidates = [
        Directory('/storage/emulated/0/Documents/RockArea/$folderName'),
        Directory('/storage/emulated/0/Download/RockArea/$folderName'),
      ];
      for (final d in candidates) {
        try {
          if (!await d.exists()) await d.create(recursive: true);
          return d;
        } catch (_) {
          // нет доступа — пробуем следующий путь
        }
      }
      final base = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      final d = Directory('${base.path}/RockArea/$folderName');
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    }
    final base = await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}/RockArea/$folderName');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Сохраняет обработанный снимок с именем по шифру.
  /// Если файл с таким шифром уже есть — добавляет суффикс _2, _3, ...
  static Future<File> saveResult(Uint8List bytes, String cipher) async {
    final dir = await localDir();
    final safe = sanitizeFileName(cipher);
    File file = File('${dir.path}${Platform.pathSeparator}$safe.jpg');
    int suffix = 2;
    while (await file.exists()) {
      file = File('${dir.path}${Platform.pathSeparator}${safe}_$suffix.jpg');
      suffix++;
    }
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static Future<List<PhotoboothPhoto>> listLocalPhotos() async {
    try {
      final dir = await localDir();
      final out = <PhotoboothPhoto>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        if (!(lower.endsWith('.jpg') || lower.endsWith('.jpeg') || lower.endsWith('.png'))) continue;
        final name = entity.path.replaceAll('\\', '/').split('/').last;
        final dot = name.lastIndexOf('.');
        final cipher = dot > 0 ? name.substring(0, dot) : name;
        final stat = await entity.stat();
        out.add(PhotoboothPhoto(
          file: entity,
          name: name,
          cipher: cipher,
          modifiedMs: stat.modified.millisecondsSinceEpoch,
        ));
      }
      out.sort((a, b) => b.modifiedMs.compareTo(a.modifiedMs));
      return out;
    } catch (_) {
      return [];
    }
  }

  static Future<void> deleteLocal(PhotoboothPhoto photo) async {
    try {
      if (await photo.file.exists()) await photo.file.delete();
    } catch (_) {
      // ignore
    }
  }

  /// Находит/создаёт в хабе папку «Фотобудка» и партию «Фотобудка».
  static Future<({HubFolder folder, HubBatch batch})> ensureHubTarget() async {
    final folders = await HubService.listFolders();
    HubFolder? folder;
    for (final f in folders) {
      if (f.name.trim().toLowerCase() == folderName.toLowerCase()) {
        folder = f;
        break;
      }
    }
    folder ??= await HubService.createFolder(
      name: folderName,
      description: 'Снимки из модуля «Фотобудка» (обработанные кадры с подложкой)',
    );

    final batches = await HubService.listBatches(folder.id);
    HubBatch? batch;
    for (final b in batches) {
      if (b.title.trim().toLowerCase() == batchTitle.toLowerCase()) {
        batch = b;
        break;
      }
    }
    batch ??= await HubService.createBatch(
      folderId: folder.id,
      title: batchTitle,
      note: 'Автоматическая папка модуля «Фотобудка»',
    );
    return (folder: folder, batch: batch);
  }

  /// Отправляет все локальные фото Фотобудки в хаб → папка «Фотобудка».
  /// Уже загруженные (по sourceKey) пропускаются.
  static Future<PhotoboothUploadResult> uploadAllToHub() async {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn) {
      throw const ApiException(401, 'Требуется вход в аккаунт');
    }
    if (!auth.canPushToServer) {
      throw const ApiException(403, 'Отправка на сервер доступна ролям «Инженер» и «Администратор»');
    }
    final result = PhotoboothUploadResult();
    final photos = await listLocalPhotos();
    if (photos.isEmpty) {
      result.message = 'Нет фотографий для отправки';
      return result;
    }
    final target = await ensureHubTarget();
    final existing = await HubService.listPhotos(target.batch.id);
    final existingKeys = existing
        .map((p) => p.sourceKey)
        .where((k) => k.isNotEmpty)
        .toSet();

    final errors = <String>[];
    for (final ph in photos) {
      final key = '$sourceKeyPrefix${ph.name}';
      if (existingKeys.contains(key)) {
        result.skipped++;
        continue;
      }
      try {
        final bytes = await ph.file.readAsBytes();
        if (bytes.isEmpty) {
          result.skipped++;
          continue;
        }
        await HubService.uploadPhoto(
          batch: target.batch,
          bytes: bytes,
          fileName: ph.name,
          caption: ph.cipher,
          cipher: ph.cipher,
          sourceKey: key,
        );
        existingKeys.add(key);
        result.uploaded++;
      } on ApiException catch (e) {
        if (e.isUnauthorized) rethrow;
        errors.add('${ph.name}: ${e.message}');
      }
    }
    final base = 'Отправлено в «$folderName»: ${result.uploaded}, уже были: ${result.skipped}';
    result.message = errors.isEmpty ? base : '$base\n${errors.join('\n')}';
    return result;
  }
}
