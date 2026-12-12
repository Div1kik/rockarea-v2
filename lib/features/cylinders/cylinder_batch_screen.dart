import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../deformation/lithotype_db.dart';

class CylinderSampleRow {
  String cipher;
  String condition; // 'n', 'w', 'h'

  // 1. Геометрия (диаметр d и длина h в мм)
  double diameterMm;
  double heightMm;

  // 2. Влажность: по умолчанию целиком (m_нач и m_кон), опционально через бюкс
  bool weighWholeSample;
  double? initialMassG; // m_нач (влажный образец целиком), г
  double? finalMassG;   // m_кон (сухой образец целиком), г

  String boxNumber;
  double? boxEmptyG;   // m0
  double? boxWetG;     // m1
  double? boxDryG;     // m2

  // 3. Плотность: 0 = геометрическая (масса / объем цилиндра), 1 = гидростатическая (в воде)
  int densityMethod;
  double? airMassG;         // m1 на воздухе, г
  double? paraffinedMassG;  // m2 с парафином на воздухе, г (опционально)
  double? waterMassG;       // m3 в воде, г

  // 4. Ультразвук (ГОСТ 21153.7-75)
  double? usBaseMm;
  double? tpUs;
  double? tsUs;

  // 5. Пресс (разрушающая нагрузка P, кН)
  double loadKn;

  CylinderSampleRow({
    this.cipher = '',
    this.condition = 'n',
    this.diameterMm = 0.0,
    this.heightMm = 0.0,
    this.weighWholeSample = true,
    this.initialMassG,
    this.finalMassG,
    this.boxNumber = '',
    this.boxEmptyG,
    this.boxWetG,
    this.boxDryG,
    this.densityMethod = 0,
    this.airMassG,
    this.paraffinedMassG,
    this.waterMassG,
    this.usBaseMm,
    this.tpUs,
    this.tsUs,
    this.loadKn = 0.0,
  });

  double get areaCm2 => diameterMm > 0 ? (math.pi * math.pow(diameterMm / 10.0, 2)) / 4.0 : 0.0;

  double get volumeCm3 => (areaCm2 > 0 && heightMm > 0) ? areaCm2 * (heightMm / 10.0) : 0.0;

  double get hdRatio => (diameterMm > 0 && heightMm > 0) ? heightMm / diameterMm : 0.0;

  /// Расчет влажности W, %: целиком (m_нач - m_кон) / m_кон * 100 или по бюксу
  double? get moisturePercent {
    if (weighWholeSample) {
      if (initialMassG == null || finalMassG == null) return null;
      if (finalMassG! <= 0.01 || initialMassG! < finalMassG!) return null;
      return ((initialMassG! - finalMassG!) / finalMassG!) * 100.0;
    } else {
      if (boxEmptyG == null || boxWetG == null || boxDryG == null) return null;
      final drySoil = boxDryG! - boxEmptyG!;
      final water = boxWetG! - boxDryG!;
      if (drySoil <= 0.01 || water < 0) return null;
      return (water / drySoil) * 100.0;
    }
  }

  double? get effectiveAirMassG {
    if (airMassG != null && airMassG! > 0) return airMassG;
    if (weighWholeSample && initialMassG != null && initialMassG! > 0) return initialMassG;
    return null;
  }

  double? get densityGcm3 {
    final mAir = effectiveAirMassG;
    if (mAir == null || mAir <= 0) return null;
    if (densityMethod == 0) {
      if (volumeCm3 <= 0) return null;
      return mAir / volumeCm3;
    } else {
      if (waterMassG == null) return null;
      const double rhoW = 1.0;
      const double rhoP = 0.90;
      final double m1 = mAir;
      final double m2 = (paraffinedMassG != null && paraffinedMassG! >= m1) ? paraffinedMassG! : m1;
      final double m3 = waterMassG!;
      final double vol = ((m2 - m3) / rhoW) - ((m2 - m1) / rhoP);
      if (vol <= 0.01) return null;
      return m1 / vol;
    }
  }

  double? get dryDensityGcm3 {
    final rho = densityGcm3;
    if (rho == null) return null;
    final w = moisturePercent ?? 0.0;
    return rho / (1.0 + 0.01 * w);
  }

  double? porosityPercent(double rhoSDefault) {
    final rhoD = dryDensityGcm3;
    if (rhoD == null || rhoD >= rhoSDefault) return null;
    return ((rhoSDefault - rhoD) / rhoSDefault) * 100.0;
  }

  double get effectiveUsBaseMm => (usBaseMm != null && usBaseMm! > 0) ? usBaseMm! : heightMm;

  double? get vpMs {
    if (effectiveUsBaseMm <= 0 || tpUs == null || tpUs! <= 0) return null;
    return (effectiveUsBaseMm / tpUs!) * 1000.0;
  }

  double? get vsMs {
    if (effectiveUsBaseMm <= 0 || tsUs == null || tsUs! <= 0) return null;
    return (effectiveUsBaseMm / tsUs!) * 1000.0;
  }

  double? get dynamicNu {
    final vp = vpMs;
    final vs = vsMs;
    if (vp == null || vs == null || vp <= vs * 1.15) return null;
    final vp2 = vp * vp;
    final vs2 = vs * vs;
    return (vp2 - 2.0 * vs2) / (2.0 * (vp2 - vs2));
  }

  double? dynamicEGpa(double fallbackRhoGcm3) {
    final vp = vpMs;
    final vs = vsMs;
    if (vp == null || vs == null || vp <= vs * 1.15) return null;
    final double rhoKgM3 = (densityGcm3 ?? fallbackRhoGcm3) * 1000.0;
    final vp2 = vp * vp;
    final vs2 = vs * vs;
    final double ePa = rhoKgM3 * vs2 * ((3.0 * vp2 - 4.0 * vs2) / (vp2 - vs2));
    return ePa / 1e9;
  }

  double get compressionRcMpa {
    if (areaCm2 <= 0 || loadKn <= 0) return 0.0;
    return (10.0 * loadKn) / areaCm2;
  }

  double get tensileSplittingMpa {
    if (diameterMm <= 0 || heightMm <= 0 || loadKn <= 0) return 0.0;
    final double dCm = diameterMm / 10.0;
    final double hCm = heightMm / 10.0;
    return (20.0 * loadKn) / (math.pi * dCm * hCm);
  }

  Map<String, dynamic> toJson() => {
        'cipher': cipher,
        'condition': condition,
        'diameterMm': diameterMm,
        'heightMm': heightMm,
        'weighWholeSample': weighWholeSample,
        'initialMassG': initialMassG,
        'finalMassG': finalMassG,
        'boxNumber': boxNumber,
        'boxEmptyG': boxEmptyG,
        'boxWetG': boxWetG,
        'boxDryG': boxDryG,
        'densityMethod': densityMethod,
        'airMassG': airMassG,
        'paraffinedMassG': paraffinedMassG,
        'waterMassG': waterMassG,
        'usBaseMm': usBaseMm,
        'tpUs': tpUs,
        'tsUs': tsUs,
        'loadKn': loadKn,
      };

  factory CylinderSampleRow.fromJson(Map<String, dynamic> json) => CylinderSampleRow(
        cipher: json['cipher'] as String? ?? '',
        condition: json['condition'] as String? ?? 'n',
        diameterMm: (json['diameterMm'] as num?)?.toDouble() ?? 0.0,
        heightMm: (json['heightMm'] as num?)?.toDouble() ?? 0.0,
        weighWholeSample: json['weighWholeSample'] as bool? ?? true,
        initialMassG: (json['initialMassG'] as num?)?.toDouble(),
        finalMassG: (json['finalMassG'] as num?)?.toDouble(),
        boxNumber: json['boxNumber'] as String? ?? '',
        boxEmptyG: (json['boxEmptyG'] as num?)?.toDouble(),
        boxWetG: (json['boxWetG'] as num?)?.toDouble(),
        boxDryG: (json['boxDryG'] as num?)?.toDouble(),
        densityMethod: (json['densityMethod'] as num?)?.toInt() ?? 0,
        airMassG: (json['airMassG'] as num?)?.toDouble(),
        paraffinedMassG: (json['paraffinedMassG'] as num?)?.toDouble(),
        waterMassG: (json['waterMassG'] as num?)?.toDouble(),
        usBaseMm: (json['usBaseMm'] as num?)?.toDouble(),
        tpUs: (json['tpUs'] as num?)?.toDouble(),
        tsUs: (json['tsUs'] as num?)?.toDouble(),
        loadKn: (json['loadKn'] as num?)?.toDouble() ?? 0.0,
      );
}

class CylinderBatchRecord {
  final String id;
  final String date;
  String batchTitle;
  String borehole;
  String interval;
  String lithotypeId;
  int strengthTestType; // 0 = Одноосное сжатие, 1 = Растяжение/раскалывание
  List<CylinderSampleRow> rows;

  CylinderBatchRecord({
    required this.id,
    required this.date,
    this.batchTitle = '',
    this.borehole = '',
    this.interval = '',
    this.lithotypeId = 'unknown_rock',
    this.strengthTestType = 0,
    List<CylinderSampleRow>? rows,
  }) : rows = rows ?? List.generate(5, (_) => CylinderSampleRow());

  LithotypeProfile get lithotype => LithotypeDatabase.getById(lithotypeId);

  double strengthValueFor(CylinderSampleRow r) =>
      strengthTestType == 0 ? r.compressionRcMpa : r.tensileSplittingMpa;

  List<double> get validStrengths =>
      rows.map(strengthValueFor).where((v) => v > 0).toList();

  double get avgStrengthMpa {
    final vals = validStrengths;
    if (vals.isEmpty) return 0.0;
    return vals.reduce((a, b) => a + b) / vals.length;
  }

  double get variationPercent {
    final vals = validStrengths;
    if (vals.length < 2) return 0.0;
    final mean = avgStrengthMpa;
    if (mean <= 0) return 0.0;
    final sqSum = vals.fold<double>(0.0, (sum, v) => sum + math.pow(v - mean, 2));
    final sd = math.sqrt(sqSum / (vals.length - 1));
    return (sd / mean) * 100.0;
  }

  double? get avgDensityGcm3 {
    final vals = rows.map((r) => r.densityGcm3).whereType<double>().toList();
    if (vals.isEmpty) return null;
    return vals.reduce((a, b) => a + b) / vals.length;
  }

  double? get avgMoisturePercent {
    final vals = rows.map((r) => r.moisturePercent).whereType<double>().toList();
    if (vals.isEmpty) return null;
    return vals.reduce((a, b) => a + b) / vals.length;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'batchTitle': batchTitle,
        'borehole': borehole,
        'interval': interval,
        'lithotypeId': lithotypeId,
        'strengthTestType': strengthTestType,
        'rows': rows.map((r) => r.toJson()).toList(),
      };

  factory CylinderBatchRecord.fromJson(Map<String, dynamic> json) => CylinderBatchRecord(
        id: json['id'] as String? ?? '',
        date: json['date'] as String? ?? '',
        batchTitle: json['batchTitle'] as String? ?? '',
        borehole: json['borehole'] as String? ?? '',
        interval: json['interval'] as String? ?? '',
        lithotypeId: json['lithotypeId'] as String? ?? 'unknown_rock',
        strengthTestType: (json['strengthTestType'] as num?)?.toInt() ?? 0,
        rows: (json['rows'] as List<dynamic>?)
            ?.map((e) => CylinderSampleRow.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class CylinderBatchStorage {
  static const String _key = 'rockarea_cylinder_batches_v1';

  static Future<List<CylinderBatchRecord>> getRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => CylinderBatchRecord.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveRecord(CylinderBatchRecord record) async {
    final prefs = await SharedPreferences.getInstance();
    final list = await getRecords();
    final idx = list.indexWhere((r) => r.id == record.id);
    if (idx != -1) {
      list[idx] = record;
    } else {
      list.insert(0, record);
    }
    await prefs.setString(_key, jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  static Future<void> deleteRecord(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final list = await getRecords();
    list.removeWhere((r) => r.id == id);
    await prefs.setString(_key, jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  /// Кодирует строку в Windows-1251 для корректного открытия двойным кликом в русском Excel
  static List<int> _encodeCp1251(String text) {
    final out = <int>[];
    for (final rune in text.runes) {
      if (rune < 0x80) {
        out.add(rune);
      } else if (rune >= 0x0410 && rune <= 0x042F) {
        out.add(0xC0 + (rune - 0x0410)); // А..Я
      } else if (rune >= 0x0430 && rune <= 0x044F) {
        out.add(0xE0 + (rune - 0x0430)); // а..я
      } else if (rune == 0x0401) {
        out.add(0xA8); // Ё
      } else if (rune == 0x0451) {
        out.add(0xB8); // ё
      } else if (rune == 0x2014 || rune == 0x2013) {
        out.add(0x2D); // — / – -> -
      } else if (rune == 0x2022) {
        out.add(0xB7); // •
      } else if (rune == 0x03BD || rune == 0x03BC) {
        out.add(0x6D); // греческие символы -> латинская m
      } else if (rune == 0x00B2) {
        out.add(0x32); // ² -> 2
      } else if (rune == 0x00B3) {
        out.add(0x33); // ³ -> 3
      } else {
        out.add(0x3F); // ?
      }
    }
    return out;
  }

  static String _fmtNum(double? v, int decimals) =>
      v != null ? v.toStringAsFixed(decimals).replaceAll('.', ',') : '';

  static Future<void> exportCsv({
    required BuildContext context,
    required CylinderBatchRecord record,
    bool useCp1251 = true,
  }) async {
    final sb = StringBuffer();
    final testName = record.strengthTestType == 0
        ? 'ОДНООСНОЕ СЖАТИЕ (ГОСТ 21153.2-84)'
        : 'ОДНООСНОЕ РАСТЯЖЕНИЕ / РАСКАЛЫВАНИЕ (ГОСТ 21153.3-85)';

    sb.write('ЖУРНАЛ ИСПЫТАНИЙ ОБРАЗЦОВ — $testName\r\n');
    sb.write('Партия;${record.batchTitle.isNotEmpty ? record.batchTitle : record.id};Дата;${record.date}\r\n');
    sb.write('Скважина;${record.borehole};Интервал;${record.interval};Порода;${record.lithotype.name}\r\n');
    sb.write('\r\n');
    sb.write(
      '№;'
      'Шифр;'
      'd, мм;'
      'h, мм;'
      'Площадь A, см2;'
      'Объем V, см3;'
      'm нач, г;'
      'm кон, г;'
      'Влажность W, %;'
      'Плотность rho, г/см3;'
      'Плотн. сух. rho_d, г/см3;'
      'Vp, м/с;'
      'Vs, м/с;'
      'E дин, ГПа;'
      'nu дин;'
      'Нагрузка P, кН;'
      '${record.strengthTestType == 0 ? "Прочность Rc, МПа" : "Прочность sigma_p, МПа"};'
      'Среднее по партии, МПа\r\n',
    );

    final avgVal = record.avgStrengthMpa > 0 ? record.avgStrengthMpa.toStringAsFixed(1).replaceAll('.', ',') : '';

    for (int i = 0; i < record.rows.length; i++) {
      final r = record.rows[i];
      final areaVal = r.areaCm2 > 0 ? r.areaCm2.toStringAsFixed(2).replaceAll('.', ',') : '';
      final volVal = r.volumeCm3 > 0 ? r.volumeCm3.toStringAsFixed(2).replaceAll('.', ',') : '';
      final mInitStr = _fmtNum(r.initialMassG, 2);
      final mFinStr = _fmtNum(r.finalMassG, 2);
      final wStr = _fmtNum(r.moisturePercent, 2);
      final rhoStr = _fmtNum(r.densityGcm3, 3);
      final rhoDStr = _fmtNum(r.dryDensityGcm3, 3);
      final vpStr = _fmtNum(r.vpMs, 0);
      final vsStr = _fmtNum(r.vsMs, 0);
      final eDyn = r.dynamicEGpa(record.lithotype.rhoSDefault);
      final eDynStr = _fmtNum(eDyn, 2);
      final nuDynStr = _fmtNum(r.dynamicNu, 3);
      final pStr = r.loadKn > 0 ? r.loadKn.toStringAsFixed(2).replaceAll('.', ',') : '';
      final strVal = record.strengthValueFor(r);
      final strValFormatted = strVal > 0 ? strVal.toStringAsFixed(1).replaceAll('.', ',') : '';

      sb.write(
        '${i + 1};'
        '${r.cipher};'
        '${r.diameterMm > 0 ? r.diameterMm.toStringAsFixed(2).replaceAll('.', ',') : ""};'
        '${r.heightMm > 0 ? r.heightMm.toStringAsFixed(2).replaceAll('.', ',') : ""};'
        '$areaVal;'
        '$volVal;'
        '$mInitStr;'
        '$mFinStr;'
        '$wStr;'
        '$rhoStr;'
        '$rhoDStr;'
        '$vpStr;'
        '$vsStr;'
        '$eDynStr;'
        '$nuDynStr;'
        '$pStr;'
        '$strValFormatted;'
        '${i == 0 ? avgVal : ""}\r\n',
      );
    }

    final rawStr = sb.toString();
    final List<int> bytes = useCp1251
        ? _encodeCp1251(rawStr)
        : <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(rawStr)];

    final safeTitle = (record.batchTitle.isNotEmpty ? record.batchTitle : record.id)
        .replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_');
    final filename = 'Журнал_цилиндров_$safeTitle.csv';

    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    File? file;
    try {
      if (isDesktop) {
        final savePath = await FilePicker.platform.saveFile(
          dialogTitle: 'Сохранить журнал цилиндров (CSV)',
          fileName: filename,
          type: FileType.custom,
          allowedExtensions: const ['csv'],
        );
        if (savePath == null || savePath.trim().isEmpty) return;
        file = File(savePath);
        await file.writeAsBytes(bytes, flush: true);
      } else {
        Directory? target;
        for (final cand in [Directory('/storage/emulated/0/Documents/RockArea'), Directory('/storage/emulated/0/Download/RockArea')]) {
          try { if (!await cand.exists()) await cand.create(recursive: true); target = cand; break; } catch (_) {}
        }
        target ??= Directory('${(await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory()).path}/RockArea');
        if (!await target.exists()) await target.create(recursive: true);
        file = File('${target.path}/$filename');
        await file.writeAsBytes(bytes, flush: true);
      }
    } catch (_) {
      if (isDesktop) return;
      final dir = await getApplicationDocumentsDirectory();
      final rockDir = Directory('${dir.path}/RockArea');
      if (!await rockDir.exists()) await rockDir.create(recursive: true);
      file = File('${rockDir.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF059669),
          content: Text('Файл сохранён:\n${file.path}'),
          action: SnackBarAction(
            label: isDesktop ? 'Открыть папку' : 'Поделиться',
            textColor: Colors.white,
            onPressed: () async {
              if (isDesktop) {
                if (!kIsWeb && Platform.isWindows) {
                  await Process.run('explorer.exe', ['/select,', file!.path]);
                } else if (!kIsWeb && Platform.isMacOS) {
                  await Process.run('open', ['-R', file!.path]);
                } else if (!kIsWeb && Platform.isLinux) {
                  await Process.run('xdg-open', [file!.parent.path]);
                }
              } else {
                await Share.shareXFiles([XFile(file!.path)]);
              }
            },
          ),
        ),
      );
    }
  }

  static Future<void> exportLimsJson({
    required BuildContext context,
    required CylinderBatchRecord record,
  }) async {
    final jsonText = const JsonEncoder.withIndent('  ').convert(record.toJson());
    final bytes = utf8.encode(jsonText);
    final safeTitle = (record.batchTitle.isNotEmpty ? record.batchTitle : record.id)
        .replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_');
    final filename = 'LIMS_пакет_$safeTitle.json';

    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    File? file;
    try {
      if (isDesktop) {
        final savePath = await FilePicker.platform.saveFile(
          dialogTitle: 'Сохранить JSON (LIMS)',
          fileName: filename,
          type: FileType.custom,
          allowedExtensions: const ['json'],
        );
        if (savePath == null || savePath.trim().isEmpty) return;
        file = File(savePath);
        await file.writeAsBytes(bytes, flush: true);
      } else {
        Directory? target;
        for (final cand in [Directory('/storage/emulated/0/Documents/RockArea'), Directory('/storage/emulated/0/Download/RockArea')]) {
          try { if (!await cand.exists()) await cand.create(recursive: true); target = cand; break; } catch (_) {}
        }
        target ??= Directory('${(await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory()).path}/RockArea');
        if (!await target.exists()) await target.create(recursive: true);
        file = File('${target.path}/$filename');
        await file.writeAsBytes(bytes, flush: true);
      }
    } catch (_) {
      if (isDesktop) return;
      final dir = await getApplicationDocumentsDirectory();
      final rockDir = Directory('${dir.path}/RockArea');
      if (!await rockDir.exists()) await rockDir.create(recursive: true);
      file = File('${rockDir.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF2563EB),
          content: Text('Файл сохранён:\n${file.path}'),
          action: SnackBarAction(
            label: isDesktop ? 'Открыть папку' : 'Поделиться',
            textColor: Colors.white,
            onPressed: () async {
              if (isDesktop) {
                if (!kIsWeb && Platform.isWindows) {
                  await Process.run('explorer.exe', ['/select,', file!.path]);
                } else if (!kIsWeb && Platform.isMacOS) {
                  await Process.run('open', ['-R', file!.path]);
                } else if (!kIsWeb && Platform.isLinux) {
                  await Process.run('xdg-open', [file!.parent.path]);
                }
              } else {
                await Share.shareXFiles([XFile(file!.path)]);
              }
            },
          ),
        ),
      );
    }
  }
}

class CylinderBatchModuleScreen extends StatefulWidget {
  const CylinderBatchModuleScreen({super.key});

  @override
  State<CylinderBatchModuleScreen> createState() => _CylinderBatchModuleScreenState();
}

class _CylinderBatchModuleScreenState extends State<CylinderBatchModuleScreen> {
  List<CylinderBatchRecord> _records = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await CylinderBatchStorage.getRecords();
    if (mounted) {
      setState(() {
        _records = list;
        _loading = false;
      });
    }
  }

  Future<void> _openEditor([CylinderBatchRecord? record]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CylinderBatchEditorScreen(existingRecord: record)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Журнал образцов (ГОСТ 21153)'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF2563EB),
        foregroundColor: Colors.white,
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add),
        label: const Text('Новая партия', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _records.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: const BoxDecoration(color: Color(0xFFEFF6FF), shape: BoxShape.circle),
                          child: const Icon(Icons.view_column_outlined, size: 42, color: Color(0xFF2563EB)),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Нет партий образцов',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Поточный электронный журнал: обмер (d, h), влажность целиком или в бюксе, плотность, ультразвук и пресс.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2563EB),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => _openEditor(),
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Создать партию', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                )
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                      itemCount: _records.length,
                  itemBuilder: (context, idx) {
                    final r = _records[idx];
                    final isComp = r.strengthTestType == 0;
                    return Card(
                      color: Colors.white,
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _openEditor(r),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      r.batchTitle.isNotEmpty ? r.batchTitle : r.id,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: isComp ? const Color(0xFFEFF6FF) : const Color(0xFFECFDF5),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      isComp ? 'Сжатие Rc' : 'Растяжение σp',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: isComp ? const Color(0xFF2563EB) : const Color(0xFF059669),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFF94A3B8)),
                                    onPressed: () async {
                                      await CylinderBatchStorage.deleteRecord(r.id);
                                      _load();
                                    },
                                  ),
                                ],
                              ),
                              Text(
                                '${r.lithotype.name} • Строк: ${r.rows.length} • ${r.date}',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Среднее ${isComp ? "Rc" : "σp"} = ${r.avgStrengthMpa.toStringAsFixed(1)} МПа'
                                '${r.avgDensityGcm3 != null ? ' • ρ = ${r.avgDensityGcm3!.toStringAsFixed(2)} г/см³' : ''}'
                                '${r.avgMoisturePercent != null ? ' • W = ${r.avgMoisturePercent!.toStringAsFixed(1)}%' : ''}',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                  ),
                ),
    );
  }
}

class CylinderBatchEditorScreen extends StatefulWidget {
  final CylinderBatchRecord? existingRecord;
  const CylinderBatchEditorScreen({super.key, this.existingRecord});

  @override
  State<CylinderBatchEditorScreen> createState() => _CylinderBatchEditorScreenState();
}

class _CylinderBatchEditorScreenState extends State<CylinderBatchEditorScreen>
    with SingleTickerProviderStateMixin {
  late CylinderBatchRecord _record;
  late TabController _tabCtrl;
  late TextEditingController _titleCtrl;
  late TextEditingController _boreholeCtrl;
  late TextEditingController _intervalCtrl;
  bool _headerCollapsed = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    _record = widget.existingRecord ??
        CylinderBatchRecord(
          id: 'Партия #${now.millisecondsSinceEpoch.toString().substring(8)}',
          date: dateStr,
        );

    _titleCtrl = TextEditingController(text: _record.batchTitle);
    _boreholeCtrl = TextEditingController(text: _record.borehole);
    _intervalCtrl = TextEditingController(text: _record.interval);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _titleCtrl.dispose();
    _boreholeCtrl.dispose();
    _intervalCtrl.dispose();
    super.dispose();
  }

  void _syncHeader() {
    _record.batchTitle = _titleCtrl.text.trim();
    _record.borehole = _boreholeCtrl.text.trim();
    _record.interval = _intervalCtrl.text.trim();
  }

  void _addRow() {
    final bool wholeDefault = _record.rows.isNotEmpty ? _record.rows.last.weighWholeSample : true;
    setState(() {
      _record.rows.add(CylinderSampleRow(weighWholeSample: wholeDefault));
    });
  }

  void _addFiveRows() {
    final bool wholeDefault = _record.rows.isNotEmpty ? _record.rows.last.weighWholeSample : true;
    setState(() {
      for (int i = 0; i < 5; i++) {
        _record.rows.add(CylinderSampleRow(weighWholeSample: wholeDefault));
      }
    });
  }

  void _setAllWholeMode(bool whole) {
    setState(() {
      for (final r in _record.rows) {
        r.weighWholeSample = whole;
      }
    });
  }

  Future<void> _save() async {
    _syncHeader();
    await CylinderBatchStorage.saveRecord(_record);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Color(0xFF059669), content: Text('Партия сохранена!')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncHeader();
    final isComp = _record.strengthTestType == 0;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(_record.batchTitle.isNotEmpty ? _record.batchTitle : 'Журнал партии'),
        actions: [
          IconButton(
            icon: Icon(
              _headerCollapsed ? Icons.unfold_more : Icons.unfold_less,
              color: const Color(0xFF475569),
            ),
            tooltip: _headerCollapsed ? 'Развернуть шапку' : 'Свернуть шапку',
            onPressed: () => setState(() => _headerCollapsed = !_headerCollapsed),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.file_download_outlined, color: Color(0xFF2563EB)),
            tooltip: 'Экспорт ведомости',
            onSelected: (val) async {
              await _save();
              if (!context.mounted) return;
              if (val == 'csv_1251') {
                CylinderBatchStorage.exportCsv(context: context, record: _record, useCp1251: true);
              } else if (val == 'csv_utf8') {
                CylinderBatchStorage.exportCsv(context: context, record: _record, useCp1251: false);
              } else if (val == 'json') {
                CylinderBatchStorage.exportLimsJson(context: context, record: _record);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'csv_1251', child: Text('Excel (.csv, Windows-1251)')),
              PopupMenuItem(value: 'csv_utf8', child: Text('Таблица (.csv, UTF-8)')),
              PopupMenuItem(value: 'json', child: Text('Пакет для ПК / LIMS (.json)')),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.save_outlined, color: Color(0xFF2563EB)),
            tooltip: 'Сохранить',
            onPressed: _save,
          ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          labelColor: const Color(0xFF2563EB),
          unselectedLabelColor: const Color(0xFF64748B),
          indicatorColor: const Color(0xFF2563EB),
          labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
          tabs: const [
            Tab(text: '1. Обмер (d, h)'),
            Tab(text: '2. W / Плотность'),
            Tab(text: '3. Ультразвук'),
            Tab(text: '4. Пресс (P)'),
          ],
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
        children: [
          if (!_headerCollapsed) ...[
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _titleCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Партия / Проба',
                            border: OutlineInputBorder(),
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<String>(
                          value: _record.lithotypeId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Порода',
                            border: OutlineInputBorder(),
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          ),
                          items: LithotypeDatabase.profiles
                              .map((p) => DropdownMenuItem(
                                    value: p.id,
                                    child: Text(p.name.split('/').first.trim(), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                                  ))
                              .toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _record.lithotypeId = val);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          selected: isComp,
                          selectedColor: const Color(0xFF2563EB),
                          label: Text(
                            'Сжатие Rc',
                            style: TextStyle(fontSize: 11, color: isComp ? Colors.white : const Color(0xFF334155)),
                          ),
                          onSelected: (_) => setState(() => _record.strengthTestType = 0),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          selected: !isComp,
                          selectedColor: const Color(0xFF059669),
                          label: Text(
                            'Растяжение σp',
                            style: TextStyle(fontSize: 11, color: !isComp ? Colors.white : const Color(0xFF334155)),
                          ),
                          onSelected: (_) => setState(() => _record.strengthTestType = 1),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
          ],
          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                _buildGeometryTab(),
                _buildMoistureDensityTab(),
                _buildUltrasonicTab(),
                _buildPressTab(),
              ],
            ),
          ),
        ],
          ),
        ),
      ),
    );
  }

  Widget _buildRowControls() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          OutlinedButton.icon(
            onPressed: _addRow,
            icon: const Icon(Icons.add, size: 15),
            label: const Text('+1 строка', style: TextStyle(fontSize: 11)),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _addFiveRows,
            icon: const Icon(Icons.playlist_add, size: 15),
            label: const Text('+5 строк', style: TextStyle(fontSize: 11)),
          ),
        ],
      ),
    );
  }

  Widget _buildGeometryTab() {
    final isComp = _record.strengthTestType == 0;
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 28),
      children: [
        for (int i = 0; i < _record.rows.length; i++) _buildGeometryRowCard(i, isComp),
        _buildRowControls(),
      ],
    );
  }

  Widget _buildGeometryRowCard(int index, bool isComp) {
    final r = _record.rows[index];
    final ratio = r.hdRatio;
    final bool ratioWarn = ratio > 0 && (isComp ? (ratio < 1.75 || ratio > 2.25) : (ratio < 0.45 || ratio > 1.15));

    return Card(
      color: ratioWarn ? const Color(0xFFFFFBEB) : Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: ratioWarn ? const Color(0xFFF59E0B) : const Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: Text(
                '${index + 1}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF2563EB)),
              ),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 84,
              child: TextFormField(
                initialValue: r.cipher,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  hintText: 'Шифр',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                ),
                onChanged: (v) => r.cipher = v.trim(),
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: TextFormField(
                initialValue: r.diameterMm > 0 ? r.diameterMm.toString() : '',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'd, мм',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                ),
                onChanged: (v) => setState(() => r.diameterMm = double.tryParse(v.replaceAll(',', '.')) ?? 0.0),
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: TextFormField(
                initialValue: r.heightMm > 0 ? r.heightMm.toString() : '',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'h, мм',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                ),
                onChanged: (v) => setState(() => r.heightMm = double.tryParse(v.replaceAll(',', '.')) ?? 0.0),
              ),
            ),
            if (r.areaCm2 > 0) ...[
              const SizedBox(width: 6),
              SizedBox(
                width: 54,
                child: Text(
                  '${r.areaCm2.toStringAsFixed(1)}\nсм²',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: ratioWarn ? const Color(0xFFD97706) : const Color(0xFF059669),
                  ),
                ),
              ),
            ],
            if (_record.rows.length > 1)
              InkWell(
                onTap: () => setState(() => _record.rows.removeAt(index)),
                child: const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.close, size: 15, color: Color(0xFF94A3B8)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMoistureDensityTab() {
    final bool allWhole = _record.rows.isNotEmpty && _record.rows.every((r) => r.weighWholeSample);

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 28),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                selected: allWhole,
                selectedColor: const Color(0xFF2563EB),
                label: Text(
                  'Без бюксов (целиком)',
                  style: TextStyle(fontSize: 11, color: allWhole ? Colors.white : const Color(0xFF334155)),
                ),
                onSelected: (_) => _setAllWholeMode(true),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                selected: !allWhole,
                selectedColor: const Color(0xFF0F172A),
                label: Text(
                  'С бюксами',
                  style: TextStyle(fontSize: 11, color: !allWhole ? Colors.white : const Color(0xFF334155)),
                ),
                onSelected: (_) => _setAllWholeMode(false),
              ),
            ],
          ),
        ),
        for (int i = 0; i < _record.rows.length; i++) _buildMoistureDensityCard(i),
        _buildRowControls(),
      ],
    );
  }

  Widget _buildMoistureDensityCard(int index) {
    final r = _record.rows[index];
    final w = r.moisturePercent;
    final rho = r.densityGcm3;

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          children: [
            Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    '${index + 1}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF2563EB)),
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 76,
                  child: Text(
                    r.cipher.isNotEmpty ? r.cipher : '№${index + 1}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => setState(() => r.weighWholeSample = !r.weighWholeSample),
                  child: Text(
                    r.weighWholeSample ? 'целиком' : 'бюкс',
                    style: const TextStyle(fontSize: 10, color: Color(0xFF2563EB), fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 8),
                if (w != null)
                  Text(
                    'W=${w.toStringAsFixed(1)}%',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669)),
                  ),
                if (rho != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    'ρ=${rho.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 5),
            if (r.weighWholeSample)
              Row(
                children: [
                  Expanded(
                    child: _optNumField('m нач, г', r.initialMassG, (v) {
                      setState(() {
                        r.initialMassG = v;
                        if (r.airMassG == null) r.airMassG = v;
                      });
                    }),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: _optNumField('m кон, г', r.finalMassG, (v) => setState(() => r.finalMassG = v)),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: r.densityMethod == 0
                        ? _optNumField('m плотн, г', r.airMassG, (v) => setState(() => r.airMassG = v))
                        : _optNumField('m₃ вода, г', r.waterMassG, (v) => setState(() => r.waterMassG = v)),
                  ),
                ],
              )
            else
              Row(
                children: [
                  Expanded(
                    child: _optNumField('Пустой m₀', r.boxEmptyG, (v) => setState(() => r.boxEmptyG = v)),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: _optNumField('Влажн. m₁', r.boxWetG, (v) => setState(() => r.boxWetG = v)),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: _optNumField('Сухой m₂', r.boxDryG, (v) => setState(() => r.boxDryG = v)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildUltrasonicTab() {
    final fallbackRho = _record.lithotype.rhoSDefault;
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 28),
      children: [
        for (int i = 0; i < _record.rows.length; i++) _buildUltrasonicCard(i, fallbackRho),
        _buildRowControls(),
      ],
    );
  }

  Widget _buildUltrasonicCard(int index, double fallbackRho) {
    final r = _record.rows[index];
    final vp = r.vpMs;
    final vs = r.vsMs;
    final eDyn = r.dynamicEGpa(fallbackRho);

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          children: [
            Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    '${index + 1}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF2563EB)),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  r.cipher.isNotEmpty ? r.cipher : '№${index + 1}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
                const Spacer(),
                if (vp != null || vs != null)
                  Text(
                    'Vp=${vp?.toStringAsFixed(0) ?? "—"}  Vs=${vs?.toStringAsFixed(0) ?? "—"}'
                    '${eDyn != null ? "  E=${eDyn.toStringAsFixed(1)}" : ""}',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF2563EB)),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: r.usBaseMm != null ? r.usBaseMm.toString() : '',
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'База (${r.heightMm > 0 ? r.heightMm.toStringAsFixed(0) : "мм"})',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                    ),
                    onChanged: (v) => setState(() => r.usBaseMm = double.tryParse(v.replaceAll(',', '.'))),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: _optNumField('tp, мкс', r.tpUs, (v) => setState(() => r.tpUs = v)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: _optNumField('ts, мкс', r.tsUs, (v) => setState(() => r.tsUs = v)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPressTab() {
    final isComp = _record.strengthTestType == 0;
    final avgVal = _record.avgStrengthMpa;
    final varPct = _record.variationPercent;

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 28),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isComp ? 'СРЕДНЕЕ Rc' : 'СРЕДНЕЕ σp',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF64748B)),
                    ),
                    Text(
                      avgVal > 0 ? '${avgVal.toStringAsFixed(1)} МПа' : '—',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: isComp ? const Color(0xFF2563EB) : const Color(0xFF059669),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'Проб: ${_record.validStrengths.length}/${_record.rows.length}',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                  if (_record.validStrengths.length >= 2)
                    Text(
                      'V = ${varPct.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: varPct > 25 ? const Color(0xFFDC2626) : const Color(0xFF059669),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        for (int i = 0; i < _record.rows.length; i++) _buildPressRowCard(i, isComp),
        _buildRowControls(),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF059669),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () async {
              await _save();
              if (context.mounted) {
                CylinderBatchStorage.exportCsv(context: context, record: _record, useCp1251: true);
              }
            },
            icon: const Icon(Icons.table_view, size: 18),
            label: const Text('Сохранить партию и выгрузить в Excel', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }

  Widget _buildPressRowCard(int index, bool isComp) {
    final r = _record.rows[index];
    final resMpa = isComp ? r.compressionRcMpa : r.tensileSplittingMpa;
    final bool missingGeom = isComp ? (r.areaCm2 <= 0) : (r.diameterMm <= 0 || r.heightMm <= 0);

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: Text(
                '${index + 1}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF2563EB)),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.cipher.isNotEmpty ? r.cipher : '№${index + 1}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  Text(
                    missingGeom
                        ? 'Нет d, h'
                        : 'd=${r.diameterMm.toStringAsFixed(1)}, h=${r.heightMm.toStringAsFixed(1)}',
                    style: TextStyle(fontSize: 10, color: missingGeom ? const Color(0xFFDC2626) : const Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 90,
              child: TextFormField(
                initialValue: r.loadKn > 0 ? r.loadKn.toString() : '',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'P, кН',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                ),
                onChanged: (v) => setState(() => r.loadKn = double.tryParse(v.replaceAll(',', '.')) ?? 0.0),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 68,
              child: Text(
                resMpa > 0 ? '${resMpa.toStringAsFixed(1)}\nМПа' : '—',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: isComp ? const Color(0xFF2563EB) : const Color(0xFF059669),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _optNumField(String label, double? initial, ValueChanged<double?> onChanged) {
    return TextFormField(
      initialValue: initial != null ? initial.toString() : '',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
      ),
      onChanged: (v) => onChanged(double.tryParse(v.trim().replaceAll(',', '.'))),
    );
  }
}
