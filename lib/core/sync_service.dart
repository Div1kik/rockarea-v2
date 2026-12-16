import '../features/batch_routing/batch_routing_screen.dart';
import 'api_client.dart';
import 'archive_service.dart';
import 'auth_service.dart';
import 'hub_migration.dart';

/// Детали конфликта при отправке: локальная версия против серверной.
class SyncConflictDetail {
  final String collection;
  final String itemId;
  final String title;
  final Map<String, dynamic> localPayload;
  final Map<String, dynamic> serverItem;

  const SyncConflictDetail({
    required this.collection,
    required this.itemId,
    required this.title,
    required this.localPayload,
    required this.serverItem,
  });

  String get serverAuthor {
    final name = serverItem['updatedByName'] as String?;
    final username = serverItem['updatedByUsername'] as String?;
    if ((name ?? '').isNotEmpty && (username ?? '').isNotEmpty) return '$name (@$username)';
    if ((name ?? '').isNotEmpty) return name!;
    if ((username ?? '').isNotEmpty) return '@$username';
    return 'неизвестно';
  }

  String get serverTimeLabel {
    final ms = (serverItem['serverAt'] as num?)?.toInt() ?? 0;
    if (ms <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(dt.day)}.${two(dt.month)}.${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
  }
}

/// Запись о последнем изменении на сервере (для экрана «История изменений»).
class ServerChangeEntry {
  final String collection;
  final String itemId;
  final String title;
  final String author;
  final String username;
  final int updatedAtMs;
  final int serverAt;

  const ServerChangeEntry({
    required this.collection,
    required this.itemId,
    required this.title,
    required this.author,
    required this.username,
    required this.updatedAtMs,
    required this.serverAt,
  });

  String get collectionLabel =>
      collection == SyncService.collectionProjects ? 'Партия' : 'Журнал';

  String get timeLabel {
    final ms = serverAt > 0 ? serverAt : updatedAtMs;
    if (ms <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(dt.day)}.${two(dt.month)}.${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
  }
}

/// Результат одной операции синхронизации.
class SyncReport {
  int pushed = 0;
  int pulled = 0;
  int deletedLocally = 0;
  int skipped = 0;
  int conflicts = 0;
  int failed = 0;
  int hubImportedBatches = 0;
  int hubUploadedPhotos = 0;
  final List<String> messages = <String>[];
  final List<SyncConflictDetail> conflictDetails = <SyncConflictDetail>[];

  bool get hasProblems => conflicts > 0 || failed > 0;

  String get summary =>
      'Отправлено: $pushed · Загружено: $pulled · Удалено локально: $deletedLocally · '
      'Пропущено (локально новее): $skipped · Конфликтов: $conflicts · Ошибок: $failed'
      '${hubImportedBatches > 0 || hubUploadedPhotos > 0 ? ' · Хаб: $hubImportedBatches парт., $hubUploadedPhotos фото' : ''}';
}

/// Соответствие:
///   коллекция batch_projects  <->  BatchRoutingStorage (партии/пробы)
///   коллекция test_records    <->  ArchiveService (журнал испытаний)
///
/// Конфликты разрешаются по updatedAtMs (побеждает более новая версия).
/// Удалённые на сервере объекты хранятся как tombstone (`deleted: true`) и
/// удаляются локально при следующей загрузке.
class SyncService {
  static const String collectionProjects = 'batch_projects';
  static const String collectionRecords = 'test_records';

  /// Отправляет локальные партии и записи архива на сервер.
  /// Требует роль engineer или admin.
  static Future<SyncReport> pushAll() async {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn) {
      throw const ApiException(401, 'Требуется вход в аккаунт');
    }
    if (!auth.canPushToServer) {
      throw const ApiException(403, 'Роль «Наблюдатель»: отправка данных на сервер недоступна');
    }
    final client = auth.client;
    final report = SyncReport();

    final projects = await BatchRoutingStorage.getProjects();
    for (final project in projects) {
      try {
        await client.put(
          '/api/collections/$collectionProjects/${Uri.encodeComponent(project.id)}',
          body: {
            'payload': project.toJson(),
            'updatedAtMs': project.updatedAtMs,
          },
        );
        report.pushed++;
      } on ApiException catch (e) {
        if (e.isUnauthorized) rethrow;
        if (e.isConflict) {
          report.conflicts++;
          report.messages.add('Конфликт: партия «${project.displayBatchName}» — на сервере более новая версия');
          final serverItem = e.body?['item'];
          if (serverItem is Map) {
            report.conflictDetails.add(SyncConflictDetail(
              collection: collectionProjects,
              itemId: project.id,
              title: 'Партия «${project.displayBatchName}»',
              localPayload: project.toJson(),
              serverItem: Map<String, dynamic>.from(serverItem),
            ));
          }
        } else {
          report.failed++;
          report.messages.add('Ошибка отправки партии «${project.displayBatchName}»: ${e.message}');
        }
      }
    }

    final records = await ArchiveService.getRecords();
    for (final record in records) {
      try {
        await client.put(
          '/api/collections/$collectionRecords/${Uri.encodeComponent(record.id)}',
          body: {
            'payload': record.toJson(),
            'updatedAtMs': record.updatedAtMs > 0 ? record.updatedAtMs : DateTime.now().millisecondsSinceEpoch,
          },
        );
        report.pushed++;
      } on ApiException catch (e) {
        if (e.isUnauthorized) rethrow;
        if (e.isConflict) {
          report.conflicts++;
          report.messages.add('Конфликт: запись «${record.id}» — на сервере более новая версия');
          final serverItem = e.body?['item'];
          if (serverItem is Map) {
            report.conflictDetails.add(SyncConflictDetail(
              collection: collectionRecords,
              itemId: record.id,
              title: 'Запись «${record.id}»',
              localPayload: record.toJson(),
              serverItem: Map<String, dynamic>.from(serverItem),
            ));
          }
        } else {
          report.failed++;
          report.messages.add('Ошибка отправки записи «${record.id}»: ${e.message}');
        }
      }
    }

    // Настраиваемая автоотгрузка новых локальных партий в хаб (если выбрана папка).
    try {
      final hubResult = await HubMigration.autoImport();
      if (hubResult != null && !hubResult.isEmpty) {
        report.hubImportedBatches += hubResult.importedBatches;
        report.hubUploadedPhotos += hubResult.uploadedPhotos;
        report.messages.add('Хаб: ${hubResult.summary}');
      }
    } on ApiException catch (e) {
      report.messages.add('Хаб (автоотгрузка): ${e.message}');
    }

    return report;
  }

  /// Принудительно записать версию поверх серверной (решение руководителя при конфликте).
  static Future<void> forcePutItem(String collection, String itemId, Map<String, dynamic> payload) async {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn || !auth.canPushToServer) {
      throw const ApiException(403, 'Недостаточно прав');
    }
    final client = auth.client;
    // Берём серверную метку времени и делаем свою версию новее неё.
    int serverMs = 0;
    try {
      final existing = await client.get('/api/collections/$collection/${Uri.encodeComponent(itemId)}');
      final item = existing['item'];
      if (item is Map) serverMs = (item['updatedAtMs'] as num?)?.toInt() ?? 0;
    } on ApiException {
      // объекта уже нет — отправим как есть
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final newMs = [nowMs, serverMs + 1000].reduce((a, b) => a > b ? a : b);
    await client.put(
      '/api/collections/$collection/${Uri.encodeComponent(itemId)}',
      body: {'payload': payload, 'updatedAtMs': newMs},
    );
  }

  /// Последние изменения на сервере (кто и когда) по партиям и журналу.
  static Future<List<ServerChangeEntry>> fetchRecentChanges({int limit = 12}) async {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn) return [];
    final client = auth.client;
    final out = <ServerChangeEntry>[];
    for (final collection in [collectionProjects, collectionRecords]) {
      try {
        final data = await client.get('/api/collections/$collection');
        final items = data['items'];
        if (items is! List) continue;
        for (final raw in items) {
          if (raw is! Map) continue;
          final item = Map<String, dynamic>.from(raw);
          if (item['deleted'] == true) continue;
          final payload = item['payload'] is Map ? Map<String, dynamic>.from(item['payload'] as Map) : <String, dynamic>{};
          final id = item['id'] as String? ?? '';
          final title = (payload['title'] as String?)?.trim().isNotEmpty == true
              ? payload['title'] as String
              : (payload['id'] as String?) ?? id;
          out.add(ServerChangeEntry(
            collection: collection,
            itemId: id,
            title: title,
            author: item['updatedByName'] as String? ?? '',
            username: item['updatedByUsername'] as String? ?? '',
            updatedAtMs: (item['updatedAtMs'] as num?)?.toInt() ?? 0,
            serverAt: (item['serverAt'] as num?)?.toInt() ?? 0,
          ));
        }
      } on ApiException {
        // коллекция может быть пустой/недоступной — пропускаем
      }
    }
    out.sort((a, b) => b.serverAt.compareTo(a.serverAt));
    return out.take(limit).toList();
  }

  /// Загружает партии и записи с сервера, обновляя только более старые локальные версии.
  /// Доступно любой авторизованной роли (включая viewer).
  static Future<SyncReport> pullAll() async {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn) {
      throw const ApiException(401, 'Требуется вход в аккаунт');
    }
    final client = auth.client;
    final report = SyncReport();

    // --- партии ---
    final projectsResponse = await client.get('/api/collections/$collectionProjects');
    final projectItems = projectsResponse['items'];
    if (projectItems is List) {
      final localProjects = await BatchRoutingStorage.getProjects();
      final localById = <String, BatchRoutingProject>{
        for (final p in localProjects) p.id: p,
      };
      for (final raw in projectItems) {
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final id = item['id'] as String? ?? '';
        if (id.isEmpty) continue;
        final deleted = item['deleted'] == true;
        final serverMs = (item['updatedAtMs'] as num?)?.toInt() ?? 0;
        final local = localById[id];

        if (deleted) {
          if (local != null && local.updatedAtMs <= serverMs) {
            await BatchRoutingStorage.deleteProject(id);
            report.deletedLocally++;
          }
          continue;
        }
        if (local != null && local.updatedAtMs >= serverMs) {
          report.skipped++;
          continue;
        }
        final payloadRaw = item['payload'];
        if (payloadRaw is! Map) continue;
        final payload = Map<String, dynamic>.from(payloadRaw);
        payload['updatedAtMs'] = serverMs;
        final project = BatchRoutingProject.fromJson(payload);
        await BatchRoutingStorage.saveProject(project, updatedAtMsOverride: serverMs);
        report.pulled++;
      }
    }

    // --- записи журнала ---
    final recordsResponse = await client.get('/api/collections/$collectionRecords');
    final recordItems = recordsResponse['items'];
    if (recordItems is List) {
      final localRecords = await ArchiveService.getRecords();
      final localById = <String, TestRecord>{
        for (final r in localRecords) r.id: r,
      };
      for (final raw in recordItems) {
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final id = item['id'] as String? ?? '';
        if (id.isEmpty) continue;
        final deleted = item['deleted'] == true;
        final serverMs = (item['updatedAtMs'] as num?)?.toInt() ?? 0;
        final local = localById[id];

        if (deleted) {
          if (local != null && local.updatedAtMs <= serverMs) {
            await ArchiveService.deleteRecord(id);
            report.deletedLocally++;
          }
          continue;
        }
        if (local != null && local.updatedAtMs >= serverMs) {
          report.skipped++;
          continue;
        }
        final payloadRaw = item['payload'];
        if (payloadRaw is! Map) continue;
        final payload = Map<String, dynamic>.from(payloadRaw);
        payload['updatedAtMs'] = serverMs;
        final record = TestRecord.fromJson(payload);
        await ArchiveService.saveRecord(record, updatedAtMsOverride: serverMs);
        report.pulled++;
      }
    }

    return report;
  }
}
