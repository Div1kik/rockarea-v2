import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/core/api_client.dart';
import 'package:rockarea/core/auth_service.dart';
import 'package:rockarea/core/hub_migration.dart';
import 'package:rockarea/core/hub_service.dart';
import 'package:rockarea/core/photobooth_service.dart';
import 'package:rockarea/features/batch_routing/batch_routing_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Сквозной тест хаба: приложение <-> реальный server/rockarea_server.py.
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

    tempDir = await Directory.systemTemp.createTemp('rockarea_hub_test_');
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
    if (!ready) throw StateError('Сервер RockArea не запустился на $baseUrl');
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

  Future<AuthService> loginAs(String username, String password) async {
    final auth = AuthService.instance;
    auth.resetForTests();
    await auth.init();
    await auth.setServerUrl(baseUrl);
    await auth.login(username: username, password: password);
    return auth;
  }

  test('инженер создаёт папку, партию и фото с подписью; наблюдатель видит и скачивает', () async {
    // 1. Первый пользователь — администратор.
    final auth = AuthService.instance;
    await auth.setServerUrl(baseUrl);
    await auth.register(username: 'hub_admin', password: 'secret123');
    expect(auth.role, UserRole.admin);
    final adminToken = auth.token!;

    // 2. Создаём инженера и наблюдателя через API администратора.
    final adminApi = ApiClient(baseUrl: baseUrl, token: adminToken);
    final regEng = await adminApi.post(
      '/api/auth/register',
      auth: false,
      body: {'username': 'eng1', 'password': 'secret123', 'displayName': 'Инженер 1'},
    );
    final engId = (regEng['user'] as Map<String, dynamic>)['id'] as int;
    await adminApi.patch('/api/users/$engId', body: {'role': 'engineer'});
    await adminApi.post(
      '/api/auth/register',
      auth: false,
      body: {'username': 'viewer1', 'password': 'secret123', 'displayName': 'Наблюдатель'},
    );

    // 3. Инженер: папка -> партия -> фото с обязательной подписью.
    await loginAs('eng1', 'secret123');
    expect(AuthService.instance.role, UserRole.engineer);
    expect(AuthService.instance.canEditData, isTrue);

    final folder = await HubService.createFolder(name: 'Объект-1', description: 'Лабораторный объект');
    final batch = await HubService.createBatch(folderId: folder.id, title: 'Партия-1', note: 'Проверка хаба');

    final photoBytes = List<int>.generate(256, (i) => i % 251);
    // Пустая подпись запрещена и в приложении, и на сервере.
    await expectLater(
      HubService.uploadPhoto(batch: batch, bytes: photoBytes, fileName: 'p1.jpg', caption: '   '),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 400)),
    );

    final photo = await HubService.uploadPhoto(
      batch: batch,
      bytes: photoBytes,
      fileName: 'p1.jpg',
      caption: 'Проба 1, образец 2, общий вид',
    );
    expect(photo.caption, 'Проба 1, образец 2, общий вид');
    expect(photo.author, 'Инженер 1');

    // Сервер тоже отклоняет фото без подписи (прямой запрос).
    await expectLater(
      AuthService.instance.client.put(
        '/api/collections/${HubService.collectionPhotos}/bad-photo',
        body: {
          'payload': {'fileId': 'x', 'batchId': batch.id, 'caption': ''},
          'updatedAtMs': 1000,
        },
      ),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 400)),
    );

    // 4. Наблюдатель: видит папку, партию, фото и скачивает картинку.
    await loginAs('viewer1', 'secret123');
    expect(AuthService.instance.role, UserRole.viewer);
    expect(AuthService.instance.canEditData, isFalse);

    final folders = await HubService.listFolders();
    expect(folders.map((f) => f.name), contains('Объект-1'));
    final batches = await HubService.listBatches(folder.id);
    expect(batches.map((b) => b.title), contains('Партия-1'));
    final photos = await HubService.listPhotos(batch.id);
    expect(photos.length, 1);
    expect(photos.first.caption, 'Проба 1, образец 2, общий вид');

    final downloaded = await HubService.downloadPhoto(photos.first.fileId);
    expect(downloaded, photoBytes);

    // Наблюдатель не может загружать фото.
    await expectLater(
      HubService.uploadPhoto(batch: batch, bytes: photoBytes, fileName: 'p2.jpg', caption: 'нельзя'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 403)),
    );

    // 5. Изменение подписи инженером и удаление администратором.
    await loginAs('eng1', 'secret123');
    final freshPhotos = await HubService.listPhotos(batch.id);
    await HubService.updateCaption(freshPhotos.first, 'Проба 1 — боковой вид');
    final updated = await HubService.listPhotos(batch.id);
    expect(updated.first.caption, 'Проба 1 — боковой вид');

    await loginAs('hub_admin', 'secret123');
    await HubService.deletePhoto(updated.first);
    expect(await HubService.listPhotos(batch.id), isEmpty);
  }, skip: !pythonAvailable ? 'Python не найден в PATH' : null);

  test('миграция локальной партии в хаб: сводная CSV и фото с шифрами, без дублей', () async {
    final auth = AuthService.instance;
    await auth.setServerUrl(baseUrl);
    await auth.register(username: 'mig_admin', password: 'secret123');

    final photoFile = File('${tempDir!.path}${Platform.pathSeparator}sample.jpg');
    await photoFile.writeAsBytes(List<int>.generate(128, (i) => i));

    final project = BatchRoutingProject(
      id: 'Партия #1',
      date: '16.12.2026 10:00',
      title: 'Партия-1',
      probes: [
        ProbeGroup(
          id: 'p1',
          code: 'Проба 5',
          objectName: 'N',
          wellNo: 'СКВ-1',
          routes: {TestRouteType.press},
          samples: [
            RoutedSample(
              sampleNo: '1',
              condition: 'w',
              pressKind: PressTestKind.compression,
              photoPath: photoFile.path,
            ),
          ],
        ),
      ],
    );

    final folder = await HubService.createFolder(name: 'Папка миграции');
    final result = await HubMigration.importProjects(folder: folder, projects: [project]);
    expect(result.importedBatches, 1);
    expect(result.uploadedPhotos, 1);

    final batches = await HubService.listBatches(folder.id);
    expect(batches.length, 1);
    expect(batches.single.sourceProjectId, project.id);
    expect(batches.single.summaryFileId, isNotEmpty);

    final photos = await HubService.listPhotos(batches.single.id);
    expect(photos.length, 1);
    expect(photos.single.cipher, 'N5-1Сw');
    expect(photos.single.caption, contains('N5-1Сw'));

    final summaryBytes = await HubService.downloadPhoto(batches.single.summaryFileId);
    expect(utf8.decode(summaryBytes), contains('Проба 5'));

    // Повторный импорт не создаёт дубликатов
    final second = await HubMigration.importProjects(folder: folder, projects: [project]);
    expect(second.importedBatches, 0);
    expect(second.uploadedPhotos, 0);
    expect(second.skippedPhotos, 1);
    expect((await HubService.listPhotos(batches.single.id)).length, 1);
  }, skip: !pythonAvailable ? 'Python не найден в PATH' : null);

  test('Фотобудка: папка и партия «Фотобудка» создаются автоматически, фото с подписью-шифром', () async {
    final auth = AuthService.instance;
    await auth.setServerUrl(baseUrl);
    await auth.register(username: 'photo_admin', password: 'secret123');

    final target = await PhotoboothService.ensureHubTarget();
    expect(target.folder.name, 'Фотобудка');
    expect(target.batch.title, 'Фотобудка');
    expect(target.batch.folderId, target.folder.id);

    // Повторный вызов не создаёт дублей папки/партии.
    final again = await PhotoboothService.ensureHubTarget();
    expect(again.folder.id, target.folder.id);
    expect(again.batch.id, target.batch.id);

    final photo = await HubService.uploadPhoto(
      batch: target.batch,
      bytes: List<int>.generate(64, (i) => i),
      fileName: 'CK9-130-UCSN-П.jpg',
      caption: 'CK9-130-UCSN-П',
      cipher: 'CK9-130-UCSN-П',
      sourceKey: 'photobooth:CK9-130-UCSN-П.jpg',
    );
    expect(photo.caption, 'CK9-130-UCSN-П');
    expect(photo.cipher, 'CK9-130-UCSN-П');
    expect(photo.sourceKey, 'photobooth:CK9-130-UCSN-П.jpg');

    final photos = await HubService.listPhotos(target.batch.id);
    expect(photos.length, 1);
    expect(photos.single.caption, 'CK9-130-UCSN-П');

    // Экран шифра: инженер/админ устанавливает, любой вошедший читает.
    await PhotoboothService.pushScreenCipher('CK9-130-UCSN-П');
    expect(await PhotoboothService.fetchScreenCipher(), 'CK9-130-UCSN-П');
  }, skip: !pythonAvailable ? 'Python не найден в PATH' : null);
}
