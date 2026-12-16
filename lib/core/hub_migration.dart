import 'dart:convert';
import 'dart:io';

import 'api_client.dart';
import 'auth_service.dart';
import 'hub_service.dart';
import 'test_cipher.dart';
import '../features/batch_routing/batch_routing_screen.dart';

class HubImportResult {
  int importedBatches = 0;
  int uploadedPhotos = 0;
  int skippedPhotos = 0;
  final List<String> messages = <String>[];

  bool get isEmpty => importedBatches == 0 && uploadedPhotos == 0;

  String get summary =>
      'Партий импортировано: $importedBatches · фото загружено: $uploadedPhotos · пропущено (уже были): $skippedPhotos';
}

/// Миграция локальных партий («Проработка партии») в хаб:
///   * создаёт/находит партию хаба, связанную с локальной (sourceProjectId);
///   * загружает сводную CSV как файл (summaryFileId);
///   * загружает фотографии проб и образцов, автоматически подписывая их
///     шифром испытания (например, N5-1Сw — объект N, проба 5, образец 1,
///     сжатие «С», влажное состояние «w»).
class HubMigration {
  static String _baseName(String path) {
    final parts = path.replaceAll('\\', '/').split('/');
    return parts.isEmpty ? 'photo.jpg' : parts.last;
  }

  static String _safePart(String raw) =>
      raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_');

  static Future<List<int>?> _readPhoto(String? path) async {
    if (path == null || path.trim().isEmpty) return null;
    try {
      final f = File(path);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  /// Импорт выбранных локальных партий в указанную папку хаба.
  static Future<HubImportResult> importProjects({
    required HubFolder folder,
    required List<BatchRoutingProject> projects,
    void Function(String message)? onProgress,
  }) async {
    final result = HubImportResult();
    if (projects.isEmpty) return result;
    final operatorName = await DeviceOperatorService.getOperatorName();

    for (final project in projects) {
      onProgress?.call('Импорт партии «${project.displayBatchName}»…');
      // Ищем уже связанную партию хаба (повторный импорт обновляет её, а не дублирует).
      final batches = await HubService.listBatches(folder.id);
      HubBatch? hubBatch;
      for (final b in batches) {
        if (b.sourceProjectId == project.id) {
          hubBatch = b;
          break;
        }
      }
      if (hubBatch == null) {
        hubBatch = await HubService.createBatch(
          folderId: folder.id,
          title: project.displayBatchName,
          note: 'Импорт из локальной партии (${project.date})',
        );
        hubBatch.sourceProjectId = project.id;
        await HubService.updateBatch(hubBatch);
        result.importedBatches++;
      }

      // Сводная CSV -> файл на сервере.
      try {
        final csv = BatchRoutingStorage.buildSummaryCsvText([project], operatorName: operatorName);
        final bytes = utf8.encode('﻿$csv');
        final fileId = await HubService.uploadFileBytes(
          bytes: bytes,
          fileName: 'summary_${project.id}.csv',
          contentType: 'text/csv',
        );
        hubBatch.summaryFileId = fileId;
        hubBatch.summaryFileName = 'Сводная_${_safePart(project.displayBatchName)}.csv';
        await HubService.updateBatch(hubBatch);
      } on ApiException catch (e) {
        result.messages.add('Не удалось загрузить сводную «${project.displayBatchName}»: ${e.message}');
      }

      // Фотографии: уже загруженные (по sourceKey) пропускаем.
      final existingPhotos = await HubService.listPhotos(hubBatch.id);
      final existingKeys = existingPhotos
          .where((p) => p.sourceKey.isNotEmpty)
          .map((p) => p.sourceKey)
          .toSet();

      for (final probe in project.probes) {
        final probeCode = probe.code.isNotEmpty ? probe.code : 'Проба';
        final objectName = probe.objectName;

        // Фото пробы (общее).
        final probeKey = 'p:${probe.id}';
        final probeBytes = await _readPhoto(probe.photoPath);
        if (probeBytes != null) {
          if (existingKeys.contains(probeKey)) {
            result.skippedPhotos++;
          } else {
            final probeCipher = TestCipher.probeCipher(objectName: objectName, probeCode: probeCode);
            final cipherLabel = probeCipher.isNotEmpty ? probeCipher : probeCode;
            try {
              await HubService.uploadPhoto(
                batch: hubBatch,
                bytes: probeBytes,
                fileName: _baseName(probe.photoPath!),
                caption: '$cipherLabel — $probeCode, общее фото пробы',
                cipher: cipherLabel,
                sourceKey: probeKey,
              );
              existingKeys.add(probeKey);
              result.uploadedPhotos++;
            } on ApiException catch (e) {
              result.messages.add('Фото пробы «$probeCode»: ${e.message}');
            }
          }
        }

        // Фото образцов: подпись = шифр испытания.
        for (final s in probe.samples) {
          final sampleBytes = await _readPhoto(s.photoPath);
          if (sampleBytes == null) continue;
          final sampleKey = 's:${probe.id}:${s.sampleNo}';
          if (existingKeys.contains(sampleKey)) {
            result.skippedPhotos++;
            continue;
          }
          final testCode = TestCipher.testCodeForSample(probe, s);
          final cipher = TestCipher.sampleCipher(
            objectName: objectName,
            probeCode: probeCode,
            sampleNo: s.sampleNo,
            testCode: testCode,
            condition: s.condition,
          );
          final cleanedCipher = cipher.startsWith('-') ? cipher.substring(1) : cipher;
          try {
            await HubService.uploadPhoto(
              batch: hubBatch,
              bytes: sampleBytes,
              fileName: _baseName(s.photoPath!),
              caption: '$cleanedCipher — $probeCode, образец ${s.sampleNo}',
              cipher: cleanedCipher,
              sourceKey: sampleKey,
            );
            existingKeys.add(sampleKey);
            result.uploadedPhotos++;
          } on ApiException catch (e) {
            result.messages.add('Фото образца «$cleanedCipher»: ${e.message}');
          }
        }
      }
    }
    return result;
  }

  /// Автоматическая отгрузка новых локальных партий в папку, выбранную
  /// в настройках хаба (HubSettings.autoFolderKey).
  /// Возвращает null, если автоотгрузка не настроена или нечего отправлять.
  static Future<HubImportResult?> autoImport({void Function(String message)? onProgress}) async {
    final auth = AuthService.instance;
    if (!auth.isLoggedIn || !auth.canPushToServer) return null;
    final folderId = await HubSettings.getAutoFolderId();
    if (folderId.isEmpty) return null;
    try {
      final folders = await HubService.listFolders();
      HubFolder? folder;
      for (final f in folders) {
        if (f.id == folderId) {
          folder = f;
          break;
        }
      }
      if (folder == null) return null;
      final projects = await BatchRoutingStorage.getProjects();
      if (projects.isEmpty) return null;
      final batches = await HubService.listBatches(folder.id);
      final importedIds = batches.map((b) => b.sourceProjectId).where((e) => e.isNotEmpty).toSet();
      final pending = projects.where((p) => !importedIds.contains(p.id)).toList();
      if (pending.isEmpty) return null;
      return await importProjects(folder: folder, projects: pending, onProgress: onProgress);
    } on ApiException {
      return null;
    }
  }
}
