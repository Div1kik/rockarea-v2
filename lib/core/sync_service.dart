import '../features/batch_routing/batch_routing_screen.dart';
import 'api_client.dart';
import 'archive_service.dart';
import 'auth_service.dart';

/// Результат одной операции синхронизации.
class SyncReport {
  int pushed = 0;
  int pulled = 0;
  int deletedLocally = 0;
  int skipped = 0;
  int conflicts = 0;
  int failed = 0;
  final List<String> messages = <String>[];

  bool get hasProblems => conflicts > 0 || failed > 0;

  String get summary =>
      'Отправлено: $pushed · Загружено: $pulled · Удалено локально: $deletedLocally · '
      'Пропущено (локально новее): $skipped · Конфликтов: $conflicts · Ошибок: $failed';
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
        } else {
          report.failed++;
          report.messages.add('Ошибка отправки записи «${record.id}»: ${e.message}');
        }
      }
    }

    return report;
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
