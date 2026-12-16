import 'dart:math' as math;

import 'package:excel/excel.dart';

import '../features/batch_routing/batch_routing_screen.dart';

/// Файл, сгенерированный по шаблону лаборатории.
class TemplateExcelFile {
  final String fileName;
  final List<int> bytes;
  const TemplateExcelFile(this.fileName, this.bytes);
}

/// Экспорт партии в Excel по 7 лабораторным шаблонам:
///   1. Влажность
///   2. Плотность (гидростатическое взвешивание)
///   3. Растяжение (раскалывание / бразильский метод)
///   4. Одноосное сжатие (листы «сухое состояние» и «сухое и влажное состояние»)
///   5. Косой срез (срез со сжатием)
///   6. Трёхосное сжатие
///   7. Скорость продольных и поперечных волн (УЗК)
///
/// Шаблоны повторяют структуру: двухстрочная шапка (названия + номера граф),
/// объединения ячеек, поворот текста в узких колонках, формулы и форматы чисел.
class BatchTemplateExcelExporter {
  static List<TemplateExcelFile> buildFiles(BatchRoutingProject project) {
    final safe = _safeFilePart(project.displayBatchName);
    final out = <TemplateExcelFile>[];
    void add(String title, List<int>? bytes) {
      if (bytes != null) out.add(TemplateExcelFile('${title}_$safe.xlsx', bytes));
    }

    add('1_Влажность', buildMoisture(project));
    add('2_Плотность', buildDensity(project));
    add('3_Растяжение', buildTension(project));
    add('4_Одноосное_сжатие', buildCompression(project));
    add('5_Косой_срез', buildShear(project));
    add('6_Трёхосное_сжатие', buildTriaxial(project));
    add('7_Скорость_волн', buildUltrasonic(project));
    return out;
  }

  // ---------------------------------------------------------------------
  // 1. Влажность
  // ---------------------------------------------------------------------
  static List<int>? buildMoisture(BatchRoutingProject project) {
    final rows = _collectRows(
      project,
      (p, s) => s.massBeforeG != null && s.massAfterG != null && s.massAfterG! > 0.001,
    );
    if (rows.isEmpty) return null;

    final excel = _newExcel(['Лист1']);
    final sh = _Sheet(excel['Лист1']);
    _writeHeader(sh, const [
      _ColDef(0, 0, '№', ['1'], [5]),
      _ColDef(1, 2, 'Шифр пробы', ['2'], [10, 8]),
      _ColDef(3, 3, '№ Скважины', ['3'], [12]),
      _ColDef(4, 5, 'Интервал, м', ['4', '5'], [7, 7]),
      _ColDef(6, 6, 'Литологический тип', ['6'], [12]),
      _ColDef(7, 7, 'Масса образца, грамм', ['7'], [11]),
      _ColDef(8, 8, 'Масса образца после сушки, грамм', ['8'], [11]),
      _ColDef(9, 9, 'Влажность образца, %', ['9'], [11]),
      _ColDef(10, 10, 'Среднее значение влажности по пробе, %', ['10'], [13]),
    ]);

    final groups = _groups(rows, (r) => r.probeIndex);
    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final r = 2 + i;
      final ex = r + 1; // номер строки Excel
      final s = row.s;
      _writeInt(sh, 0, r, i + 1);
      _writeText(sh, 1, r, row.probe.objectName);
      _writeText(sh, 2, r, row.probe.code);
      _writeText(sh, 3, r, row.probe.wellNo);
      _writeNum(sh, 4, r, row.probe.intervalFrom, _fmt2);
      _writeNum(sh, 5, r, row.probe.intervalTo, _fmt2);
      _writeText(sh, 6, r, project.lithotype.name);
      _writeNum(sh, 7, r, s.massBeforeG, _fmt2);
      _writeNum(sh, 8, r, s.massAfterG, _fmt2);
      _writeFormula(sh, 9, r, '(H$ex-I$ex)/I$ex*100', _fmt2);
    }
    for (final g in groups) {
      final r1 = 3 + g.first;
      final r2 = 3 + g.last;
      _writeMergedRowFormula(sh, 10, g, 'AVERAGE(J$r1:J$r2)', _fmt2);
    }
    return _encode(excel, 'Лист1');
  }

  // ---------------------------------------------------------------------
  // 2. Плотность (гидростатическое взвешивание / без парафинирования)
  // ---------------------------------------------------------------------
  static List<int>? buildDensity(BatchRoutingProject project) {
    final rows = _collectRows(project, (p, s) {
      final m = s.sampleMassG ?? s.massAfterG;
      return m != null && m > 0 && s.inWaterMassG != null;
    });
    if (rows.isEmpty) return null;

    final excel = _newExcel(['Лист1']);
    final sh = _Sheet(excel['Лист1']);
    _writeHeader(sh, const [
      _ColDef(0, 0, '№', ['1'], [5]),
      _ColDef(1, 2, 'Шифр пробы', ['2'], [10, 8]),
      _ColDef(3, 3, '№ Скважины', ['3'], [12]),
      _ColDef(4, 5, 'Интервал, м', ['4'], [7, 7]),
      _ColDef(6, 6, 'Литологический тип', ['5'], [12]),
      _ColDef(7, 7, 'Масса образца после сушки, грамм', ['6'], [11]),
      _ColDef(8, 8, 'Масса воды, грамм', ['7'], [9]),
      _ColDef(9, 9, 'Масса воды с образцом, грамм', ['8'], [11]),
      _ColDef(10, 10, 'Плотность образца, г/см³', ['9'], [11]),
      _ColDef(11, 11, 'Среднее значение плотности по пробе, г/см³', ['10'], [13]),
    ]);

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final r = 2 + i;
      final ex = r + 1;
      final s = row.s;
      final mass = s.sampleMassG ?? s.massAfterG!;
      final waterWithSample = mass - s.inWaterMassG!;
      _writeInt(sh, 0, r, i + 1);
      _writeText(sh, 1, r, row.probe.objectName);
      _writeText(sh, 2, r, row.probe.code);
      _writeText(sh, 3, r, row.probe.wellNo);
      _writeNum(sh, 4, r, row.probe.intervalFrom, _fmt2);
      _writeNum(sh, 5, r, row.probe.intervalTo, _fmt2);
      _writeText(sh, 6, r, project.lithotype.name);
      _writeNum(sh, 7, r, mass, _fmt2);
      _writeNum(sh, 8, r, 0.0, _fmt1); // обнулённые весы
      _writeNum(sh, 9, r, waterWithSample, _fmt2);
      _writeFormula(sh, 10, r, 'H$ex/(J$ex-I$ex)', _fmt3);
    }
    final groups = _groups(rows, (r) => r.probeIndex);
    for (final g in groups) {
      final r1 = 3 + g.first;
      final r2 = 3 + g.last;
      _writeMergedRowFormula(sh, 11, g, 'AVERAGE(K$r1:K$r2)', _fmt3);
    }
    return _encode(excel, 'Лист1');
  }

  // ---------------------------------------------------------------------
  // 3. Растяжение (раскалывание / бразильский метод)
  // ---------------------------------------------------------------------
  static List<int>? buildTension(BatchRoutingProject project) {
    final rows = _collectRows(
      project,
      (p, s) =>
          (s.pressKind == PressTestKind.brazilian || s.pressKind == PressTestKind.tension) &&
          s.loadKn != null,
    );
    if (rows.isEmpty) return null;

    final excel = _newExcel(['Лист1']);
    final sh = _Sheet(excel['Лист1']);
    _writeHeader(sh, const [
      _ColDef(0, 0, '№', ['1'], [5], vertical: true),
      _ColDef(1, 4, 'Шифр пробы', ['2'], [9, 8, 7, 6]),
      _ColDef(5, 5, 'Состояние', ['3'], [8], vertical: true),
      _ColDef(6, 6, '№ Скважины', ['4'], [12], vertical: true),
      _ColDef(7, 8, 'Интервал, м', ['5'], [7, 7]),
      _ColDef(9, 9, 'Литологический тип', ['7'], [11], vertical: true),
      _ColDef(10, 10, 'Диаметр образца, мм', ['8'], [9], vertical: true),
      _ColDef(11, 11, 'Высота образца, мм', ['9'], [9], vertical: true),
      _ColDef(12, 12, 'Разрушающая нагрузка, кН', ['10'], [9], vertical: true),
      _ColDef(13, 13, 'Предел прочности на растяжение, МПа', ['11'], [10], vertical: true),
      _ColDef(14, 14, 'Среднее значение прочности на растяжение, МПа', ['12'], [11], vertical: true),
      _ColDef(15, 15, 'Среднее значение прочности на растяжение, МПа', ['13'], [11], vertical: true),
    ]);

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final r = 2 + i;
      final ex = r + 1;
      final s = row.s;
      _writeInt(sh, 0, r, i + 1);
      _writeText(sh, 1, r, row.probe.objectName);
      _writeText(sh, 2, r, row.probe.code);
      _writeText(sh, 3, r, s.sampleNo);
      _writeText(sh, 4, r, 't');
      _writeText(sh, 5, r, _condLetter(s.condition));
      _writeText(sh, 6, r, row.probe.wellNo);
      _writeNum(sh, 7, r, row.probe.intervalFrom, _fmt2);
      _writeNum(sh, 8, r, row.probe.intervalTo, _fmt2);
      _writeText(sh, 9, r, project.lithotype.name);
      _writeNum(sh, 10, r, s.diameterMm, _fmt2);
      _writeNum(sh, 11, r, s.heightMm, _fmt2);
      _writeNum(sh, 12, r, s.loadKn, _fmt1);
      _writeFormula(sh, 13, r, 'M$ex/(K$ex*L$ex)*1000', _fmt1);
    }
    final groups = _groups(rows, (r) => r.probeIndex);
    for (final g in groups) {
      final r1 = 3 + g.first;
      final r2 = 3 + g.last;
      _writeMergedRowFormula(sh, 14, g, 'AVERAGE(N$r1:N$r2)', _fmt2);
      _writeMergedRowFormula(sh, 15, g, 'ROUND(O$r1,1)', _fmt1);
    }
    return _encode(excel, 'Лист1');
  }

  // ---------------------------------------------------------------------
  // 4. Одноосное сжатие (2 листа: сухое; сухое и влажное)
  // ---------------------------------------------------------------------
  static List<int>? buildCompression(BatchRoutingProject project) {
    final all = _collectRows(
      project,
      (p, s) =>
          s.pressKind == PressTestKind.compression &&
          s.loadKn != null &&
          s.diameterMm != null &&
          s.heightMm != null,
    );
    if (all.isEmpty) return null;

    final dry = all.where((r) => r.s.condition == 'd').toList();
    final dryWet = all.where((r) => r.s.condition == 'd' || r.s.condition == 'w').toList();

    final excel = _newExcel(['сухое состояние', 'сухое и влажное состояние']);
    _fillCompressionSheet(
      _Sheet(excel['сухое состояние']),
      project,
      dry.isNotEmpty ? dry : all,
    );
    _fillCompressionSheet(
      _Sheet(excel['сухое и влажное состояние']),
      project,
      dryWet,
    );
    return _encode(excel, 'сухое состояние');
  }

  static void _fillCompressionSheet(_Sheet sh, BatchRoutingProject project, List<_R> rows) {
    _writeHeader(sh, const [
      _ColDef(0, 0, '№', ['1'], [5], vertical: true),
      _ColDef(1, 3, 'Шифр пробы', ['2'], [9, 8, 6], vertical: true),
      _ColDef(4, 4, '№ Скважины', ['3'], [12], vertical: true),
      _ColDef(5, 6, 'Интервал, м', ['4'], [7, 7]),
      _ColDef(7, 7, 'Литологический тип', ['5'], [11], vertical: true),
      _ColDef(8, 8, 'Диаметр образца, мм', ['6'], [9], vertical: true),
      _ColDef(9, 9, 'Высота образца, мм', ['7'], [9], vertical: true),
      _ColDef(10, 10, 'Разрушающая нагрузка, кН', ['8'], [9], vertical: true),
      _ColDef(11, 11, 'Кв', ['9'], [6], vertical: true),
      _ColDef(12, 12, 'Предел прочности на сжатие, МПа', ['10'], [10], vertical: true),
      _ColDef(13, 13, 'ячейка для округления', ['11'], [9], vertical: true),
      _ColDef(14, 14, 'Среднее значение прочности на сжатие, МПа', ['12'], [11], vertical: true),
      _ColDef(15, 15, 'Среднее квадратическое отклонение', ['13'], [10], vertical: true),
      _ColDef(16, 16, 'Коэффициент вариации', ['14'], [9], vertical: true),
    ]);
    if (rows.isEmpty) return;

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final r = 2 + i;
      final ex = r + 1;
      final s = row.s;
      _writeInt(sh, 0, r, i + 1);
      _writeText(sh, 1, r, row.probe.objectName);
      _writeText(sh, 2, r, row.probe.code);
      _writeText(sh, 3, r, _condLetter(s.condition));
      _writeText(sh, 4, r, row.probe.wellNo);
      _writeNum(sh, 5, r, row.probe.intervalFrom, _fmt2);
      _writeNum(sh, 6, r, row.probe.intervalTo, _fmt2);
      _writeText(sh, 7, r, project.lithotype.name);
      _writeNum(sh, 8, r, s.diameterMm, _fmt2);
      _writeNum(sh, 9, r, s.heightMm, _fmt2);
      _writeNum(sh, 10, r, s.loadKn, _fmt1);
      _writeFormula(
        sh,
        11,
        r,
        '0.0766*(J$ex/I$ex)^3-0.4367*(J$ex/I$ex)^2+0.9759*(J$ex/I$ex)+0.1823',
        _fmt2,
      );
      _writeFormula(sh, 12, r, 'K$ex/(PI()*(I$ex/2)^2)*1000*L$ex', _fmt2);
    }
    final groups = _groups(rows, (r) => r.probeIndex);
    for (final g in groups) {
      final r1 = 3 + g.first;
      final r2 = 3 + g.last;
      final nRow = 3 + g.first;
      _writeMergedRowFormula(sh, 13, g, 'AVERAGE(M$r1:M$r2)', _fmt2);
      _writeMergedRowFormula(
        sh,
        14,
        g,
        'IF(N$nRow>=100,MROUND(N$nRow,0.5),IF(N$nRow>=10,ROUND(N$nRow,1),N$nRow))',
        _fmt2,
      );
      _writeMergedRowFormula(sh, 15, g, 'STDEV.S(M$r1:M$r2)', _fmt2);
      _writeMergedRowFormula(sh, 16, g, 'P$nRow/N$nRow*100', _fmt2);
    }
  }

  // ---------------------------------------------------------------------
  // 5. Косой срез (срез со сжатием)
  // ---------------------------------------------------------------------
  static List<int>? buildShear(BatchRoutingProject project) {
    final rows = _collectRows(
      project,
      (p, s) =>
          s.shearLoadKn != null &&
          s.shearAngleDeg != null &&
          s.diameterMm != null &&
          s.heightMm != null &&
          s.diameterMm! > 0 &&
          s.heightMm! > 0,
    );
    if (rows.isEmpty) return null;

    final excel = _newExcel(['Косой срез']);
    final sh = _Sheet(excel['Косой срез']);
    const hiddenCols = [10, 11, 16, 17, 18, 19, 22, 23, 24, 25];
    _writeHeader(sh, const [
      _ColDef(0, 0, '№', ['1'], [5], vertical: true),
      _ColDef(1, 4, 'Шифр пробы', ['2'], [9, 8, 7, 6], vertical: true),
      _ColDef(5, 5, 'Код', ['2'], [6], vertical: true),
      _ColDef(6, 6, '№ Скважины', ['3'], [12], vertical: true),
      _ColDef(7, 8, 'Интервал, м', ['4'], [7, 7]),
      _ColDef(9, 9, 'Литологический тип', ['5'], [11], vertical: true),
      _ColDef(10, 10, 'Диаметр, мм', [''], [2], vertical: true),
      _ColDef(11, 11, 'Высота, мм', [''], [2], vertical: true),
      _ColDef(12, 12, 'Разрушающая нагрузка, кН', ['8'], [9], vertical: true),
      _ColDef(13, 13, 'Угол среза, град', ['9'], [8], vertical: true),
      _ColDef(14, 14, 'Предел прочности при срезе, МПа', ['10'], [10], vertical: true),
      _ColDef(15, 15, 'Среднее значение предела прочности при срезе, МПа', ['11'], [10], vertical: true),
      _ColDef(20, 20, 'Нормальное сжимающее напряжение, МПа', ['12'], [10], vertical: true),
      _ColDef(21, 21, 'Среднее значение нормального сжимающего', ['13'], [10], vertical: true),
      _ColDef(26, 26, 'Предел прочности на растяжение, МПа', ['13'], [10], vertical: true),
      _ColDef(27, 27, 'Предел прочности на сжатие, МПа', ['13'], [10], vertical: true),
      _ColDef(28, 28, 'Сцепление, МПа', ['14'], [8], vertical: true),
      _ColDef(29, 29, 'Угол внутреннего трения, град', ['15'], [8], vertical: true),
    ]);
    for (final c in hiddenCols) {
      sh.setWidth(c, 2);
    }

    // Коды серий (если не заданы — нумеруем пробы по порядку).
    final seriesCodeByProbe = <int, String>{};
    int autoSeries = 0;
    for (int i = 0; i < project.probes.length; i++) {
      final code = project.probes[i].seriesCode.trim();
      autoSeries++;
      seriesCodeByProbe[i] = code.isNotEmpty ? code : '$autoSeries';
    }

    final sigmaTau = <int, List<math.Point<double>>>{};
    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final r = 2 + i;
      final ex = r + 1;
      final s = row.s;
      _writeInt(sh, 0, r, i + 1);
      _writeText(sh, 1, r, row.probe.objectName);
      _writeText(sh, 2, r, row.probe.code);
      _writeText(sh, 3, r, s.sampleNo);
      _writeText(sh, 4, r, 's');
      _writeText(sh, 5, r, seriesCodeByProbe[row.probeIndex]);
      _writeText(sh, 6, r, row.probe.wellNo);
      _writeNum(sh, 7, r, row.probe.intervalFrom, _fmt2);
      _writeNum(sh, 8, r, row.probe.intervalTo, _fmt2);
      _writeText(sh, 9, r, project.lithotype.name);
      _writeNum(sh, 10, r, s.diameterMm, _fmt2);
      _writeNum(sh, 11, r, s.heightMm, _fmt2);
      _writeNum(sh, 12, r, s.shearLoadKn, _fmt1);
      _writeNum(sh, 13, r, s.shearAngleDeg, _fmtInt);
      _writeFormula(sh, 14, r, '1000*M$ex*COS(RADIANS(N$ex))/(L$ex*K$ex)', _fmt1);
      _writeFormula(sh, 20, r, '1000*M$ex*SIN(RADIANS(N$ex))/(L$ex*K$ex)', _fmt1);

      final k = s.diameterMm! * s.heightMm!;
      final p = s.shearLoadKn! * 1000.0;
      final ang = s.shearAngleDeg! * math.pi / 180.0;
      sigmaTau.putIfAbsent(row.probeIndex, () => <math.Point<double>>[]).add(
        math.Point(p * math.sin(ang) / k, p * math.cos(ang) / k),
      );
    }

    // Средние τ и σ по группам «проба + угол среза».
    final groups = _groups(rows, (r) => '${r.probeIndex}|${r.s.shearAngleDeg}');
    for (final g in groups) {
      final r1 = 3 + g.first;
      final r2 = 3 + g.last;
      _writeMergedRowFormula(sh, 15, g, 'AVERAGE(O$r1:O$r2)', _fmt1);
      _writeMergedRowFormula(sh, 21, g, 'AVERAGE(U$r1:U$r2)', _fmt1);
    }

    // Пределы прочности на растяжение/сжатие и огибающая Мора-Кулона по пробе.
    final probeGroups = _groups(rows, (r) => r.probeIndex);
    for (final g in probeGroups) {
      final probeIndex = rows[g.first].probeIndex;
      final probe = project.probes[probeIndex];
      final tensile = _avgStrength(probe, const {PressTestKind.brazilian, PressTestKind.tension});
      final compressive = _avgStrength(probe, const {PressTestKind.compression});
      final fit = _fitMohrFromShear(sigmaTau[probeIndex] ?? const []);
      if (tensile != null) {
        _writeMergedValue(sh, 26, g, DoubleCellValue(tensile), _fmt1);
      } else {
        _styleMergedRange(sh, 26, g);
      }
      if (compressive != null) {
        _writeMergedValue(sh, 27, g, DoubleCellValue(compressive), _fmt1);
      } else {
        _styleMergedRange(sh, 27, g);
      }
      if (fit != null) {
        _writeMergedValue(sh, 28, g, DoubleCellValue(fit.c), _fmt1);
        _writeMergedValue(sh, 29, g, DoubleCellValue(fit.phiDeg), _fmtInt);
      } else {
        _styleMergedRange(sh, 28, g);
        _styleMergedRange(sh, 29, g);
      }
    }
    return _encode(excel, 'Косой срез');
  }

  // ---------------------------------------------------------------------
  // 6. Трёхосное сжатие
  // ---------------------------------------------------------------------
  static List<int>? buildTriaxial(BatchRoutingProject project) {
    final rows = _collectRows(
      project,
      (p, s) => s.triaxialVerticalLoadKn != null || s.triaxialLateralLoadKn != null,
    );
    if (rows.isEmpty) return null;

    final excel = _newExcel(['Трёхосное сжатие']);
    final sh = _Sheet(excel['Трёхосное сжатие']);
    const hiddenCols = [10, 11, 16, 17, 18];
    _writeHeader(sh, const [
      _ColDef(0, 0, '№', ['1'], [5], vertical: true),
      _ColDef(1, 4, 'Шифр пробы', ['2'], [9, 8, 7, 6], vertical: true),
      _ColDef(5, 5, 'Код', ['2'], [6], vertical: true),
      _ColDef(6, 6, '№ Скважины', ['3'], [12], vertical: true),
      _ColDef(7, 8, 'Интервал, м', ['4'], [7, 7]),
      _ColDef(9, 9, 'Литологический тип', ['5'], [11], vertical: true),
      _ColDef(10, 10, 'Диаметр, мм', [''], [2], vertical: true),
      _ColDef(11, 11, 'Высота, мм', [''], [2], vertical: true),
      _ColDef(12, 12, 'Разрушающая нагрузка, кН', ['8'], [9], vertical: true),
      _ColDef(13, 13, 'Боковое давление, МПа', ['9'], [8], vertical: true),
      _ColDef(14, 14, 'Предел прочности на сжатие, МПа', ['10'], [10], vertical: true),
      _ColDef(15, 15, 'Среднее значение прочности на сжатие, МПа', ['11'], [10], vertical: true),
      _ColDef(19, 19, 'Сцепление, МПа', ['12'], [8], vertical: true),
      _ColDef(20, 20, 'Угол внутреннего трения, град', ['13'], [8], vertical: true),
    ]);
    for (final c in hiddenCols) {
      sh.setWidth(c, 2);
    }

    final seriesCodeByProbe = <int, String>{};
    int autoSeries = 0;
    for (int i = 0; i < project.probes.length; i++) {
      final code = project.probes[i].seriesCode.trim();
      autoSeries++;
      seriesCodeByProbe[i] = code.isNotEmpty ? code : '$autoSeries';
    }

    final sigma1Sigma3 = <int, List<math.Point<double>>>{};
    final lateralByRow = <_R, int?>{};
    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final r = 2 + i;
      final ex = r + 1;
      final s = row.s;
      _writeInt(sh, 0, r, i + 1);
      _writeText(sh, 1, r, row.probe.objectName);
      _writeText(sh, 2, r, row.probe.code);
      _writeText(sh, 3, r, s.sampleNo);
      _writeText(sh, 4, r, 'tx');
      _writeText(sh, 5, r, seriesCodeByProbe[row.probeIndex]);
      _writeText(sh, 6, r, row.probe.wellNo);
      _writeNum(sh, 7, r, row.probe.intervalFrom, _fmt2);
      _writeNum(sh, 8, r, row.probe.intervalTo, _fmt2);
      _writeText(sh, 9, r, project.lithotype.name);
      _writeNum(sh, 10, r, s.diameterMm, _fmt2);
      _writeNum(sh, 11, r, s.heightMm, _fmt2);
      _writeNum(sh, 12, r, s.triaxialVerticalLoadKn, _fmt1);

      // Боковая нагрузка (кН) переводится в давление σ3 (МПа) по площади образца.
      int? sigma3Int;
      double? sigma3;
      if (s.triaxialLateralLoadKn != null &&
          s.diameterMm != null &&
          s.diameterMm! > 0) {
        final areaMm2 = math.pi * s.diameterMm! * s.diameterMm! / 4.0;
        sigma3 = 1000.0 * s.triaxialLateralLoadKn! / areaMm2;
        sigma3Int = sigma3.round();
      }
      lateralByRow[row] = sigma3Int;
      if (sigma3Int != null) {
        _writeInt(sh, 13, r, sigma3Int);
      } else {
        sh.set(13, r, null, _dataStyle(_fmt2));
      }
      if (s.triaxialVerticalLoadKn != null && s.diameterMm != null) {
        _writeFormula(sh, 14, r, '1000*M$ex/(PI()*K$ex^2/4)+N$ex', _fmt2);
      } else {
        sh.set(14, r, null, _dataStyle(_fmt2));
      }
      if (sigma3 != null && s.triaxialVerticalLoadKn != null && s.diameterMm != null) {
        final areaMm2 = math.pi * s.diameterMm! * s.diameterMm! / 4.0;
        final sigma1 = 1000.0 * s.triaxialVerticalLoadKn! / areaMm2 + sigma3;
        sigma1Sigma3.putIfAbsent(row.probeIndex, () => <math.Point<double>>[]).add(
          math.Point(sigma3, sigma1),
        );
      }
    }

    // Среднее σ1 по группам «проба + одинаковое боковое давление».
    final sigmaGroups = _groups(rows, (r) => '${r.probeIndex}|${lateralByRow[r]}');
    for (final g in sigmaGroups) {
      final r1 = 3 + g.first;
      final r2 = 3 + g.last;
      _writeMergedRowFormula(sh, 15, g, 'AVERAGE(O$r1:O$r2)', _fmt2);
    }

    // Сцепление C и угол внутреннего трения φ по кругам Мора (МНК σ1(σ3)).
    final probeGroups = _groups(rows, (r) => r.probeIndex);
    for (final g in probeGroups) {
      final probeIndex = rows[g.first].probeIndex;
      final fit = _fitMohrFromTriaxial(sigma1Sigma3[probeIndex] ?? const []);
      if (fit != null) {
        _writeMergedValue(sh, 19, g, DoubleCellValue(fit.c), _fmt1);
        _writeMergedValue(sh, 20, g, DoubleCellValue(fit.phiDeg), _fmtInt);
      } else {
        _styleMergedRange(sh, 19, g);
        _styleMergedRange(sh, 20, g);
      }
    }
    return _encode(excel, 'Трёхосное сжатие');
  }

  // ---------------------------------------------------------------------
  // 7. Скорость продольных и поперечных волн (УЗК)
  // ---------------------------------------------------------------------
  static List<int>? buildUltrasonic(BatchRoutingProject project) {
    final rows = _collectRows(
      project,
      (p, s) => (s.tpUs != null || s.tsUs != null) && s.heightMm != null && s.heightMm! > 0,
    );
    if (rows.isEmpty) return null;

    final excel = _newExcel(['Лист1']);
    final sh = _Sheet(excel['Лист1']);
    _writeHeader(sh, const [
      _ColDef(0, 0, '№', ['1'], [5]),
      _ColDef(1, 3, 'Шифр пробы', ['2'], [9, 8, 6]),
      _ColDef(4, 4, '№ Скважины', ['3'], [12]),
      _ColDef(5, 6, 'Интервал, м', ['4'], [7, 7]),
      _ColDef(7, 7, 'Литологический тип', ['5'], [11]),
      _ColDef(8, 8, 'База измерений, мм', ['6'], [8], vertical: true),
      _ColDef(9, 9, 'Время пробега продольной волны, мксек', ['7'], [8], vertical: true),
      _ColDef(10, 10, 'Время пробега поперечной волны, мксек', ['8'], [8], vertical: true),
      _ColDef(11, 11, 'Скорость продольной волны, м/сек', ['9'], [9], vertical: true),
      _ColDef(12, 12, 'Среднее значение скорости продольной волны, м/сек', ['10'], [10], vertical: true),
      _ColDef(13, 13, 'Скорость поперечной волны, м/сек', ['11'], [9], vertical: true),
      _ColDef(14, 14, 'Среднее значение скорости поперечной волны, м/сек', ['12'], [10], vertical: true),
      _ColDef(15, 15, 'Vp/Vs', ['13'], [7]),
      _ColDef(16, 16, 'Vp.ср/Vs.ср', ['14'], [7]),
    ]);

    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final r = 2 + i;
      final ex = r + 1;
      final s = row.s;
      _writeInt(sh, 0, r, i + 1);
      _writeText(sh, 1, r, row.probe.objectName);
      _writeText(sh, 2, r, row.probe.code);
      _writeText(sh, 3, r, _condLetter(s.condition));
      _writeText(sh, 4, r, row.probe.wellNo);
      _writeNum(sh, 5, r, row.probe.intervalFrom, _fmt2);
      _writeNum(sh, 6, r, row.probe.intervalTo, _fmt2);
      _writeText(sh, 7, r, project.lithotype.name);
      _writeNum(sh, 8, r, s.heightMm, _fmt2);
      _writeNum(sh, 9, r, s.tpUs, _fmt2);
      _writeNum(sh, 10, r, s.tsUs, _fmt2);
      if (s.tpUs != null && s.tpUs! > 0) {
        _writeFormula(sh, 11, r, 'I$ex*1000/J$ex', _fmt1);
      } else {
        sh.set(11, r, null, _dataStyle(_fmt1));
      }
      if (s.tsUs != null && s.tsUs! > 0) {
        _writeFormula(sh, 13, r, 'I$ex*1000/K$ex', _fmt1);
      } else {
        sh.set(13, r, null, _dataStyle(_fmt1));
      }
      if (s.tpUs != null && s.tsUs != null && s.tpUs! > 0 && s.tsUs! > 0) {
        _writeFormula(sh, 15, r, 'L$ex/N$ex', _fmt2);
      } else {
        sh.set(15, r, null, _dataStyle(_fmt2));
      }
    }
    final groups = _groups(rows, (r) => r.probeIndex);
    for (final g in groups) {
      final r1 = 3 + g.first;
      final r2 = 3 + g.last;
      final hasVp = g.any((i) => rows[i].s.tpUs != null && rows[i].s.tpUs! > 0);
      final hasVs = g.any((i) => rows[i].s.tsUs != null && rows[i].s.tsUs! > 0);
      if (hasVp) {
        _writeMergedRowFormula(sh, 12, g, 'AVERAGE(L$r1:L$r2)', _fmt1);
      } else {
        _styleMergedRange(sh, 12, g);
      }
      if (hasVs) {
        _writeMergedRowFormula(sh, 14, g, 'AVERAGE(N$r1:N$r2)', _fmt1);
      } else {
        _styleMergedRange(sh, 14, g);
      }
      if (hasVp && hasVs) {
        _writeMergedRowFormula(sh, 16, g, 'M$r1/O$r1', _fmt2);
      } else {
        _styleMergedRange(sh, 16, g);
      }
    }
    return _encode(excel, 'Лист1');
  }
}

// -------------------------------------------------------------------------
// Вспомогательные структуры и функции
// -------------------------------------------------------------------------

class _R {
  final int probeIndex;
  final ProbeGroup probe;
  final RoutedSample s;
  _R(this.probeIndex, this.probe, this.s);
}

class _ColDef {
  final int c1;
  final int c2;
  final String title;
  final List<String> graphs;
  final List<double> widths;
  final bool vertical;
  const _ColDef(this.c1, this.c2, this.title, this.graphs, this.widths, {this.vertical = false});
}

class _MohrFit {
  final double c;
  final double phiDeg;
  const _MohrFit(this.c, this.phiDeg);
}

const String _kFont = 'Tahoma';
const String _kHeaderBg = 'FFD9D9D9';

final NumFormat _fmtInt = NumFormat.standard_1; // 0
final NumFormat _fmt1 = NumFormat.custom(formatCode: '0.0');
final NumFormat _fmt2 = NumFormat.standard_2; // 0.00
final NumFormat _fmt3 = NumFormat.custom(formatCode: '0.000');
final NumFormat _fmtText = NumFormat.standard_49; // @

Border _thinBorder() => Border(borderStyle: BorderStyle.Thin);

CellStyle _headerStyle({bool vertical = false}) => CellStyle(
      fontFamily: _kFont,
      fontSize: 10,
      bold: true,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      backgroundColorHex: ExcelColor.fromHexString(_kHeaderBg),
      rotation: vertical ? 90 : 0,
      leftBorder: _thinBorder(),
      rightBorder: _thinBorder(),
      topBorder: _thinBorder(),
      bottomBorder: _thinBorder(),
    );

CellStyle _dataStyle([NumFormat? fmt]) => CellStyle(
      fontFamily: _kFont,
      fontSize: 10,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      numberFormat: fmt ?? _fmtText,
      leftBorder: _thinBorder(),
      rightBorder: _thinBorder(),
      topBorder: _thinBorder(),
      bottomBorder: _thinBorder(),
    );

class _Sheet {
  final Sheet sheet;
  _Sheet(this.sheet);

  static CellIndex _i(int c, int r) =>
      CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r);

  void styleRange(int c1, int r1, int c2, int r2, CellStyle st) {
    for (int r = r1; r <= r2; r++) {
      for (int c = c1; c <= c2; c++) {
        sheet.cell(_i(c, r)).cellStyle = st;
      }
    }
  }

  void set(int c, int r, CellValue? v, CellStyle st) {
    final cell = sheet.cell(_i(c, r));
    cell.value = v;
    cell.cellStyle = st;
  }

  void mergeSet(int c1, int r1, int c2, int r2, CellValue? v, CellStyle st) {
    if (c1 != c2 || r1 != r2) {
      sheet.merge(_i(c1, r1), _i(c2, r2), customValue: v);
    } else if (v != null) {
      sheet.cell(_i(c1, r1)).value = v;
    }
    styleRange(c1, r1, c2, r2, st);
  }

  void setWidth(int c, double w) => sheet.setColumnWidth(c, w);
}

Excel _newExcel(List<String> sheetNames) {
  final excel = Excel.createExcel();
  final def = excel.getDefaultSheet();
  if (def != null && def.isNotEmpty && def != sheetNames.first) {
    excel.rename(def, sheetNames.first);
  }
  for (final name in sheetNames.skip(1)) {
    excel[name];
  }
  excel.setDefaultSheet(sheetNames.first);
  return excel;
}

List<int>? _encode(Excel excel, String firstSheet) {
  excel.setDefaultSheet(firstSheet);
  final bytes = excel.encode();
  if (bytes == null || bytes.isEmpty) return null;
  return bytes;
}

void _writeHeader(_Sheet sh, List<_ColDef> cols) {
  for (final d in cols) {
    sh.mergeSet(
      d.c1,
      0,
      d.c2,
      0,
      d.title.isEmpty ? null : TextCellValue(d.title),
      _headerStyle(vertical: d.vertical),
    );
    if (d.graphs.length == 1) {
      sh.mergeSet(
        d.c1,
        1,
        d.c2,
        1,
        d.graphs[0].isEmpty ? null : TextCellValue(d.graphs[0]),
        _headerStyle(),
      );
    } else {
      for (int i = 0; i < d.graphs.length && d.c1 + i <= d.c2; i++) {
        sh.set(
          d.c1 + i,
          1,
          d.graphs[i].isEmpty ? null : TextCellValue(d.graphs[i]),
          _headerStyle(),
        );
      }
    }
    for (int i = 0; i < d.widths.length && d.c1 + i <= d.c2; i++) {
      sh.setWidth(d.c1 + i, d.widths[i]);
    }
  }
}

void _writeInt(_Sheet sh, int c, int r, int? v) {
  sh.set(c, r, v == null ? null : IntCellValue(v), _dataStyle(_fmtInt));
}

void _writeNum(_Sheet sh, int c, int r, double? v, NumFormat fmt) {
  sh.set(c, r, v == null ? null : DoubleCellValue(v), _dataStyle(fmt));
}

void _writeText(_Sheet sh, int c, int r, String? v) {
  sh.set(c, r, TextCellValue(v ?? ''), _dataStyle(_fmtText));
}

void _writeFormula(_Sheet sh, int c, int r, String formula, NumFormat fmt) {
  sh.set(c, r, FormulaCellValue(formula), _dataStyle(fmt));
}

/// Записывает формулу в первую строку группы и объединяет ячейки по вертикали.
void _writeMergedRowFormula(
  _Sheet sh,
  int col,
  List<int> groupRows,
  String formula, [
  NumFormat? fmt,
]) {
  final r1 = 2 + groupRows.first;
  final r2 = 2 + groupRows.last;
  sh.mergeSet(col, r1, col, r2, FormulaCellValue(formula), _dataStyle(fmt ?? _fmt2));
}

void _writeMergedValue(_Sheet sh, int col, List<int> groupRows, CellValue value, NumFormat fmt) {
  final r1 = 2 + groupRows.first;
  final r2 = 2 + groupRows.last;
  sh.mergeSet(col, r1, col, r2, value, _dataStyle(fmt));
}

void _styleMergedRange(_Sheet sh, int col, List<int> groupRows, [NumFormat? fmt]) {
  final r1 = 2 + groupRows.first;
  final r2 = 2 + groupRows.last;
  sh.styleRange(col, r1, col, r2, _dataStyle(fmt ?? _fmt2));
}

String _condLetter(String c) {
  switch (c) {
    case 'n':
      return 'n';
    case 'w':
      return 'w';
    case 'd':
      return 'c';
    default:
      return c;
  }
}

String _safeFilePart(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_');
  return cleaned.isEmpty ? 'партия' : cleaned;
}

List<_R> _collectRows(
  BatchRoutingProject project,
  bool Function(ProbeGroup probe, RoutedSample sample) test,
) {
  final rows = <_R>[];
  for (int i = 0; i < project.probes.length; i++) {
    final probe = project.probes[i];
    for (final s in probe.samples) {
      if (test(probe, s)) rows.add(_R(i, probe, s));
    }
  }
  return rows;
}

/// Группирует подряд идущие строки с одинаковым ключом (возвращает индексы в rows).
List<List<int>> _groups(List<_R> rows, Object Function(_R row) key) {
  final groups = <List<int>>[];
  Object? current;
  for (int i = 0; i < rows.length; i++) {
    final k = key(rows[i]);
    if (groups.isEmpty || k != current) {
      groups.add(<int>[i]);
      current = k;
    } else {
      groups.last.add(i);
    }
  }
  return groups;
}

/// Средняя прочность по образцам пробы для указанных методов пресса.
double? _avgStrength(ProbeGroup probe, Set<PressTestKind> kinds) {
  final vals = <double>[];
  for (final s in probe.samples) {
    if (!kinds.contains(s.pressKind)) continue;
    final v = s.pressStrengthMpa;
    if (v != null && v > 0) vals.add(v);
  }
  if (vals.isEmpty) return null;
  return vals.reduce((a, b) => a + b) / vals.length;
}

/// Линейная регрессия y = a + b*x (МНК). Возвращает (a, b) или null.
List<double>? _linearFit(List<math.Point<double>> pts) {
  if (pts.length < 2) return null;
  double sx = 0, sy = 0, sxx = 0, sxy = 0;
  for (final p in pts) {
    sx += p.x;
    sy += p.y;
    sxx += p.x * p.x;
    sxy += p.x * p.y;
  }
  final n = pts.length.toDouble();
  final denom = n * sxx - sx * sx;
  if (denom.abs() < 1e-12) return null;
  final b = (n * sxy - sx * sy) / denom;
  final a = (sy - b * sx) / n;
  return [a, b];
}

/// Огибающая Мора-Кулона по точкам (σ, τ): τ = C + σ·tg(φ).
_MohrFit? _fitMohrFromShear(List<math.Point<double>> points) {
  final fit = _linearFit(points);
  if (fit == null) return null;
  final c = fit[0];
  final slope = fit[1];
  if (slope <= 0) return null;
  final phi = math.atan(slope) * 180.0 / math.pi;
  return _MohrFit(c, phi);
}

/// Круги Мора для трёхосных испытаний: σ1 = σ3·tg²(45°+φ/2) + 2C·tg(45°+φ/2).
/// Линейная аппроксимация σ1 = a + b·σ3 → φ = 2·(atan(√b) − 45°), C = a/(2√b).
_MohrFit? _fitMohrFromTriaxial(List<math.Point<double>> points) {
  final fit = _linearFit(points);
  if (fit == null) return null;
  final a = fit[0];
  final b = fit[1];
  if (b <= 0) return null;
  final sqrtB = math.sqrt(b);
  final phi = 2.0 * (math.atan(sqrtB) * 180.0 / math.pi - 45.0);
  final c = a / (2.0 * sqrtB);
  return _MohrFit(c, phi);
}
