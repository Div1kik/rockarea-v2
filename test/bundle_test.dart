import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rockarea/features/batch_routing/batch_routing_screen.dart';

void main() {
  test('buildProjectBundleBytes packs project, summary, xml and photos', () async {
    final tmp = await Directory.systemTemp.createTemp('rockarea_bundle_test');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final probePhoto = File('${tmp.path}/probe.jpg');
    await probePhoto.writeAsBytes([1, 2, 3, 4]);
    final samplePhoto = File('${tmp.path}/sample.jpg');
    await samplePhoto.writeAsBytes([5, 6, 7, 8]);

    final project = BatchRoutingProject(
      id: 'batch-1',
      date: '2026-12-13 10:00',
      title: 'Тест',
      lithotypeId: 'unknown_rock',
      probes: [
        ProbeGroup(
          id: 'p1',
          code: 'Проба 1',
          plannedCount: 1,
          photoPath: probePhoto.path,
          samples: [
            RoutedSample(
              sampleNo: '1',
              diameterMm: 42.0,
              heightMm: 85.0,
              loadKn: 12.5,
              photoPath: samplePhoto.path,
            ),
          ],
        ),
      ],
    );

    final bytes = await BatchRoutingStorage.buildProjectBundleBytes(
      [project],
      operatorName: 'Иван',
    );
    expect(bytes, isNotEmpty);

    final archive = ZipDecoder().decodeBytes(bytes);
    final names = archive.files.map((f) => f.name).toList();
    expect(names, contains('Партия_Тест.json'));
    expect(names, contains('Партия_Тест.xml'));
    expect(names, contains('Сводка_Тест.csv'));
    expect(names.where((n) => n.startsWith('Photos/')).length, 2);

    final manifest = BatchRoutingStorage.readBundleManifest(archive);
    expect(manifest, isNotNull);
    expect(manifest!['format'], 'rockarea-bundle');
    final refs = manifest['photoRefs'] as Map;
    expect(refs, hasLength(2));

    final restoredProjects = BatchRoutingStorage.parseJsonContent(
      jsonEncode(manifest),
    );
    expect(restoredProjects, hasLength(1));

    final outDir = Directory('${tmp.path}/out');
    await outDir.create(recursive: true);
    final restored = await BatchRoutingStorage.extractBundlePhotosForProject(
      archive: archive,
      targetDir: outDir,
      manifest: manifest,
      project: restoredProjects.single,
      projectIndex: 0,
    );

    expect(restored, 2);
    final probe = restoredProjects.single.probes.single;
    expect(probe.photoPath, isNotNull);
    expect(samplePhoto.existsSync(), isTrue);
    expect(File(probe.photoPath!).existsSync(), isTrue);
    expect(File(probe.samples.single.photoPath!).existsSync(), isTrue);
  });

  test('extractBundlePhotosForProject rebinds photo paths from filenames', () async {
    final tmp = await Directory.systemTemp.createTemp('rockarea_bundle_fallback');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final source = File('${tmp.path}/img.jpg');
    await source.writeAsBytes([9, 9, 9]);

    final project = BatchRoutingProject(
      id: 'b2',
      date: '2026-12-13',
      title: 'Без манифеста',
      probes: [
        ProbeGroup(
          id: 'p1',
          code: 'Проба 1',
          plannedCount: 1,
          samples: [RoutedSample(sampleNo: '1', photoPath: source.path)],
        ),
      ],
    );

    final bytes = await BatchRoutingStorage.buildProjectBundleBytes(
      [project],
      operatorName: 'Оператор',
    );
    final archive = ZipDecoder().decodeBytes(bytes);
    final imported = BatchRoutingStorage.parseJsonContent(
      jsonEncode(BatchRoutingStorage.readBundleManifest(archive)!),
    );

    final outDir = Directory('${tmp.path}/out');
    await outDir.create(recursive: true);
    final restored = await BatchRoutingStorage.extractBundlePhotosForProject(
      archive: archive,
      targetDir: outDir,
      manifest: null,
      project: imported.single,
      projectIndex: 0,
    );

    expect(restored, 1);
    expect(File(imported.single.probes.single.samples.single.photoPath!).existsSync(), isTrue);
  });
}
