import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/core/excel_templates.dart';
import 'package:rockarea/features/batch_routing/batch_routing_screen.dart';

BatchRoutingProject _sampleProject() {
  final samples = <RoutedSample>[
    RoutedSample(
      sampleNo: '1',
      condition: 'd',
      massBeforeG: 520.0,
      massAfterG: 500.0,
      diameterMm: 42.0,
      heightMm: 85.0,
      sampleMassG: 500.0,
      inWaterMassG: 300.0,
      loadKn: 20.0,
      pressKind: PressTestKind.compression,
    ),
    RoutedSample(
      sampleNo: '2',
      condition: 'd',
      massBeforeG: 530.0,
      massAfterG: 510.0,
      diameterMm: 42.0,
      heightMm: 85.0,
      sampleMassG: 510.0,
      inWaterMassG: 310.0,
      loadKn: 22.0,
      pressKind: PressTestKind.compression,
    ),
    RoutedSample(
      sampleNo: '3',
      condition: 'n',
      diameterMm: 42.0,
      heightMm: 85.0,
      loadKn: 8.0,
      pressKind: PressTestKind.brazilian,
    ),
    RoutedSample(
      sampleNo: '4',
      condition: 'n',
      diameterMm: 42.0,
      heightMm: 85.0,
      loadKn: 7.5,
      pressKind: PressTestKind.tension,
    ),
    RoutedSample(
      sampleNo: '5',
      condition: 'n',
      diameterMm: 42.0,
      heightMm: 85.0,
      shearAngleDeg: 25.0,
      shearLoadKn: 15.0,
    ),
    RoutedSample(
      sampleNo: '6',
      condition: 'n',
      diameterMm: 42.0,
      heightMm: 85.0,
      shearAngleDeg: 35.0,
      shearLoadKn: 18.0,
    ),
    RoutedSample(
      sampleNo: '7',
      condition: 'n',
      diameterMm: 42.0,
      heightMm: 85.0,
      triaxialLateralLoadKn: 15.0,
      triaxialVerticalLoadKn: 40.0,
    ),
    RoutedSample(
      sampleNo: '8',
      condition: 'n',
      diameterMm: 42.0,
      heightMm: 85.0,
      triaxialLateralLoadKn: 25.0,
      triaxialVerticalLoadKn: 45.0,
    ),
    RoutedSample(
      sampleNo: '9',
      condition: 'n',
      heightMm: 85.0,
      tpUs: 20.0,
      tsUs: 35.0,
    ),
  ];

  return BatchRoutingProject(
    id: 'Партия #1',
    date: '15.12.2026 10:00',
    title: 'Тестовая партия',
    lithotypeId: 'unknown_rock',
    probes: [
      ProbeGroup(
        id: 'p1',
        code: 'Проба 1',
        condition: 'd',
        plannedCount: samples.length,
        objectName: 'ОБЪЕКТ-1',
        wellNo: 'СКВ-1',
        intervalFrom: 1.5,
        intervalTo: 2.1,
        routes: TestRouteType.values.toSet(),
        samples: samples,
      ),
    ],
  );
}

String? _cellText(Sheet sheet, int col, int row) {
  final v = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row)).value;
  if (v is TextCellValue) return v.value.text;
  if (v is FormulaCellValue) return v.formula;
  if (v is DoubleCellValue) return v.value.toString();
  if (v is IntCellValue) return v.value.toString();
  return null;
}

void main() {
  test('генерирует все 7 шаблонов, файлы открываются как xlsx', () {
    final project = _sampleProject();
    final files = BatchTemplateExcelExporter.buildFiles(project);
    expect(files.length, 7);
    expect(files.map((f) => f.fileName).any((n) => n.contains('Влажность')), isTrue);
    expect(files.map((f) => f.fileName).any((n) => n.contains('Плотность')), isTrue);
    expect(files.map((f) => f.fileName).any((n) => n.contains('Растяжение')), isTrue);
    expect(files.map((f) => f.fileName).any((n) => n.contains('Одноосное')), isTrue);
    expect(files.map((f) => f.fileName).any((n) => n.contains('Косой')), isTrue);
    expect(files.map((f) => f.fileName).any((n) => n.contains('Трёхосное')), isTrue);
    expect(files.map((f) => f.fileName).any((n) => n.contains('Скорость')), isTrue);

    for (final f in files) {
      final excel = Excel.decodeBytes(f.bytes);
      expect(excel.tables.keys, isNotEmpty, reason: f.fileName);
    }
  });

  test('Влажность: двухстрочная шапка, графы, формулы и объединения', () {
    final files = BatchTemplateExcelExporter.buildFiles(_sampleProject());
    final f = files.firstWhere((e) => e.fileName.contains('Влажность'));
    final excel = Excel.decodeBytes(f.bytes);
    final sheet = excel.tables['Лист1']!;

    // Строка 1: названия параметров, строка 2: номера граф
    expect(_cellText(sheet, 0, 0), '№');
    expect(_cellText(sheet, 1, 0), 'Шифр пробы');
    expect(_cellText(sheet, 1, 1), '2'); // объединённая графа 2 (B:C)
    expect(_cellText(sheet, 4, 0), 'Интервал, м');
    expect(_cellText(sheet, 4, 1), '4');
    expect(_cellText(sheet, 5, 1), '5');
    expect(_cellText(sheet, 9, 0), 'Влажность образца, %');
    expect(_cellText(sheet, 10, 0), 'Среднее значение влажности по пробе, %');

    // Данные: 2 образца с массой до/после
    expect(_cellText(sheet, 1, 2), 'ОБЪЕКТ-1');
    expect(_cellText(sheet, 3, 2), 'СКВ-1');
    expect(double.parse(_cellText(sheet, 7, 2)!), 520.0);
    expect(double.parse(_cellText(sheet, 8, 2)!), 500.0);
    expect(_cellText(sheet, 9, 2), '(H3-I3)/I3*100');
    expect(_cellText(sheet, 10, 2), contains('AVERAGE(J3:J4)'));

    // Объединения: шапка B:C (2:3), E:F (5:6), среднее K3:K4 — проверяем по XML листа
    final zip = ZipDecoder().decodeBytes(f.bytes);
    final sheetXml = utf8.decode(zip.files.firstWhere((e) => e.name.endsWith('worksheets/sheet1.xml')).content as List<int>);
    expect(sheetXml, contains('<mergeCell'));
    expect(sheetXml, contains('mergeCell ref="B1:C1"'));
    expect(sheetXml, contains('mergeCell ref="E1:F1"'));
    expect(sheetXml, contains('mergeCell ref="K3:K4"'));
  });

  test('Одноосное сжатие: два листа и формулы Кв / прочности / статистики', () {
    final files = BatchTemplateExcelExporter.buildFiles(_sampleProject());
    final f = files.firstWhere((e) => e.fileName.contains('Одноосное'));
    final excel = Excel.decodeBytes(f.bytes);
    expect(excel.tables.containsKey('сухое состояние'), isTrue);
    expect(excel.tables.containsKey('сухое и влажное состояние'), isTrue);

    final sheet = excel.tables['сухое состояние']!;
    expect(_cellText(sheet, 0, 0), '№');
    expect(_cellText(sheet, 1, 0), 'Шифр пробы');
    expect(_cellText(sheet, 11, 0), 'Кв');
    expect(_cellText(sheet, 11, 2), contains('0.0766*(J3/I3)^3'));
    expect(_cellText(sheet, 12, 2), contains('PI()*(I3/2)^2'));
    expect(_cellText(sheet, 13, 2), contains('AVERAGE(M3:M4)'));
    expect(_cellText(sheet, 14, 2), contains('MROUND(N3,0.5)'));
    expect(_cellText(sheet, 15, 2), contains('STDEV.S(M3:M4)'));
    expect(_cellText(sheet, 16, 2), contains('P3/N3*100'));
  });

  test('Косой срез и трёхосное: скрытые колонки, формулы τ/σ, C и φ', () {
    final files = BatchTemplateExcelExporter.buildFiles(_sampleProject());

    final shear = Excel.decodeBytes(files.firstWhere((e) => e.fileName.contains('Косой')).bytes)
        .tables['Косой срез']!;
    expect(_cellText(shear, 0, 0), '№');
    expect(_cellText(shear, 9, 0), 'Литологический тип');
    expect(_cellText(shear, 12, 0), 'Разрушающая нагрузка, кН');
    expect(_cellText(shear, 13, 0), 'Угол среза, град');
    expect(_cellText(shear, 14, 2), contains('COS(RADIANS(N3))'));
    expect(_cellText(shear, 20, 2), contains('SIN(RADIANS(N3))'));
    expect(_cellText(shear, 28, 0), 'Сцепление, МПа');
    expect(_cellText(shear, 29, 0), 'Угол внутреннего трения, град');
    // C и φ рассчитаны МНК по двум точкам серии
    expect(double.tryParse(_cellText(shear, 28, 2) ?? ''), isNotNull);
    expect(double.tryParse(_cellText(shear, 29, 2) ?? ''), isNotNull);

    final tri = Excel.decodeBytes(files.firstWhere((e) => e.fileName.contains('Трёхосное')).bytes)
        .tables['Трёхосное сжатие']!;
    expect(_cellText(tri, 13, 0), 'Боковое давление, МПа');
    expect(_cellText(tri, 14, 2), contains('PI()*K3^2/4'));
    expect(_cellText(tri, 15, 2), contains('AVERAGE(O3:O3)'));
    expect(_cellText(tri, 19, 0), 'Сцепление, МПа');
    expect(_cellText(tri, 20, 0), 'Угол внутреннего трения, град');
    expect(double.tryParse(_cellText(tri, 19, 2) ?? ''), isNotNull);
  });

  test('УЗК и растяжение: формулы скоростей и средних', () {
    final files = BatchTemplateExcelExporter.buildFiles(_sampleProject());

    final us = Excel.decodeBytes(files.firstWhere((e) => e.fileName.contains('Скорость')).bytes)
        .tables['Лист1']!;
    expect(_cellText(us, 8, 0), 'База измерений, мм');
    expect(_cellText(us, 11, 2), 'I3*1000/J3');
    expect(_cellText(us, 13, 2), 'I3*1000/K3');
    expect(_cellText(us, 15, 2), 'L3/N3');
    expect(_cellText(us, 16, 2), contains('M3/O3'));

    final ten = Excel.decodeBytes(files.firstWhere((e) => e.fileName.contains('Растяжение')).bytes)
        .tables['Лист1']!;
    expect(_cellText(ten, 1, 0), 'Шифр пробы');
    expect(_cellText(ten, 5, 0), 'Состояние');
    expect(_cellText(ten, 13, 2), 'M3/(K3*L3)*1000');
    expect(_cellText(ten, 14, 2), contains('AVERAGE(N3:N4)'));
    expect(_cellText(ten, 15, 2), contains('ROUND(O3,1)'));
  });

  test('пустая партия не генерирует шаблонов', () {
    final project = BatchRoutingProject(
      id: 'empty',
      date: '15.12.2026',
      title: 'Пустая',
      probes: [
        ProbeGroup(id: 'p1', code: 'Проба 1', plannedCount: 1),
      ],
    );
    expect(BatchTemplateExcelExporter.buildFiles(project), isEmpty);
  });
}
