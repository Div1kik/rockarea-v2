import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/core/api_client.dart';
import 'package:rockarea/core/archive_service.dart';
import 'package:rockarea/core/auth_service.dart';
import 'package:rockarea/core/sync_service.dart';
import 'package:rockarea/features/batch_routing/batch_routing_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Сквозной тест «приложение <-> сервер»: запускает настоящий server/rockarea_server.py
/// на свободном порту и проверяет регистрацию, роли, отправку и загрузку данных.
void main() {
  Process? serverProcess;
  Directory? tempDir;
  late String baseUrl;
  var pythonAvailable = true;

  setUpAll(() async {
    try {
      final res = await Process.run('python', ['--version']);
      pythonAvailable = res.exitCode == 0;
    } catch (_) {
      pythonAvailable = false;
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AuthService.instance.resetForTests();
    await AuthService.instance.init();
    if (!pythonAvailable) return;

    // Свежий сервер и чистая БД для каждого теста.
    tempDir = await Directory.systemTemp.createTemp('rockarea_sync_test_');
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();

    final script = File('server/rockarea_server.py').absolute.path;
    serverProcess = await Process.start('python', [
      script,
      '--host',
      '127.0.0.1',
      '--port',
      '$port',
      '--db',
      '${tempDir!.path}${Platform.pathSeparator}test.db',
    ]);
    serverProcess!.stdout.drain<void>();
    serverProcess!.stderr.drain<void>();
    baseUrl = 'http://127.0.0.1:$port';

    final deadline = DateTime.now().add(const Duration(seconds: 15));
    var ready = false;
    while (DateTime.now().isBefore(deadline)) {
      try {
        await ApiClient(baseUrl: baseUrl).get('/api/health', auth: false);
        ready = true;
        break;
      } on ApiException {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    if (!ready) {
      throw StateError('Сервер RockArea не запустился на $baseUrl');
    }
  });

  tearDown(() async {
    AuthService.instance.resetForTests();
    serverProcess?.kill();
    serverProcess = null;
    if (tempDir != null && await tempDir!.exists()) {
      await tempDir!.delete(recursive: true);
    }
    tempDir = null;
  });

  test('первый пользователь — админ; отправка и загрузка партий и журнала', () async {
    final auth = AuthService.instance;
    await auth.setServerUrl(baseUrl);
    await auth.register(username: 'admin1', password: 'secret123', displayName: 'Администратор');
    expect(auth.isLoggedIn, isTrue);
    expect(auth.role, UserRole.admin);
    expect(auth.canPushToServer, isTrue);
    expect(auth.canManageUsers, isTrue);

    final project = BatchRoutingProject(
      id: 'Партия #1',
      date: '15.12.2026 10:00',
      title: 'Партия X',
    );
    await BatchRoutingStorage.saveProject(project);
    final savedProjectMs = project.updatedAtMs;

    final record = TestRecord(
      id: 'серия-1',
      date: '15.12.2026 10:05',
      imagePath: '',
      totalAreaCm2: 12.5,
      samples: [SampleItem(name: '1-1', areaPx: 100, areaCm2: 5.0)],
    );
    await ArchiveService.saveRecord(record);
    final savedRecordMs = record.updatedAtMs;

    final pushReport = await SyncService.pushAll();
    expect(pushReport.pushed, 2);
    expect(pushReport.failed, 0);
    expect(pushReport.conflicts, 0);

    // «Второе устройство»: чистое локальное хранилище, вход тем же аккаунтом.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AuthService.instance.resetForTests();
    await AuthService.instance.init();
    await AuthService.instance.setServerUrl(baseUrl);
    await AuthService.instance.login(username: 'admin1', password: 'secret123');
    expect(await BatchRoutingStorage.getProjects(), isEmpty);
    expect(await ArchiveService.getRecords(), isEmpty);

    final pullReport = await SyncService.pullAll();
    expect(pullReport.pulled, 2);
    expect(pullReport.deletedLocally, 0);
    expect(pullReport.failed, 0);

    final projects = await BatchRoutingStorage.getProjects();
    expect(projects.length, 1);
    expect(projects.first.id, 'Партия #1');
    expect(projects.first.title, 'Партия X');
    expect(projects.first.updatedAtMs, savedProjectMs);

    final records = await ArchiveService.getRecords();
    expect(records.length, 1);
    expect(records.first.id, 'серия-1');
    expect(records.first.totalAreaCm2, 12.5);
    expect(records.first.updatedAtMs, savedRecordMs);

    // Повторная загрузка ничего не меняет (локально уже актуально).
    final secondPull = await SyncService.pullAll();
    expect(secondPull.pulled, 0);
    expect(secondPull.skipped, 2);
  }, skip: !pythonAvailable ? 'Python не найден в PATH' : null);

  test('наблюдатель не может отправлять на сервер, но может загружать', () async {
    // Админ создаёт данные.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final auth = AuthService.instance;
    auth.resetForTests();
    await auth.init();
    await auth.setServerUrl(baseUrl);
    await auth.register(username: 'boss', password: 'secret123');
    expect(auth.role, UserRole.admin);
    await BatchRoutingStorage.saveProject(
      BatchRoutingProject(id: 'p-viewer', date: '15.12.2026', title: 'Общая партия'),
    );
    final report = await SyncService.pushAll();
    expect(report.pushed, 1);

    // Второй пользователь регистрируется как наблюдатель.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    auth.resetForTests();
    await auth.init();
    await auth.setServerUrl(baseUrl);
    await auth.register(username: 'viewer1', password: 'secret123', displayName: 'Наблюдатель');
    expect(auth.role, UserRole.viewer);
    expect(auth.canEditData, isFalse);
    expect(auth.canDeleteData, isFalse);
    expect(auth.canPushToServer, isFalse);

    await expectLater(
      SyncService.pushAll(),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 403)),
    );

    final pull = await SyncService.pullAll();
    expect(pull.pulled, 1);
    final projects = await BatchRoutingStorage.getProjects();
    expect(projects.single.title, 'Общая партия');
  }, skip: !pythonAvailable ? 'Python не найден в PATH' : null);

  test('удаление на сервере распространяется при загрузке', () async {
    final auth = AuthService.instance;
    await auth.setServerUrl(baseUrl);
    await auth.register(username: 'admin2', password: 'secret123');
    await BatchRoutingStorage.saveProject(
      BatchRoutingProject(id: 'p-del', date: '15.12.2026', title: 'На удаление'),
    );
    await SyncService.pushAll();

    // Удаляем через API (как это сделал бы администратор).
    await auth.client.delete('/api/collections/${SyncService.collectionProjects}/${Uri.encodeComponent('p-del')}');

    final pull = await SyncService.pullAll();
    expect(pull.deletedLocally, 1);
    expect(await BatchRoutingStorage.getProjects(), isEmpty);
  }, skip: !pythonAvailable ? 'Python не найден в PATH' : null);
}
