import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:archive/archive.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';
import '../deformation/lithotype_db.dart';
import '../segmentation/vector_polygon_editor.dart';
import '../../core/auth_service.dart';
import '../../core/excel_templates.dart';
import '../../core/test_cipher.dart';

enum TestRouteType {
  moisture,
  dimensions,
  waterDensity,
  press,
  ultrasonic,
  protodyakonov,
  shearCompression,
  triaxialCompression,
  shearAlong,
  deformation,
}

enum BatchExportSection {
  moisture,
  dimensions,
  waterDensity,
  press,
  ultrasonic,
  protodyakonov,
  shearCompression,
  triaxialCompression,
}


enum PressTestKind {
  compression, // Сжатие Rc
  tension,     // Растяжение σр
  brazilian,   // Бразильский метод
  spheres,     // Сфер. инд.
}

String formatDateTimeNow() {
  final now = DateTime.now();
  return '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year} '
      '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
}

/// Привязка имени исполнителя к конкретному устройству (без выбора в интерфейсе)
class DeviceOperatorService {
  static const String _deviceOperatorKey = 'rockarea_device_operator_name';

  static Future<String> getOperatorName() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_deviceOperatorKey) ?? '').trim();
  }

  static Future<void> setOperatorName(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_deviceOperatorKey, name.trim());
  }

  static Future<String> ensureOperatorName(BuildContext context) async {
    final existing = await getOperatorName();
    if (existing.isNotEmpty) return existing;
    if (!context.mounted) return '';

    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text(
          'Исполнитель на устройстве',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Укажите ФИО или инициалы один раз — дальше это будет подставляться в Excel автоматически.',
              style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Например: Иванов И.И.',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('Пропустить'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );

    if (result != null && result.isNotEmpty) {
      await setOperatorName(result);
      return result;
    }
    return '';
  }
}

class RoutedSample {
  String sampleNo;
  String condition; // 'n', 'w', 'd'
  String recordedAt;

  // 1. Взвешивание и влажность (целиком без бюксов: масса до и масса после)
  double? massBeforeG;
  double? massAfterG;

  // 2. Обмер (только диаметр d и высота h в мм)
  double? diameterMm;
  double? heightMm;

  // 3. Плотность методом вытесненной воды (отдельная вкладка)
  double? sampleMassG;
  bool sampleMassManual;
  double? inWaterMassG;
  double waterDensityGcm3;

  // 4. Испытания (в том числе площадь раскола после разрушения, см2)
  double? splitAreaCm2;
  double? loadKn;
  PressTestKind pressKind;
  // Shear with compression (GOST 21153.5-88)
  double? shearAngleDeg;
  double? shearLoadKn;
  // Shear along saw cut / natural fracture
  String shearCutKind; // 'saw' — по распилу, 'fracture' — по трещине
  double? shearCutNormalLoadKn;
  double? shearCutLoadKn;
  // Deformation characteristics (E, E0, nu, mu) — ввод с пресса (основной способ)
  double? deformationE;
  double? deformationE0;
  double? deformationNu;
  double? deformationMu;
  // Triaxial compression (GOST 21153.3-85)
  double? triaxialLateralLoadKn;
  double? triaxialVerticalLoadKn;
  double? tpUs;
  double? tsUs;
  double? dustHeightMm;
  int? dropsN;
  String? photoPath;

  RoutedSample({
    this.sampleNo = '1',
    this.condition = 'n',
    String? recordedAt,
    this.massBeforeG,
    this.massAfterG,
    this.diameterMm,
    this.heightMm,
    this.sampleMassG,
    this.sampleMassManual = false,
    this.inWaterMassG,
    this.waterDensityGcm3 = 1.0,
    this.splitAreaCm2,
    this.loadKn,
    this.pressKind = PressTestKind.compression,
    this.shearAngleDeg,
    this.shearLoadKn,
    this.shearCutKind = 'saw',
    this.shearCutNormalLoadKn,
    this.shearCutLoadKn,
    this.deformationE,
    this.deformationE0,
    this.deformationNu,
    this.deformationMu,
    this.triaxialLateralLoadKn,
    this.triaxialVerticalLoadKn,
    this.tpUs,
    this.tsUs,
    this.dustHeightMm,
    this.dropsN,
    this.photoPath,
  }) : recordedAt = recordedAt ?? formatDateTimeNow();

  void touchTimestamp() {
    recordedAt = formatDateTimeNow();
  }

  double? get moisturePercent {
    if (massBeforeG == null || massAfterG == null) return null;
    if (massAfterG! <= 0.001 || massBeforeG! < massAfterG!) return null;
    return ((massBeforeG! - massAfterG!) / massAfterG!) * 100.0;
  }

  double? get cylinderAreaCm2 {
    if (diameterMm == null || diameterMm! <= 0) return null;
    final dCm = diameterMm! / 10.0;
    return (math.pi * dCm * dCm) / 4.0;
  }

  double? get effectivePressAreaCm2 {
    if (splitAreaCm2 != null && splitAreaCm2! > 0) return splitAreaCm2;
    return cylinderAreaCm2;
  }

  double? get geomVolumeCm3 {
    final a = cylinderAreaCm2;
    if (a == null || heightMm == null || heightMm! <= 0) return null;
    return a * (heightMm! / 10.0);
  }

  double? get geomDensityGcm3 {
    final vol = geomVolumeCm3;
    final m = massAfterG ?? sampleMassG ?? massBeforeG;
    if (vol == null || vol <= 0 || m == null || m <= 0) return null;
    return m / vol;
  }

  double? get waterDensityCalcGcm3 {
    if (sampleMassG == null || inWaterMassG == null) return null;
    final displaced = sampleMassG! - inWaterMassG!;
    if (sampleMassG! <= 0 || displaced <= 0.001) return null;
    final volCm3 = displaced / (waterDensityGcm3 > 0 ? waterDensityGcm3 : 1.0);
    return sampleMassG! / volCm3;
  }

  double? get pressStrengthMpa {
    if (loadKn == null || loadKn! <= 0) return null;
    switch (pressKind) {
      case PressTestKind.compression:
        final a = effectivePressAreaCm2;
        if (a == null || a <= 0) return null;
        return (10.0 * loadKn!) / a;
      case PressTestKind.tension:
      case PressTestKind.brazilian:
        if (splitAreaCm2 != null && splitAreaCm2! > 0) {
          return (10.0 * loadKn!) / splitAreaCm2!;
        }
        if (diameterMm != null && diameterMm! > 0 && heightMm != null && heightMm! > 0) {
          return (2000.0 * loadKn!) / (math.pi * diameterMm! * heightMm!);
        }
        return null;
      case PressTestKind.spheres:
        final sArea = effectivePressAreaCm2;
        if (sArea == null || sArea <= 0) return null;
        return (10.0 * loadKn!) / sArea;
    }
  }

  double? get vpMs {
    if (heightMm == null || heightMm! <= 0 || tpUs == null || tpUs! <= 0) return null;
    return (heightMm! / tpUs!) * 1000.0;
  }

  double? get protoHeightPerDropMm {
    if (dustHeightMm == null || dustHeightMm! <= 0 || dropsN == null || dropsN! <= 0) return null;
    return dustHeightMm! / dropsN!;
  }

  String get pressKindShortLabel {
    switch (pressKind) {
      case PressTestKind.compression:
        return 'Сжат. Rc';
      case PressTestKind.tension:
        return 'Раст. σр';
      case PressTestKind.brazilian:
        return 'Бразил.';
      case PressTestKind.spheres:
        return 'Сфер. инд.';
    }
  }

  Map<String, dynamic> toJson() => {
        'sampleNo': sampleNo,
        'condition': condition,
        'recordedAt': recordedAt,
        'massBeforeG': massBeforeG,
        'massAfterG': massAfterG,
        'diameterMm': diameterMm,
        'heightMm': heightMm,
        'sampleMassG': sampleMassG,
        'sampleMassManual': sampleMassManual,
        'inWaterMassG': inWaterMassG,
        'waterDensityGcm3': waterDensityGcm3,
        'splitAreaCm2': splitAreaCm2,
        'loadKn': loadKn,
        'pressKind': pressKind.name,
        'shearAngleDeg': shearAngleDeg,
        'shearLoadKn': shearLoadKn,
        'shearCutKind': shearCutKind,
        'shearCutNormalLoadKn': shearCutNormalLoadKn,
        'shearCutLoadKn': shearCutLoadKn,
        'deformationE': deformationE,
        'deformationE0': deformationE0,
        'deformationNu': deformationNu,
        'deformationMu': deformationMu,
        'triaxialLateralLoadKn': triaxialLateralLoadKn,
        'triaxialVerticalLoadKn': triaxialVerticalLoadKn,
        'tpUs': tpUs,
        'tsUs': tsUs,
        'dustHeightMm': dustHeightMm,
        'dropsN': dropsN,
        'photoPath': photoPath,
      };

  factory RoutedSample.fromJson(Map<String, dynamic> json) {
    final kindStr = json['pressKind'] as String?;
    final parsedKind = PressTestKind.values.firstWhere(
      (k) => k.name == kindStr,
      orElse: () => PressTestKind.compression,
    );
    return RoutedSample(
      sampleNo: json['sampleNo'] as String? ?? '1',
      condition: json['condition'] as String? ?? 'n',
      recordedAt: json['recordedAt'] as String?,
      massBeforeG: (json['massBeforeG'] as num?)?.toDouble(),
      massAfterG: (json['massAfterG'] as num?)?.toDouble(),
      diameterMm: (json['diameterMm'] as num?)?.toDouble(),
      heightMm: (json['heightMm'] as num?)?.toDouble(),
      sampleMassG: (json['sampleMassG'] as num?)?.toDouble(),
      sampleMassManual: json['sampleMassManual'] as bool? ?? false,
      inWaterMassG: (json['inWaterMassG'] as num?)?.toDouble(),
      waterDensityGcm3: (json['waterDensityGcm3'] as num?)?.toDouble() ?? 1.0,
      splitAreaCm2: (json['splitAreaCm2'] as num?)?.toDouble(),
      loadKn: (json['loadKn'] as num?)?.toDouble(),
      pressKind: parsedKind,
      shearAngleDeg: (json['shearAngleDeg'] as num?)?.toDouble(),
      shearLoadKn: (json['shearLoadKn'] as num?)?.toDouble(),
      shearCutKind: json['shearCutKind'] as String? ?? 'saw',
      shearCutNormalLoadKn: (json['shearCutNormalLoadKn'] as num?)?.toDouble(),
      shearCutLoadKn: (json['shearCutLoadKn'] as num?)?.toDouble(),
      deformationE: (json['deformationE'] as num?)?.toDouble(),
      deformationE0: (json['deformationE0'] as num?)?.toDouble(),
      deformationNu: (json['deformationNu'] as num?)?.toDouble(),
      deformationMu: (json['deformationMu'] as num?)?.toDouble(),
      triaxialLateralLoadKn: (json['triaxialLateralLoadKn'] as num?)?.toDouble(),
      triaxialVerticalLoadKn: (json['triaxialVerticalLoadKn'] as num?)?.toDouble(),
      tpUs: (json['tpUs'] as num?)?.toDouble(),
      tsUs: (json['tsUs'] as num?)?.toDouble(),
      dustHeightMm: (json['dustHeightMm'] as num?)?.toDouble(),
      dropsN: (json['dropsN'] as num?)?.toInt(),
      photoPath: json['photoPath'] as String?,
    );
  }
}

class ProbeGroup {
  String id;
  String code;
  String condition; // 'n', 'w', 'd'
  int plannedCount;
  PressTestKind defaultPressKind;
  Set<TestRouteType> routes;
  List<RoutedSample> samples;
  String? photoPath;

  // Паспортные данные пробы для выгрузки по шаблонам Excel.
  String objectName; // Объект (например, Объект-1)
  String wellNo; // № скважины (например, СКВ-1)
  double? intervalFrom; // Интервал, от (м)
  double? intervalTo; // Интервал, до (м)
  String seriesCode; // Код/номер серии испытаний (срез, трёхосное)

  ProbeGroup({
    required this.id,
    this.code = '',
    this.condition = 'n',
    this.plannedCount = 1,
    this.defaultPressKind = PressTestKind.compression,
    Set<TestRouteType>? routes,
    List<RoutedSample>? samples,
    this.photoPath,
    this.objectName = '',
    this.wellNo = '',
    this.intervalFrom,
    this.intervalTo,
    this.seriesCode = '',
  })  : routes = routes ?? <TestRouteType>{},
        samples = samples ??
            List.generate(
              plannedCount > 0 ? plannedCount : 1,
              (i) => RoutedSample(
                sampleNo: '${i + 1}',
                condition: condition,
                pressKind: defaultPressKind,
              ),
            );

  void syncSampleCount(int count) {
    final target = count.clamp(1, 100);
    plannedCount = target;
    if (samples.length < target) {
      for (int i = samples.length; i < target; i++) {
        samples.add(
          RoutedSample(
            sampleNo: '${i + 1}',
            condition: condition,
            pressKind: defaultPressKind,
          ),
        );
      }
    } else if (samples.length > target) {
      samples.removeRange(target, samples.length);
    }
  }

  void applyConditionToAll(String cond) {
    condition = cond;
    for (final s in samples) {
      s.condition = cond;
    }
  }

  void applyPressKindToAll(PressTestKind kind) {
    defaultPressKind = kind;
    for (final s in samples) {
      s.pressKind = kind;
    }
  }

  ProbeGroup cloneWith({
    required String newId,
    required String newCode,
    PressTestKind? overridePressKind,
    Set<TestRouteType>? overrideRoutes,
  }) {
    final kind = overridePressKind ?? defaultPressKind;
    return ProbeGroup(
      id: newId,
      code: newCode,
      condition: condition,
      plannedCount: plannedCount,
      defaultPressKind: kind,
      objectName: objectName,
      wellNo: wellNo,
      intervalFrom: intervalFrom,
      intervalTo: intervalTo,
      seriesCode: seriesCode,
      routes: overrideRoutes != null
          ? Set<TestRouteType>.from(overrideRoutes)
          : Set<TestRouteType>.from(routes),
      samples: List.generate(
        plannedCount > 0 ? plannedCount : 1,
        (i) => RoutedSample(
          sampleNo: '${i + 1}',
          condition: condition,
          pressKind: kind,
        ),
      ),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'condition': condition,
        'plannedCount': plannedCount,
        'defaultPressKind': defaultPressKind.name,
        'routes': routes.map((e) => e.name).toList(),
        'samples': samples.map((e) => e.toJson()).toList(),
        'photoPath': photoPath,
        'objectName': objectName,
        'wellNo': wellNo,
        'intervalFrom': intervalFrom,
        'intervalTo': intervalTo,
        'seriesCode': seriesCode,
      };

  factory ProbeGroup.fromJson(Map<String, dynamic> json) {
    final rawRoutes = (json['routes'] as List<dynamic>?)?.map((e) => e.toString()).toSet() ?? {};
    final parsedRoutes = TestRouteType.values.where((t) => rawRoutes.contains(t.name)).toSet();
    if (rawRoutes.contains('dimensionsDensity')) {
      parsedRoutes.add(TestRouteType.dimensions);
      parsedRoutes.add(TestRouteType.waterDensity);
    }
    final count = (json['plannedCount'] as num?)?.toInt() ?? 1;
    final cond = json['condition'] as String? ?? 'n';
    final kindStr = json['defaultPressKind'] as String?;
    final parsedKind = PressTestKind.values.firstWhere(
      (k) => k.name == kindStr,
      orElse: () => PressTestKind.compression,
    );
    return ProbeGroup(
      id: json['id'] as String? ?? UniqueKey().toString(),
      code: json['code'] as String? ?? '',
      condition: cond,
      plannedCount: count,
      defaultPressKind: parsedKind,
      routes: parsedRoutes,
      photoPath: json['photoPath'] as String?,
      objectName: json['objectName'] as String? ?? '',
      wellNo: json['wellNo'] as String? ?? '',
      intervalFrom: (json['intervalFrom'] as num?)?.toDouble(),
      intervalTo: (json['intervalTo'] as num?)?.toDouble(),
      seriesCode: json['seriesCode'] as String? ?? '',
      samples: (json['samples'] as List<dynamic>?)
              ?.map((e) => RoutedSample.fromJson(e as Map<String, dynamic>))
              .toList() ??
          List.generate(
            count,
            (i) => RoutedSample(sampleNo: '${i + 1}', condition: cond, pressKind: parsedKind),
          ),
    );
  }
}

class BatchRoutingProject {
  final String id;
  final String date;
  String title;
  String lithotypeId;
  List<ProbeGroup> probes;

  /// Время последнего изменения в миллисекундах (используется синхронизацией).
  int updatedAtMs;

  BatchRoutingProject({
    required this.id,
    required this.date,
    this.title = '',
    this.lithotypeId = 'unknown_rock',
    List<ProbeGroup>? probes,
    int? updatedAtMs,
  })  : probes = probes ?? [ProbeGroup(id: 'p_1', code: 'Проба 1', plannedCount: 1)],
        updatedAtMs = updatedAtMs ?? DateTime.now().millisecondsSinceEpoch;

  String get displayBatchName => title.trim().isNotEmpty ? title.trim() : id;

  LithotypeProfile get lithotype => LithotypeDatabase.getById(lithotypeId);

  List<ProbeGroup> probesWithRoute(TestRouteType route) =>
      probes.where((p) => p.routes.contains(route)).toList();

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'title': title,
        'lithotypeId': lithotypeId,
        'probes': probes.map((p) => p.toJson()).toList(),
        'updatedAtMs': updatedAtMs,
      };

  factory BatchRoutingProject.fromJson(Map<String, dynamic> json) => BatchRoutingProject(
        id: json['id'] as String? ?? '',
        date: json['date'] as String? ?? '',
        title: json['title'] as String? ?? '',
        lithotypeId: json['lithotypeId'] as String? ?? 'unknown_rock',
        probes: (json['probes'] as List<dynamic>?)
                ?.map((e) => ProbeGroup.fromJson(e as Map<String, dynamic>))
                .toList() ??
            [],
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt(),
      );
}

class BatchRoutingStorage {
  static const String _key = 'rockarea_batch_routing_v1';
  static const String _journalMirrorKey = 'rockarea_all_saved_tables_mirror_v1';

  static Future<List<BatchRoutingProject>> getProjects() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => BatchRoutingProject.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveProject(BatchRoutingProject project, {int? updatedAtMsOverride}) async {
    final prefs = await SharedPreferences.getInstance();
    final list = await getProjects();
    project.updatedAtMs = updatedAtMsOverride ?? DateTime.now().millisecondsSinceEpoch;
    final idx = list.indexWhere((p) => p.id == project.id);
    if (idx != -1) {
      list[idx] = project;
    } else {
      list.insert(0, project);
    }
    final encoded = jsonEncode(list.map((e) => e.toJson()).toList());
    await prefs.setString(_key, encoded);

    final mirrorRaw = prefs.getString(_journalMirrorKey);
    List<dynamic> mirrorList = [];
    if (mirrorRaw != null && mirrorRaw.isNotEmpty) {
      try {
        mirrorList = jsonDecode(mirrorRaw) as List<dynamic>;
      } catch (_) {
        mirrorList = [];
      }
    }
    final entry = {
      'id': project.id,
      'source': 'batch_routing',
      'title': project.displayBatchName,
      'date': project.date,
      'savedAt': formatDateTimeNow(),
      'data': project.toJson(),
    };
    final mIdx = mirrorList.indexWhere((e) => e is Map && e['id'] == project.id);
    if (mIdx != -1) {
      mirrorList[mIdx] = entry;
    } else {
      mirrorList.insert(0, entry);
    }
    await prefs.setString(_journalMirrorKey, jsonEncode(mirrorList));
  }

  static Future<void> deleteProject(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final list = await getProjects();
    list.removeWhere((p) => p.id == id);
    await prefs.setString(_key, jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  static String _fmtNum(double? v, int decimals) =>
      v != null ? v.toStringAsFixed(decimals).replaceAll('.', ',') : '';

  static double? _parseNum(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().replaceAll('\u00A0', '').replaceAll(' ', '').replaceAll(',', '.');
    if (cleaned.isEmpty || cleaned == '—' || cleaned == '-') return null;
    return double.tryParse(cleaned);
  }

  static int? _parseInt(String? raw) {
    final d = _parseNum(raw);
    return d?.round();
  }

  static String _buildCsvForProjects(
    List<BatchRoutingProject> projects,
    String operatorName, {
    Set<BatchExportSection>? sections,
    Set<PressTestKind>? pressKinds,
  }) {
    final selected = sections ?? BatchExportSection.values.toSet();
    final selectedPressKinds = pressKinds ?? PressTestKind.values.toSet();
    final pressFilterActive = selected.contains(BatchExportSection.press) && selectedPressKinds.length < PressTestKind.values.length;
    final sb = StringBuffer();
    sb.write('sep=;\r\n');
    final headers = <String>['Партия', 'Литотип', 'Шифр пробы', 'Образец', 'Сост. (n/w/d)'];
    if (selected.contains(BatchExportSection.moisture)) {
      headers.addAll(['m до, г', 'm после, г', 'Влажность W, %']);
    }
    if (selected.contains(BatchExportSection.dimensions)) {
      headers.addAll(['Диаметр d, мм', 'Длина h, мм', 'Расч. плотн., г/см3']);
    }
    if (selected.contains(BatchExportSection.waterDensity)) {
      headers.addAll(['m возд., г', 'm в воде, г', 'Плотн. в воде, г/см3']);
    }
    if (selected.contains(BatchExportSection.press)) {
      headers.addAll(['Площадь скола, см2', 'Тип пресса', 'Нагрузка P, кН', 'Предел / Среднее, МПа']);
    }
    if (selected.contains(BatchExportSection.ultrasonic)) headers.addAll(['Vp, м/с']);
    if (selected.contains(BatchExportSection.protodyakonov)) headers.addAll(['Протодьяконов l/n, мм/уд.']);
    if (selected.contains(BatchExportSection.shearCompression)) {
      headers.addAll(['Срез: угол, град (ГОСТ 21153.5-88)', 'Срез: нагрузка, кН (ГОСТ 21153.5-88)']);
    }
    if (selected.contains(BatchExportSection.triaxialCompression)) {
      headers.addAll(['Трёхосное: боковая нагрузка, МПа (ГОСТ 21153.3-85)', 'Трёхосное: вертикальная нагрузка, МПа (ГОСТ 21153.3-85)']);
    }
    headers.addAll(['Исполнитель', 'Дата и время выполнения образца']);
    sb.write('${headers.join(';')}\r\n');

    for (final project in projects) {
      final batchLabel = project.displayBatchName.replaceAll(';', ',');
      final lithoLabel = project.lithotype.name.replaceAll(';', ',');
      for (final probe in project.probes) {
        final probeCode = (probe.code.isNotEmpty ? probe.code : '-').replaceAll(';', ',');
        for (final s in probe.samples) {
          final pressMatches = selectedPressKinds.contains(s.pressKind);
          if (pressFilterActive && !pressMatches) continue;
          final row = <String>[batchLabel, lithoLabel, probeCode, s.sampleNo, s.condition];
          if (selected.contains(BatchExportSection.moisture)) {
            row.addAll([_fmtNum(s.massBeforeG, 2), _fmtNum(s.massAfterG, 2), _fmtNum(s.moisturePercent, 2)]);
          }
          if (selected.contains(BatchExportSection.dimensions)) {
            row.addAll([_fmtNum(s.diameterMm, 2), _fmtNum(s.heightMm, 2), _fmtNum(s.geomDensityGcm3, 3)]);
          }
          if (selected.contains(BatchExportSection.waterDensity)) {
            row.addAll([_fmtNum(s.sampleMassG, 2), _fmtNum(s.inWaterMassG, 2), _fmtNum(s.waterDensityCalcGcm3, 3)]);
          }
          if (selected.contains(BatchExportSection.press)) {
            if (pressMatches) {
              row.addAll([_fmtNum(s.splitAreaCm2, 2), s.pressKindShortLabel, _fmtNum(s.loadKn, 2), _fmtNum(s.pressStrengthMpa, 1)]);
            } else {
              row.addAll(['', '', '', '']);
            }
          }
          if (selected.contains(BatchExportSection.ultrasonic)) row.addAll([_fmtNum(s.vpMs, 0)]);
          if (selected.contains(BatchExportSection.protodyakonov)) row.addAll([_fmtNum(s.protoHeightPerDropMm, 2)]);
          if (selected.contains(BatchExportSection.shearCompression)) {
            row.addAll([_fmtNum(s.shearAngleDeg, 1), _fmtNum(s.shearLoadKn, 2)]);
          }
          if (selected.contains(BatchExportSection.triaxialCompression)) {
            row.addAll([_fmtNum(s.triaxialLateralLoadKn, 2), _fmtNum(s.triaxialVerticalLoadKn, 2)]);
          }
          row.addAll([operatorName.replaceAll(';', ','), s.recordedAt]);
          sb.write('${row.join(';')}\r\n');
        }
      }
    }
    return sb.toString();
  }

  static bool get _isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  static Future<void> _openExportLocation(String path) async {
    try {
      if (!kIsWeb && Platform.isWindows) {
        await Process.run('explorer.exe', ['/select,', path]);
      } else if (!kIsWeb && Platform.isMacOS) {
        await Process.run('open', ['-R', path]);
      } else if (!kIsWeb && Platform.isLinux) {
        await Process.run('xdg-open', [File(path).parent.path]);
      }
    } catch (_) {
      // ignore
    }
  }

  static String _safeExportFolder(String value) {
    final cleaned = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').replaceAll(RegExp(r'\s+'), '_');
    return cleaned.isEmpty ? 'Партия' : cleaned;
  }

  static Future<File?> _writeExportFile(String filename, List<int> bytes, {String? dialogTitle, String? subFolder}) async {
    Directory layout(Directory base) {
      if (subFolder == null || subFolder.trim().isEmpty) return base;
      return Directory('${base.path}/Партии/${_safeExportFolder(subFolder)}');
    }

    try {
      if (_isDesktopPlatform) {
        final ext = filename.contains('.') ? filename.split('.').last : null;
        final savePath = await FilePicker.platform.saveFile(
          dialogTitle: dialogTitle ?? 'Сохранить файл',
          fileName: filename,
          type: ext != null ? FileType.custom : FileType.any,
          allowedExtensions: ext != null ? [ext] : null,
        );
        if (savePath == null || savePath.trim().isEmpty) return null;
        final file = File(savePath);
        await file.writeAsBytes(bytes, flush: true);
        return file;
      }

      // Android: сохраняем в доступную пользователю папку RockArea (видна в проводнике/галерее/Документах).
      final candidates = <Directory>[
        Directory('/storage/emulated/0/Documents/RockArea'),
        Directory('/storage/emulated/0/Download/RockArea'),
      ];
      for (final dir in candidates) {
        try {
          final target = layout(dir);
          if (!await target.exists()) await target.create(recursive: true);
          final file = File('${target.path}/$filename');
          await file.writeAsBytes(bytes, flush: true);
          return file;
        } catch (_) {
          // пробуем следующий путь
        }
      }

      final fallback = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      final target = layout(Directory('${fallback.path}/RockArea'));
      if (!await target.exists()) await target.create(recursive: true);
      final file = File('${target.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
      return file;
    } catch (_) {
      if (_isDesktopPlatform) return null;
      final dir = await getApplicationDocumentsDirectory();
      final target = layout(Directory('${dir.path}/RockArea'));
      if (!await target.exists()) await target.create(recursive: true);
      final file = File('${target.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
      return file;
    }
  }

  static Future<List<XFile>> collectProjectPhotoFiles(BatchRoutingProject project) async {
    final out = <XFile>[];
    for (final probe in project.probes) {
      final pp = probe.photoPath;
      if (pp != null && pp.isNotEmpty) {
        try {
          if (await File(pp).exists()) out.add(XFile(pp));
        } catch (_) {
          // ignore unreadable photo
        }
      }
      for (final s in probe.samples) {
        final sp = s.photoPath;
        if (sp != null && sp.isNotEmpty) {
          try {
            if (await File(sp).exists()) out.add(XFile(sp));
          } catch (_) {
            // ignore unreadable photo
          }
        }
      }
    }
    return out;
  }

  static String _archiveSafeName(String raw) {
    final base = raw.replaceAll('\\', '/').split('/').last;
    final cleaned =
        base.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_').trim();
    return cleaned.isEmpty ? 'photo.jpg' : cleaned;
  }

  static String bundlePhotoKey(int projectIndex, int probeIndex,
          [int? sampleIndex]) =>
      sampleIndex == null
          ? 'proj$projectIndex.p$probeIndex'
          : 'proj$projectIndex.s${probeIndex}_$sampleIndex';

  /// Собирает ZIP-архив партии: файл партии (JSON+XML), сводка CSV и фото.
  static Future<List<int>> buildProjectBundleBytes(
    List<BatchRoutingProject> projects, {
    required String operatorName,
  }) async {
    final archive = Archive();
    final multi = projects.length > 1;

    void addText(String name, String text) {
      final bytes = utf8.encode(text);
      final file = ArchiveFile(name, bytes.length, bytes);
      archive.addFile(file);
    }

    for (var pi = 0; pi < projects.length; pi++) {
      final project = projects[pi];
      final safe = _safeExportFolder(project.displayBatchName);
      final prefix = multi ? 'Партии/$safe/' : '';
      final photoRefs = <String, String>{};

      Future<void> addPhoto(String refKey, String? path) async {
        if (path == null || path.isEmpty) return;
        try {
          final bytes = await File(path).readAsBytes();
          if (bytes.isEmpty) return;
          final name = '$prefix'
              'Photos/${refKey}_${_archiveSafeName(path)}';
          final file = ArchiveFile(name, bytes.length, bytes);
          file.compress = false;
          archive.addFile(file);
          photoRefs[refKey] = name;
        } catch (_) {
          // фото недоступно — просто не включаем в архив
        }
      }

      for (var pr = 0; pr < project.probes.length; pr++) {
        final probe = project.probes[pr];
        await addPhoto(bundlePhotoKey(pi, pr), probe.photoPath);
        for (var si = 0; si < probe.samples.length; si++) {
          await addPhoto(
              bundlePhotoKey(pi, pr, si), probe.samples[si].photoPath);
        }
      }

      addText(
          '$prefixПартия_$safe.json',
          const JsonEncoder.withIndent('  ').convert({
            'format': 'rockarea-bundle',
            'version': 1,
            'deviceOperator': operatorName,
            'project': project.toJson(),
            'photoRefs': photoRefs,
          }));
      addText('$prefixПартия_$safe.xml',
          projectsToXml([project], operatorName: operatorName));
      final csvStr = _buildCsvForProjects([project], operatorName);
      addText('$prefixСводка_$safe.csv', '\uFEFF$csvStr');
    }

    addText(
        'README.txt',
        'Архив партии RockArea\n\n'
        'Внутри: файл партии (JSON/XML), сводка CSV и папка Photos с фотографиями.\n'
        'Импорт: в RockArea выберите «Импорт» и укажите этот ZIP — фото восстановятся автоматически.\n'
        'Просмотр на ПК: откройте ZIP в проводнике Windows.\n');

    return ZipEncoder().encode(archive) ?? <int>[];
  }

  static Future<void> exportProjectsBundle({
    required BuildContext context,
    required List<BatchRoutingProject> projects,
    bool shareImmediately = false,
  }) async {
    if (projects.isEmpty) return;
    for (final p in projects) {
      await saveProject(p);
    }
    if (!context.mounted) return;
    final operatorName = await DeviceOperatorService.ensureOperatorName(context);
    final bytes =
        await buildProjectBundleBytes(projects, operatorName: operatorName);
    final safeName = projects.length == 1
        ? _safeExportFolder(projects.first.displayBatchName)
        : '${projects.length}_партий';
    final file = await _writeExportFile(
      'Партия_$safeName.zip',
      bytes,
      dialogTitle: 'Сохранить архив партии',
      subFolder: projects.length == 1 ? projects.first.displayBatchName : null,
    );
    if (file == null || !context.mounted) return;

    final isDesktop =
        !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    final shareText = projects.length == 1
        ? 'Партия RockArea: ${projects.first.displayBatchName} (файл + фото)'
        : 'Партии RockArea: ${projects.length} (файлы + фото)';

    if (!isDesktop && shareImmediately) {
      await Share.shareXFiles([XFile(file.path)], text: shareText);
      if (!context.mounted) return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF7C3AED),
        content: Text('ZIP-архив сохранён: ${projects.length} парт.\n${file.path}'),
        action: isDesktop
            ? SnackBarAction(
                label: 'Открыть папку',
                textColor: Colors.white,
                onPressed: () => _openExportLocation(file.path),
              )
            : shareImmediately
                ? null
                : SnackBarAction(
                    label: 'Поделиться',
                    textColor: Colors.white,
                    onPressed: () =>
                        Share.shareXFiles([XFile(file.path)], text: shareText),
                  ),
      ),
    );
  }

  static Map<String, dynamic>? readBundleManifest(Archive archive) {
    Map<String, dynamic>? fallback;
    for (final file in archive.files) {
      final name = file.name.replaceAll('\\', '/').toLowerCase();
      if (!name.endsWith('.json')) continue;
      try {
        final decoded = jsonDecode(utf8.decode(file.content as List<int>));
        if (decoded is! Map<String, dynamic>) continue;
        if (decoded.containsKey('photoRefs') || decoded['project'] is Map) {
          return decoded;
        }
        if (decoded['projects'] is List || decoded.containsKey('probes')) {
          fallback ??= decoded;
        }
      } catch (_) {
        // не наш JSON — пропускаем
      }
    }
    return fallback;
  }

  static String? readBundleNativeXml(Archive archive) {
    for (final file in archive.files) {
      final name = file.name.replaceAll('\\', '/').toLowerCase();
      if (!name.endsWith('.xml')) continue;
      try {
        final text = utf8.decode(file.content as List<int>);
        if (text.contains('<rockarea')) return text;
      } catch (_) {
        // пропускаем битый XML
      }
    }
    return null;
  }

  static Future<Directory> ensureBundlePhotosDir(String batchName) async {
    final token = _safeExportFolder(batchName);
    if (kIsWeb) return Directory('RockArea/Photos/$token');
    final isDesktop =
        Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    if (!isDesktop) {
      final visible = Directory(
          '/storage/emulated/0/Documents/RockArea/Photos/$token');
      try {
        if (!await visible.exists()) await visible.create(recursive: true);
        return visible;
      } catch (_) {
        // нет доступа к Documents — используем приватную папку
      }
      final base =
          await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      final dir = Directory('${base.path}/RockArea/Photos/$token');
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/RockArea/Photos/$token');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Извлекает фото из ZIP в targetDir и привязывает их к пробе/образцам.
  static Future<int> extractBundlePhotosForProject({
    required Archive archive,
    required Directory targetDir,
    required Map<String, dynamic>? manifest,
    required BatchRoutingProject project,
    required int projectIndex,
    String archivePrefix = '',
  }) async {
    final refsRaw = manifest?['photoRefs'];
    final refs = refsRaw is Map
        ? refsRaw.map((k, v) => MapEntry(k.toString(), v.toString()))
        : <String, String>{};
    final extracted = <String, String>{};
    final byKey = <String, String>{};
    final keyRe = RegExp(r'^(proj\d+\.(?:p\d+|s\d+_\d+))_');

    for (final file in archive.files) {
      final name = file.name.replaceAll('\\', '/');
      final lower = name.toLowerCase();
      if (!lower.startsWith(archivePrefix.toLowerCase())) continue;
      final isPhoto = lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.png') ||
          lower.endsWith('.webp') ||
          lower.endsWith('.gif') ||
          lower.endsWith('.bmp') ||
          lower.endsWith('.heic');
      if (!isPhoto) continue;
      final base = _archiveSafeName(name);
      var outPath = '${targetDir.path}${Platform.pathSeparator}$base';
      var suffix = 2;
      while (await File(outPath).exists()) {
        final dot = base.lastIndexOf('.');
        final stem = dot > 0 ? base.substring(0, dot) : base;
        final extName = dot > 0 ? base.substring(dot) : '';
        outPath = '${targetDir.path}${Platform.pathSeparator}${stem}_$suffix$extName';
        suffix++;
      }
      try {
        final bytes = file.content as List<int>;
        await File(outPath).writeAsBytes(bytes, flush: true);
        extracted[name] = outPath;
        final match = keyRe.firstMatch(base);
        if (match != null) byKey[match.group(1)!] = outPath;
      } catch (_) {
        // один битый файл не должен ломать весь импорт
      }
    }

    var restored = 0;
    for (var pr = 0; pr < project.probes.length; pr++) {
      final probe = project.probes[pr];
      final probeKey = bundlePhotoKey(projectIndex, pr);
      final probePath = extracted[refs[probeKey]] ?? byKey[probeKey];
      if (probePath != null) {
        probe.photoPath = probePath;
        restored++;
      }
      for (var si = 0; si < probe.samples.length; si++) {
        final sampleKey = bundlePhotoKey(projectIndex, pr, si);
        final samplePath = extracted[refs[sampleKey]] ?? byKey[sampleKey];
        if (samplePath != null) {
          probe.samples[si].photoPath = samplePath;
          restored++;
        }
      }
    }
    return restored;
  }

  static Future<void> exportProjectsCsv({
    required BuildContext context,
    required List<BatchRoutingProject> projects,
    Set<BatchExportSection>? sections,
    Set<PressTestKind>? pressKinds,
    String? filePrefix,
  }) async {
    if (projects.isEmpty) return;
    for (final p in projects) {
      await saveProject(p);
    }
    if (!context.mounted) return;
    final operatorName = await DeviceOperatorService.ensureOperatorName(context);
    final csvStr = _buildCsvForProjects(projects, operatorName, sections: sections, pressKinds: pressKinds);
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(csvStr)];
    final baseName = projects.length == 1
        ? '${filePrefix ?? 'Сводка_партии'}_${projects.first.displayBatchName.replaceAll(RegExp(r'[^\w\d\u0400-\u04FF-]'), '_')}'
        : '${filePrefix ?? 'Сводка_партий'}_${projects.length}_${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
        final file = await _writeExportFile('$baseName.csv', bytes, dialogTitle: 'Сохранить CSV',
            subFolder: projects.length == 1 ? projects.first.displayBatchName : null);
    if (file == null) return;
    if (context.mounted) {
      final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF059669),
          content: Text('CSV сохранён (${projects.length}):\n${file.path}'),
          action: SnackBarAction(
            label: isDesktop ? 'Открыть папку' : 'Поделиться',
            textColor: Colors.white,
            onPressed: () async {
              if (isDesktop) {
                await _openExportLocation(file.path);
                return;
              }
              final photos = projects.length == 1 ? await collectProjectPhotoFiles(projects.first) : <XFile>[];
              final shareText = projects.length == 1
                  ? 'Партия RockArea: ${projects.first.displayBatchName}'
                  : 'Партии RockArea: ${projects.length}';
              await Share.shareXFiles([XFile(file.path), ...photos], text: shareText);
            },
          ),
        ),
      );
    }
  }
  static Future<void> exportProjectsJson({
    required BuildContext context,
    required List<BatchRoutingProject> projects,
  }) async {
    if (projects.isEmpty) return;
    for (final p in projects) {
      await saveProject(p);
    }
    if (!context.mounted) return;
    final operatorName = await DeviceOperatorService.getOperatorName();
    final payload = projects.length == 1
        ? {
            'deviceOperator': operatorName,
            'project': projects.first.toJson(),
          }
        : {
            'deviceOperator': operatorName,
            'projects': projects.map((p) => p.toJson()).toList(),
          };
    final jsonStr = const JsonEncoder.withIndent('  ').convert(payload);
    final bytes = utf8.encode(jsonStr);

    final baseName = projects.length == 1
        ? 'Партия_ПК_${projects.first.displayBatchName.replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_')}'
        : 'Партии_ПК_${projects.length}_шт_${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
        final file = await _writeExportFile('$baseName.json', bytes, dialogTitle: 'Сохранить JSON',
            subFolder: projects.length == 1 ? projects.first.displayBatchName : null);
    if (file == null) return;

    if (context.mounted) {
      final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF2563EB),
          content: Text('JSON сохранён (${projects.length}):\n${file.path}'),
          action: SnackBarAction(
            label: isDesktop ? 'Открыть папку' : 'Поделиться',
            textColor: Colors.white,
            onPressed: () async {
              if (isDesktop) {
                await _openExportLocation(file.path);
                return;
              }
              final photos = projects.length == 1 ? await collectProjectPhotoFiles(projects.first) : <XFile>[];
              final shareText = projects.length == 1
                  ? 'Партия RockArea: ${projects.first.displayBatchName}'
                  : 'Партии RockArea: ${projects.length}';
              await Share.shareXFiles([XFile(file.path), ...photos], text: shareText);
            },
          ),
        ),
      );
    }
  }
  static Future<void> exportSummaryCsv({
    required BuildContext context,
    required BatchRoutingProject project,
    Set<BatchExportSection>? sections,
    Set<PressTestKind>? pressKinds,
    String? filePrefix,
  }) => exportProjectsCsv(context: context, projects: [project], sections: sections, pressKinds: pressKinds, filePrefix: filePrefix);

  /// Текст сводной CSV по партиям (используется при экспорте и миграции в хаб).
  static String buildSummaryCsvText(List<BatchRoutingProject> projects, {String operatorName = ''}) =>
      _buildCsvForProjects(projects, operatorName);

  static Future<void> exportDesktopJson({
    required BuildContext context,
    required BatchRoutingProject project,
  }) =>
      exportProjectsJson(context: context, projects: [project]);

  /// Выгрузка по лабораторным Excel-шаблонам (7 таблиц: влажность, плотность,
  /// растяжение, одноосное сжатие, косой срез, трёхосное сжатие, УЗК) в ZIP-архив.
  static Future<void> exportTemplateExcel({
    required BuildContext context,
    required BatchRoutingProject project,
  }) async {
    await saveProject(project);
    final files = BatchTemplateExcelExporter.buildFiles(project);
    if (files.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Нет данных для выгрузки по шаблонам Excel: заполните пробы и испытания')),
        );
      }
      return;
    }
    final archive = Archive();
    for (final f in files) {
      final bytes = f.bytes;
      archive.addFile(ArchiveFile(f.fileName, bytes.length, bytes));
    }
    final zipBytes = ZipEncoder().encode(archive) ?? <int>[];
    final safeName = _safeExportFolder(project.displayBatchName);
    final file = await _writeExportFile(
      'Шаблоны_$safeName.zip',
      zipBytes,
      dialogTitle: 'Сохранить шаблоны Excel',
      subFolder: project.displayBatchName,
    );
    if (file == null || !context.mounted) return;
    final isDesktop = _isDesktopPlatform;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF059669),
        content: Text('Шаблоны Excel (${files.length}) сохранены:\n${file.path}'),
        action: SnackBarAction(
          label: isDesktop ? 'Открыть папку' : 'Поделиться',
          textColor: Colors.white,
          onPressed: () async {
            if (isDesktop) {
              await _openExportLocation(file.path);
              return;
            }
            await Share.shareXFiles([XFile(file.path)], text: 'Шаблоны Excel — ${project.displayBatchName}');
          },
        ),
      ),
    );
  }

  static Future<void> exportProjectsXml({
    required BuildContext context,
    required List<BatchRoutingProject> projects,
  }) async {
    if (projects.isEmpty) return;
    for (final p in projects) {
      await saveProject(p);
    }
    if (!context.mounted) return;
    final operatorName = await DeviceOperatorService.getOperatorName();
    final xmlStr = projectsToXml(projects, operatorName: operatorName);
    final baseName = projects.length == 1
        ? 'Партия_ПК_${projects.first.displayBatchName.replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_')}'
        : 'Партии_ПК_${projects.length}_шт_${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
    final file = await _writeExportFile(
      '$baseName.xml',
      utf8.encode(xmlStr),
      dialogTitle: 'Сохранить XML',
      subFolder: projects.length == 1 ? projects.first.displayBatchName : null,
    );
    if (file == null) return;
    if (context.mounted) {
      final isDesktop =
          !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF2563EB),
          content: Text('XML сохранён (${projects.length}):\n${file.path}'),
          action: SnackBarAction(
            label: isDesktop ? 'Открыть папку' : 'Поделиться',
            textColor: Colors.white,
            onPressed: () async {
              if (isDesktop) {
                await _openExportLocation(file.path);
                return;
              }
              final photos = projects.length == 1
                  ? await collectProjectPhotoFiles(projects.first)
                  : <XFile>[];
              final shareText = projects.length == 1
                  ? 'Партия RockArea: ${projects.first.displayBatchName}'
                  : 'Партии RockArea: ${projects.length}';
              await Share.shareXFiles([XFile(file.path), ...photos],
                  text: shareText);
            },
          ),
        ),
      );
    }
  }

  static bool isInternalJsonText(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        if (decoded['project'] is Map) return true;
        if (decoded['probes'] is List) return true;
        final projects = decoded['projects'];
        if (projects is List &&
            projects.any((e) =>
                e is Map &&
                (e.containsKey('probes') ||
                    e.containsKey('lithotypeId') ||
                    e.containsKey('title')))) {
          return true;
        }
        return false;
      }
      if (decoded is List) {
        return decoded.isNotEmpty &&
            decoded.every((e) =>
                e is Map && (e.containsKey('probes') || e.containsKey('lithotypeId')));
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  static List<Map<String, dynamic>> _jsonRecords(dynamic decoded) {
    dynamic node = decoded;
    if (node is Map<String, dynamic>) {
      const listKeys = [
        'data',
        'items',
        'records',
        'rows',
        'samples',
        'results',
        'table',
        'tests',
      ];
      for (final key in listKeys) {
        if (node[key] is List) {
          node = node[key];
          break;
        }
      }
      if (node is Map<String, dynamic>) {
        final nested = node.values
            .whereType<List>()
            .where((l) => l.isNotEmpty && l.every((e) => e is Map))
            .toList();
        if (nested.isNotEmpty) node = nested.first;
      }
      if (node is Map<String, dynamic>) return [_flattenRecord(node, '')];
      if (node is! List) return [];
    }
    if (node is List) {
      final out = <Map<String, dynamic>>[];
      for (final item in node) {
        if (item is Map) out.add(_flattenRecord(item.cast<String, dynamic>(), ''));
      }
      return out;
    }
    return [];
  }

  static Map<String, dynamic> _flattenRecord(
      Map<String, dynamic> input, String prefix) {
    final out = <String, dynamic>{};
    input.forEach((key, value) {
      final label = prefix.isEmpty ? key : '$prefix.$key';
      if (value is Map) {
        out.addAll(_flattenRecord(value.cast<String, dynamic>(), label));
      } else if (value is List) {
        if (value.isNotEmpty && value.every((e) => e is! Map && e is! List)) {
          out[label] = value.join(', ');
        }
      } else if (value != null) {
        out[label] = value;
      }
    });
    return out;
  }

  static String _recordsToDelimited(List<Map<String, dynamic>> records,
      {String sep = ';'}) {
    if (records.isEmpty) return '';
    final headers = <String>[];
    for (final record in records) {
      for (final key in record.keys) {
        if (!headers.contains(key)) headers.add(key);
      }
    }
    String cell(dynamic value) {
      var text = value == null ? '' : value.toString();
      text = text
          .replaceAll('\r', ' ')
          .replaceAll('\n', ' ')
          .replaceAll('\t', ' ');
      if (text.contains(sep) || text.contains('"')) {
        text = '"${text.replaceAll('"', '""')}"';
      }
      return text;
    }

    final buf = StringBuffer();
    buf.writeln(headers.map(cell).join(sep));
    for (final record in records) {
      buf.writeln(headers.map((h) => cell(record[h])).join(sep));
    }
    return buf.toString();
  }

  /// Чужой JSON: любые массивы объектов превращаем в таблицу для маппинга.
  static String foreignJsonToDelimited(String raw) {
    final decoded = jsonDecode(raw);
    return _recordsToDelimited(_jsonRecords(decoded));
  }

  /// Чужой XML: повторяющиеся элементы превращаем в таблицу для маппинга.
  static String foreignXmlToDelimited(XmlDocument doc) {
    final records = _foreignXmlRecords(doc)
        .map(_xmlRecordToFlatMap)
        .where((m) => m.values.any((v) => v.toString().trim().isNotEmpty))
        .toList();
    return _recordsToDelimited(records);
  }

  static List<XmlElement> _foreignXmlRecords(XmlDocument doc) {
    final root = doc.rootElement;
    var level = <XmlElement>[root];
    for (var depth = 0; depth < 8; depth++) {
      final groups = <String, List<XmlElement>>{};
      for (final el in level) {
        for (final child in el.childElements) {
          groups.putIfAbsent(child.name.local, () => []).add(child);
        }
      }
      for (final group in groups.values) {
        if (group.length >= 2 &&
            group.any(
                (e) => e.childElements.isNotEmpty || e.attributes.isNotEmpty)) {
          return group;
        }
      }
      final next = <XmlElement>[];
      for (final el in level) {
        next.addAll(el.childElements);
      }
      if (next.isEmpty) break;
      level = next;
    }
    final direct = root.childElements.toList();
    if (direct.length >= 2 &&
        direct.any(
            (e) => e.childElements.isNotEmpty || e.attributes.isNotEmpty)) {
      return direct;
    }
    return <XmlElement>[root];
  }

  static void _putUnique(Map<String, dynamic> out, String key, dynamic value) {
    if (!out.containsKey(key)) {
      out[key] = value;
      return;
    }
    var i = 2;
    while (out.containsKey('$key $i')) {
      i++;
    }
    out['$key $i'] = value;
  }

  static Map<String, dynamic> _xmlRecordToFlatMap(XmlElement el) {
    final out = <String, dynamic>{};
    for (final attr in el.attributes) {
      _putUnique(out, attr.name.local, attr.value);
    }
    final children = el.childElements.toList();
    if (children.isNotEmpty &&
        children.every((c) =>
            c.childElements.isEmpty &&
            c.name.local == children.first.name.local)) {
      for (var i = 0; i < children.length; i++) {
        out['${children.first.name.local} ${i + 1}'] =
            children[i].innerText.trim();
      }
      return out;
    }

    void walk(XmlElement node, String prefix) {
      for (final attr in node.attributes) {
        _putUnique(out,
            prefix.isEmpty ? attr.name.local : '$prefix.${attr.name.local}',
            attr.value);
      }
      for (final child in node.childElements) {
        final key =
            prefix.isEmpty ? child.name.local : '$prefix.${child.name.local}';
        if (child.childElements.isEmpty) {
          _putUnique(out, key, child.innerText.trim());
        } else if (child.childElements.every((c) => c.name.local == 'item')) {
          out[key] = child.childElements
              .map((c) => c.innerText.trim())
              .where((v) => v.isNotEmpty)
              .join(', ');
        } else {
          walk(child, key);
        }
      }
    }

    walk(el, '');
    return out;
  }

  /// Родной XML-формат RockArea (без потерь, повторный импорт без маппинга).
  static String projectsToXml(List<BatchRoutingProject> projects,
      {String operatorName = ''}) {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    builder.element('rockarea', attributes: {'version': '1'}, nest: () {
      builder.element('deviceOperator', nest: operatorName);
      builder.element('projects', nest: () {
        for (final project in projects) {
          builder.element('project',
              nest: () => _writeXmlMap(builder, project.toJson()));
        }
      });
    });
    return builder.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  static void _writeXmlMap(XmlBuilder builder, Map<String, dynamic> map) {
    map.forEach((key, value) {
      if (value == null) return;
      if (value is Map) {
        builder.element(key,
            nest: () => _writeXmlMap(builder, value.cast<String, dynamic>()));
      } else if (value is List) {
        builder.element(key,
            attributes: value.isEmpty ? {'type': 'list'} : const {}, nest: () {
          for (final item in value) {
            if (item is Map) {
              builder.element('item',
                  nest: () => _writeXmlMap(
                      builder, item.cast<String, dynamic>()));
            } else {
              builder.element('item', nest: item);
            }
          }
        });
      } else {
        builder.element(key, nest: value);
      }
    });
  }

  static bool isInternalXml(XmlDocument doc) {
    final root = doc.rootElement;
    if (root.name.local.toLowerCase() != 'rockarea') return false;
    return root.descendantElements
        .any((e) => e.name.local.toLowerCase() == 'project');
  }

  static dynamic _xmlElementValue(XmlElement el) {
    final children = el.childElements.toList();
    if (children.isEmpty) {
      if (el.getAttribute('type') == 'list') return <dynamic>[];
      return el.innerText.trim();
    }
    if (children.every((c) => c.name.local == 'item')) {
      return children.map(_xmlElementValue).toList();
    }
    final map = <String, dynamic>{};
    for (final attr in el.attributes) {
      map[attr.name.local] = attr.value;
    }
    for (final child in children) {
      final key = child.name.local;
      final value = _xmlElementValue(child);
      if (map.containsKey(key)) {
        final existing = map[key];
        if (existing is List) {
          existing.add(value);
        } else {
          map[key] = [existing, value];
        }
      } else {
        map[key] = value;
      }
    }
    return map;
  }

  static dynamic _coerceScalar(String key, String value) {
    const boolKeys = {'sampleMassManual'};
    if (boolKeys.contains(key)) return value.toLowerCase() == 'true';
    const doubleKeys = {
      'massBeforeG',
      'massAfterG',
      'diameterMm',
      'heightMm',
      'sampleMassG',
      'inWaterMassG',
      'waterDensityGcm3',
      'splitAreaCm2',
      'loadKn',
      'shearAngleDeg',
      'shearLoadKn',
      'triaxialLateralLoadKn',
      'triaxialVerticalLoadKn',
      'tpUs',
      'tsUs',
      'dustHeightMm',
      'intervalFrom',
      'intervalTo',
      'shearCutNormalLoadKn',
      'shearCutLoadKn',
      'deformationE',
      'deformationE0',
      'deformationNu',
      'deformationMu',
    };
    if (doubleKeys.contains(key)) {
      final cleaned = value.replaceAll(',', '.');
      if (cleaned.isEmpty) return null;
      return double.tryParse(cleaned);
    }
    const intKeys = {'plannedCount', 'dropsN', 'updatedAtMs'};
    if (intKeys.contains(key)) {
      final cleaned = value.replaceAll(',', '.').split('.').first;
      if (cleaned.isEmpty) return null;
      return int.tryParse(cleaned);
    }
    return value;
  }

  static Map<String, dynamic> _coerceJsonTypes(Map<String, dynamic> input) {
    final out = <String, dynamic>{};
    input.forEach((key, value) {
      if (value is Map) {
        out[key] = _coerceJsonTypes(value.cast<String, dynamic>());
      } else if (value is List) {
        out[key] = value
            .map((e) =>
                e is Map ? _coerceJsonTypes(e.cast<String, dynamic>()) : e)
            .toList();
      } else if (value is String) {
        out[key] = _coerceScalar(key, value);
      } else {
        out[key] = value;
      }
    });
    return out;
  }

  static List<BatchRoutingProject> parseInternalXml(XmlDocument doc,
      {DelimitedImportReport? report}) {
    final result = <BatchRoutingProject>[];
    final nowDate = formatDateTimeNow();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final nodes = doc.rootElement.descendantElements
        .where((e) => e.name.local.toLowerCase() == 'project')
        .toList();
    for (var i = 0; i < nodes.length; i++) {
      try {
        final parsedValue = _xmlElementValue(nodes[i]);
        if (parsedValue is! Map) {
          report?.skipped.add('project ${i + 1}: пустая запись');
          continue;
        }
        final data = _coerceJsonTypes(parsedValue.cast<String, dynamic>());
        final parsed = BatchRoutingProject.fromJson(data);
        final created = BatchRoutingProject(
          id: 'Партия #${(stamp + i).toString().substring(9)}',
          date: parsed.date.isNotEmpty ? parsed.date : nowDate,
          title: parsed.title.isNotEmpty ? parsed.title : 'Импорт XML ${i + 1}',
          lithotypeId: parsed.lithotypeId,
          probes: parsed.probes.isNotEmpty
              ? parsed.probes
              : [ProbeGroup(id: 'p_xml_$i', code: 'Проба 1', plannedCount: 1)],
        );
        result.add(created);
        report?.totalRows += 1;
        report?.importedSamples += created.probes
            .fold<int>(0, (sum, p) => sum + p.samples.length);
      } catch (e) {
        report?.skipped.add('project ${i + 1}: $e');
      }
    }
    return result;
  }

  static List<BatchRoutingProject> parseJsonContent(String raw,
      {DelimitedImportReport? report}) {
    final decoded = jsonDecode(raw);
    final nowDate = formatDateTimeNow();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final rawProjects = <Map<String, dynamic>>[];

    if (decoded is Map<String, dynamic>) {
      if (decoded['projects'] is List) {
        for (final item in decoded['projects'] as List) {
          if (item is Map<String, dynamic>) rawProjects.add(item);
        }
      } else if (decoded['project'] is Map<String, dynamic>) {
        rawProjects.add(decoded['project'] as Map<String, dynamic>);
      } else if (decoded.containsKey('probes')) {
        rawProjects.add(decoded);
      }
    } else if (decoded is List) {
      for (final item in decoded) {
        if (item is Map<String, dynamic>) rawProjects.add(item);
      }
    }

    final result = <BatchRoutingProject>[];
    for (int i = 0; i < rawProjects.length; i++) {
      try {
        final parsed = BatchRoutingProject.fromJson(rawProjects[i]);
        final created = BatchRoutingProject(
          id: 'Партия #${(stamp + i).toString().substring(9)}',
          date: parsed.date.isNotEmpty ? parsed.date : nowDate,
          title: parsed.title.isNotEmpty ? parsed.title : 'Импорт ${i + 1}',
          lithotypeId: parsed.lithotypeId,
          probes: parsed.probes.isNotEmpty
              ? parsed.probes
              : [ProbeGroup(id: 'p_imp_$i', code: 'Проба 1', plannedCount: 1)],
        );
        result.add(created);
        report?.totalRows += 1;
        report?.importedSamples += created.probes
            .fold<int>(0, (sum, p) => sum + p.samples.length);
      } catch (e) {
        report?.skipped.add('запись ${i + 1}: $e');
      }
    }
    return result;
  }

  static PressTestKind _detectPressKind(String? label) {
    final l = (label ?? '').toLowerCase();
    if (l.contains('раст') || l.contains('σр')) return PressTestKind.tension;
    if (l.contains('браз')) return PressTestKind.brazilian;
    if (l.contains('сфер')) return PressTestKind.spheres;
    return PressTestKind.compression;
  }

  static String _matchLithotypeId(String? name) {
    final clean = (name ?? '').trim().toLowerCase();
    if (clean.isEmpty) return 'unknown_rock';
    for (final profile in LithotypeDatabase.profiles) {
      if (profile.name.toLowerCase().contains(clean) || clean.contains(profile.name.split('/').first.trim().toLowerCase())) {
        return profile.id;
      }
    }
    return 'unknown_rock';
  }

  static String _detectCsvSeparator(String text) {
    final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n').where((l) => l.trim().isNotEmpty).take(10).toList();
    String best = ';';
    int bestScore = -1;
    for (final cand in [';', '\t', ',']) {
      final score = lines.fold<int>(0, (sum, l) => sum + cand.allMatches(l).length);
      if (score > bestScore) {
        bestScore = score;
        best = cand;
      }
    }
    return best;
  }

  static String decodeCustomerText(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return _decodeCp1251(bytes);
    }
  }

  static String _cellValueToString(dynamic value) {
    if (value == null) return '';
    if (value is TextCellValue) return value.value.toString().trim();
    if (value is IntCellValue) return value.value.toString();
    if (value is DoubleCellValue) {
      final v = value.value;
      if (v == v.roundToDouble()) return v.toInt().toString();
      return v.toString();
    }
    if (value is BoolCellValue) return value.value ? 'true' : 'false';
    if (value is DateCellValue) {
      final d = value.asDateTimeLocal();
      return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    }
    if (value is DateTimeCellValue) {
      final d = value.asDateTimeLocal();
      return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }
    if (value is TimeCellValue) {
      return '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
    }
    return value.toString().trim();
  }

  static List<String> xlsxSheetNames(List<int> bytes) {
    final excel = Excel.decodeBytes(bytes);
    return excel.tables.keys.toList();
  }

  static String xlsxSheetToDelimitedText(List<int> bytes, {String? sheetName}) {
    final excel = Excel.decodeBytes(bytes);
    final name = sheetName ?? (excel.tables.keys.isNotEmpty ? excel.tables.keys.first : null);
    if (name == null) return '';
    final sheet = excel.tables[name];
    if (sheet == null) return '';
    final buf = StringBuffer();
    for (final row in sheet.rows) {
      final cells = row.map((c) => _cellValueToString(c?.value)).toList();
      // trim trailing empty cells
      var end = cells.length;
      while (end > 0 && cells[end - 1].trim().isEmpty) {
        end--;
      }
      if (end == 0) continue;
      final trimmed = cells.take(end).map((v) => v.replaceAll('\t', ' ').replaceAll('\n', ' ')).join('\t');
      buf.writeln(trimmed);
    }
    return buf.toString();
  }

  static String _decodeCp1251(List<int> bytes) {
    const high = <int>[
      0x0402,0x0403,0x201A,0x0453,0x201E,0x2026,0x2020,0x2021,0x20AC,0x2030,0x0409,0x2039,0x040A,0x040C,0x040B,0x040F,
      0x0452,0x2018,0x2019,0x201C,0x201D,0x2022,0x2013,0x2014,0x00A0,0x2122,0x0459,0x203A,0x045A,0x045C,0x045B,0x045F,
      0x00A0,0x040E,0x045E,0x0408,0x00A4,0x0490,0x00A6,0x00A7,0x0401,0x00A9,0x0404,0x00AB,0x00AC,0x00AD,0x00AE,0x0407,
      0x00B0,0x00B1,0x0406,0x0456,0x0491,0x00B5,0x00B6,0x00B7,0x0451,0x2116,0x0454,0x00BB,0x0458,0x0405,0x0455,0x0457,
    ];
    final sb = StringBuffer();
    for (final b in bytes) {
      final v = b & 0xFF;
      if (v < 0x80) {
        sb.writeCharCode(v);
      } else if (v >= 0xC0) {
        sb.writeCharCode(0x0410 + (v - 0xC0));
      } else {
        sb.writeCharCode(high[v - 0x80]);
      }
    }
    return sb.toString();
  }

  static Map<String, dynamic> analyzeDelimited(String raw, {bool? hasHeaderOverride}) {
    final normalized = raw.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n').where((l) => l.trim().isNotEmpty).toList();
    final sep = _detectCsvSeparator(normalized);
    if (lines.isEmpty) {
      return {'sep': sep, 'headers': <String>[], 'hasHeader': false, 'rows': <List<String>>[], 'allRows': <List<String>>[]};
    }
    final headerCells = parseDelimitedLine(lines.first, sep);
    final headers = headerCells.map((h) => h.trim()).toList();
    final detectedHasHeader = _looksLikeHeader(headers);
    final hasHeader = hasHeaderOverride ?? detectedHasHeader;
    final dataLines = (hasHeader ? lines.skip(1) : lines).take(200).toList();
    final rows = dataLines.map((l) => parseDelimitedLine(l, sep)).toList();
    final allRows = lines.map((l) => parseDelimitedLine(l, sep)).toList();
    return {'sep': sep, 'headers': headers, 'hasHeader': hasHeader, 'detectedHasHeader': detectedHasHeader, 'rows': rows, 'allRows': allRows};
  }

  static List<String> parseDelimitedLine(String line, String sep) {
    final out = <String>[];
    final buf = StringBuffer();
    bool inQuotes = false;
    for (int i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        final nextIsQuote = i + 1 < line.length && line[i + 1] == '"';
        if (inQuotes && nextIsQuote) {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
        continue;
      }
      if (ch == sep && !inQuotes) {
        out.add(buf.toString().trim());
        buf.clear();
        continue;
      }
      buf.write(ch);
    }
    out.add(buf.toString().trim());
    return out;
  }

  static bool _looksLikeHeader(List<String> headers) {
    final h = headers.map((e) => e.toLowerCase()).join(' ');
    const keys = ['парт', 'проб', 'образ', 'мас', 'влаг', 'диам', 'высот', 'нагруз', 'плотн', 'литот', 'сост', 'batch', 'probe', 'sample', 'mass', 'load', 'diam', 'height'];
    return keys.any(h.contains);
  }

  static int _idxColByHeaders(List<String> headers, List<String> keys) {
    for (int i = 0; i < headers.length; i++) {
      final h = headers[i].toLowerCase();
      for (final k in keys) {
        if (h.contains(k)) return i;
      }
    }
    return -1;
  }

  static Map<String, int> _autoDetectCsvMapping(List<String> headers, bool hasHeader) {
    int idx(List<String> keys, int fallback) {
      if (!hasHeader) return fallback;
      return _idxColByHeaders(headers, keys);
    }
    return {
      'batch': idx(['парт', 'batch'], 0),
      'lithotype': idx(['литот', 'порода', 'litho', 'rock'], 1),
      'probe': idx(['шифр', 'проб', 'probe'], hasHeader ? -1 : 1),
      'sample': idx(['образ', 'обр', 'sample'], hasHeader ? -1 : 2),
      'condition': idx(['сост', 'cond', 'state'], hasHeader ? -1 : 3),
      'massBefore': idx(['m до', 'до, г', 'mass before', 'before'], hasHeader ? -1 : 4),
      'massAfter': idx(['m после', 'после, г', 'mass after', 'after', 'm сух'], hasHeader ? -1 : 5),
      'diameter': idx(['диамет', 'd, мм', 'diam'], hasHeader ? -1 : 7),
      'height': idx(['высот', 'h, мм', 'height'], hasHeader ? -1 : 8),
      'sampleMass': idx(['m обр', 'обр., г', 'sample mass'], hasHeader ? -1 : 10),
      'inWaterMass': idx(['m в воде', 'в воде', 'water mass'], hasHeader ? -1 : 11),
      'splitArea': idx(['площад', 'раскол', 'split area', 'area'], hasHeader ? -1 : 13),
      'pressKind': idx(['тип испыт', 'press kind', 'kind'], hasHeader ? -1 : 14),
      'load': idx(['нагруз', 'p, кн', 'load'], hasHeader ? -1 : 15),
      'vp': idx(['vp', 'скорост'], hasHeader ? -1 : 17),
      'protoLn': idx(['l/n', 'протод'], hasHeader ? -1 : 18),
      'shearAngle': idx(['угол', 'срез', 'shear angle'], -1),
      'shearLoad': idx(['нагрузка срез', 'срез кн', 'shear load'], -1),
      'triaxialLateral': idx(['боков', 'латерал', 'sigma3', 'lateral'], -1),
      'triaxialVertical': idx(['вертик', 'осев', 'sigma1', 'vertical', 'axial'], -1),
      'time': idx(['врем', 'дата', 'time', 'date'], -1),
    };
  }

  static List<BatchRoutingProject> parseCsvContent(String raw, {String fallbackTitle = 'Импорт CSV', Map<String, int>? columnMapping, bool? hasHeaderOverride, DelimitedImportReport? report}) {
    final normalized = raw.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n').where((l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty) return [];

    final sep = _detectCsvSeparator(normalized);
    final headerCells = parseDelimitedLine(lines.first, sep);
    final headers = headerCells.map((h) => h.trim().toLowerCase()).toList();
    final hasHeader = hasHeaderOverride ?? _looksLikeHeader(headers);
    final dataLines = (hasHeader ? lines.skip(1) : lines).toList();

    final mapping = <String, int>{..._autoDetectCsvMapping(headers, hasHeader), if (columnMapping != null) ...columnMapping};

    final iBatch = mapping['batch'] ?? -1;
    final iLitho = mapping['lithotype'] ?? -1;
    final iProbe = mapping['probe'] ?? -1;
    final iSample = mapping['sample'] ?? -1;
    final iCond = mapping['condition'] ?? -1;
    final iMassBefore = mapping['massBefore'] ?? -1;
    final iMassAfter = mapping['massAfter'] ?? -1;
    final iDiam = mapping['diameter'] ?? -1;
    final iHeight = mapping['height'] ?? -1;
    final iMassSample = mapping['sampleMass'] ?? -1;
    final iMassWater = mapping['inWaterMass'] ?? -1;
    final iSplitArea = mapping['splitArea'] ?? -1;
    final iPressKind = mapping['pressKind'] ?? -1;
    final iLoad = mapping['load'] ?? -1;
    final iVp = mapping['vp'] ?? -1;
    final iProtoLn = mapping['protoLn'] ?? -1;
    final iShearAngle = mapping['shearAngle'] ?? -1;
    final iShearLoad = mapping['shearLoad'] ?? -1;
    final iTriaxialLateral = mapping['triaxialLateral'] ?? -1;
    final iTriaxialVertical = mapping['triaxialVertical'] ?? -1;
    final iTime = mapping['time'] ?? -1;
    if (report != null && hasHeader) {
      final used = mapping.values.where((v) => v >= 0).toSet();
      for (var hi = 0; hi < headers.length; hi++) {
        final rawHeader = hi < headerCells.length ? headerCells[hi].trim() : '';
        if (rawHeader.isNotEmpty && !used.contains(hi)) {
          report.ignoredColumns.add('${hi + 1}. $rawHeader');
        }
      }
    }

    String cell(List<String> cols, int idx) => (idx >= 0 && idx < cols.length) ? cols[idx].trim() : '';

    final Map<String, BatchRoutingProject> projectsMap = {};
    final stamp = DateTime.now().microsecondsSinceEpoch;
    int pCounter = 0;

    for (var lineIdx = 0; lineIdx < dataLines.length; lineIdx++) {
      final line = dataLines[lineIdx];
      final lineNo = hasHeader ? lineIdx + 2 : lineIdx + 1;
      if (line.toLowerCase().startsWith('сводная таблица')) continue;
      final cols = parseDelimitedLine(line, sep);
      final anyMappedValue = [iBatch, iLitho, iProbe, iSample, iCond, iMassBefore, iMassAfter, iDiam, iHeight, iMassSample, iMassWater, iSplitArea, iPressKind, iLoad, iVp, iProtoLn, iShearAngle, iShearLoad, iTriaxialLateral, iTriaxialVertical, iTime].any(
        (idx) => idx >= 0 && idx < cols.length && cols[idx].trim().isNotEmpty,
      );
      if (!anyMappedValue) {
        report?.skipped.add('строка $lineNo: нет данных в сопоставленных столбцах');
        continue;
      }
      report?.totalRows += 1;
      final batchNameRaw = cell(cols, iBatch);
      final batchKey = batchNameRaw.isNotEmpty ? batchNameRaw : fallbackTitle;

      final project = projectsMap.putIfAbsent(batchKey, () {
        pCounter++;
        return BatchRoutingProject(
          id: 'Партия #${(stamp + pCounter).toString().substring(9)}',
          date: formatDateTimeNow(),
          title: batchKey,
          lithotypeId: _matchLithotypeId(cell(cols, iLitho)),
          probes: [],
        );
      });

      final probeCodeRaw = cell(cols, iProbe);
      final probeKey = probeCodeRaw.isNotEmpty ? probeCodeRaw : 'Проба 1';
      final condRaw = cell(cols, iCond);
      final cond = ['n', 'w', 'd'].contains(condRaw.toLowerCase()) ? condRaw.toLowerCase() : 'n';
      final pKind = _detectPressKind(cell(cols, iPressKind));

      ProbeGroup? probe;
      for (final existing in project.probes) {
        if (existing.code == probeKey && existing.condition == cond) {
          probe = existing;
          break;
        }
      }
      if (probe == null) {
        probe = ProbeGroup(
          id: 'pg_${stamp}_${project.probes.length}',
          code: probeKey,
          condition: cond,
          plannedCount: 1,
          defaultPressKind: pKind,
          routes: <TestRouteType>{},
          samples: [],
        );
        project.probes.add(probe);
      }

      final sampleNoRaw = cell(cols, iSample);
      final massBefore = _parseNum(cell(cols, iMassBefore));
      final massAfter = _parseNum(cell(cols, iMassAfter));
      final diam = _parseNum(cell(cols, iDiam));
      final height = _parseNum(cell(cols, iHeight));
      final sampleMass = _parseNum(cell(cols, iMassSample)) ?? massAfter;
      final inWaterMass = _parseNum(cell(cols, iMassWater));
      final splitArea = _parseNum(cell(cols, iSplitArea));
      final loadKn = _parseNum(cell(cols, iLoad));
      final vp = _parseNum(cell(cols, iVp));
      final protoLn = _parseNum(cell(cols, iProtoLn));
      final shearAngle = _parseNum(cell(cols, iShearAngle));
      final shearLoad = _parseNum(cell(cols, iShearLoad));
      final triaxialLateral = _parseNum(cell(cols, iTriaxialLateral));
      final triaxialVertical = _parseNum(cell(cols, iTriaxialVertical));
      final recordedAt = cell(cols, iTime);

      if (massBefore != null || massAfter != null) probe.routes.add(TestRouteType.moisture);
      if (diam != null || height != null) probe.routes.add(TestRouteType.dimensions);
      if (sampleMass != null || inWaterMass != null) probe.routes.add(TestRouteType.waterDensity);
      if (loadKn != null || splitArea != null) probe.routes.add(TestRouteType.press);
      if (vp != null) probe.routes.add(TestRouteType.ultrasonic);
      if (protoLn != null) probe.routes.add(TestRouteType.protodyakonov);
      if (shearAngle != null || shearLoad != null) probe.routes.add(TestRouteType.shearCompression);
      if (triaxialLateral != null || triaxialVertical != null) probe.routes.add(TestRouteType.triaxialCompression);

      double? tpUs;
      if (vp != null && vp > 0 && height != null && height > 0) {
        tpUs = (height / vp) * 1000.0;
      }

      final sample = RoutedSample(
        sampleNo: sampleNoRaw.isNotEmpty ? sampleNoRaw : '${probe.samples.length + 1}',
        condition: cond,
        recordedAt: recordedAt.isNotEmpty ? recordedAt : null,
        massBeforeG: massBefore,
        massAfterG: massAfter,
        diameterMm: diam,
        heightMm: height,
        sampleMassG: sampleMass,
        sampleMassManual: sampleMass != null && sampleMass != massAfter,
        inWaterMassG: inWaterMass,
        splitAreaCm2: splitArea,
        loadKn: loadKn,
        pressKind: pKind,
        tpUs: tpUs,
        dustHeightMm: protoLn,
        dropsN: protoLn != null ? 1 : null,
        shearAngleDeg: shearAngle,
        shearLoadKn: shearLoad,
        triaxialLateralLoadKn: triaxialLateral,
        triaxialVerticalLoadKn: triaxialVertical,
      );
      probe.samples.add(sample);
      probe.plannedCount = probe.samples.length;
      report?.importedSamples += 1;
    }

    return projectsMap.values.toList();
  }
}

class DelimitedImportReport {
  int totalRows = 0;
  int importedSamples = 0;
  int restoredPhotos = 0;
  final List<String> skipped = <String>[];
  final List<String> ignoredColumns = <String>[];
}

class BatchRoutingModuleScreen extends StatefulWidget {
  const BatchRoutingModuleScreen({super.key});

  @override
  State<BatchRoutingModuleScreen> createState() => _BatchRoutingModuleScreenState();
}

class _BatchRoutingModuleScreenState extends State<BatchRoutingModuleScreen> {
  List<BatchRoutingProject> _projects = [];
  bool _loading = true;
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await BatchRoutingStorage.getProjects();
    if (mounted) {
      setState(() {
        _projects = list;
        _selectedIds.removeWhere((id) => !_projects.any((p) => p.id == id));
        if (_selectedIds.isEmpty) _selectionMode = false;
        _loading = false;
      });
    }
  }

  Future<void> _openExportDialog(List<BatchRoutingProject> targets) async {
    if (targets.isEmpty) return;
    final sections = <BatchExportSection>{...BatchExportSection.values};
    final pressKinds = <PressTestKind>{...PressTestKind.values};
    bool allSections = true;

    String sectionLabel(BatchExportSection sec) {
      switch (sec) {
        case BatchExportSection.moisture: return 'Влажность (W)';
        case BatchExportSection.dimensions: return 'Размеры (d, h)';
        case BatchExportSection.waterDensity: return 'Плотность (гидростат.)';
        case BatchExportSection.press: return 'Пресс / прочность';
        case BatchExportSection.ultrasonic: return 'УЗК';
        case BatchExportSection.protodyakonov: return 'Протодьяконов';
        case BatchExportSection.shearCompression: return 'Срез со сжатием (угол, кН) / ГОСТ 21153.5-88';
        case BatchExportSection.triaxialCompression: return 'Трёхосное сжатие (бок/верт, кН) / ГОСТ 21153.3-85';
      }
    }
    String pressKindLabel(PressTestKind k) {
      switch (k) {
        case PressTestKind.compression: return 'Сжатие Rc';
        case PressTestKind.tension: return 'Растяжение Rt';
        case PressTestKind.brazilian: return 'Бразильский';
        case PressTestKind.spheres: return 'Сфер. инд.';
      }
    }
    String prefixForSelection() {
      if (allSections && sections.length == BatchExportSection.values.length && pressKinds.length == PressTestKind.values.length) {
        return targets.length == 1 ? 'Сводка_партии' : 'Сводка_партий';
      }
      if (sections.length == 1 && sections.first == BatchExportSection.press && pressKinds.length == 1 && pressKinds.first == PressTestKind.tension) {
        return targets.length == 1 ? 'Растяжение_партии' : 'Растяжение_партий';
      }
      return targets.length == 1 ? 'Выборочная_сводка_партии' : 'Выборочная_сводка_партий';
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          void syncAllFlag() {
            allSections = sections.length == BatchExportSection.values.length && pressKinds.length == PressTestKind.values.length;
          }
          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Text('Экспорт (${targets.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            content: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.of(ctx).size.height * 0.82),
              child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                CheckboxListTile(
                  dense: true, contentPadding: EdgeInsets.zero, value: allSections,
                  title: const Text('Общая сводная (все модули)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  onChanged: (v) {
                    setLocal(() {
                      allSections = v ?? false;
                      if (allSections) {
                        sections..clear()..addAll(BatchExportSection.values);
                        pressKinds..clear()..addAll(PressTestKind.values);
                      } else {
                        sections.clear();
                        pressKinds.clear();
                      }
                    });
                  },
                ),
                const Divider(height: 10),
                const Text('Модули для выгрузки:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
                ...BatchExportSection.values.map((sec) => CheckboxListTile(
                  dense: true, contentPadding: EdgeInsets.zero, value: sections.contains(sec),
                  title: Text(sectionLabel(sec), style: const TextStyle(fontSize: 12)),
                  onChanged: (v) {
                    setLocal(() {
                      if (v == true) {
                        sections.add(sec);
                        if (sec == BatchExportSection.press && pressKinds.isEmpty) pressKinds.addAll(PressTestKind.values);
                      } else {
                        sections.remove(sec);
                      }
                      syncAllFlag();
                    });
                  },
                )),
                if (sections.contains(BatchExportSection.press)) ...[
                  const SizedBox(height: 6),
                  const Text('Фильтр по пресс-испытаниям:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final k in PressTestKind.values)
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        selected: pressKinds.contains(k),
                        label: Text(pressKindLabel(k), style: const TextStyle(fontSize: 11)),
                        onSelected: (v) { setLocal(() { v ? pressKinds.add(k) : pressKinds.remove(k); syncAllFlag(); }); },
                      ),
                  ]),
                  const SizedBox(height: 4),
                  const Text('Если выбрать не все типы пресса, в выгрузку попадут только строки с отмеченными типами.', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                ],
              ]),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await BatchRoutingStorage.exportProjectsBundle(context: context, projects: targets);
                },
                child: const Text('ZIP + фото'),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await BatchRoutingStorage.exportProjectsXml(context: context, projects: targets);
                },
                child: const Text('XML'),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await BatchRoutingStorage.exportProjectsJson(context: context, projects: targets);
                },
                child: const Text('JSON'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
                onPressed: () async {
                  if (sections.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Выберите хотя бы один модуль для выгрузки'))); return; }
                  if (sections.contains(BatchExportSection.press) && pressKinds.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Для модуля \"Пресс\" выберите хотя бы один тип испытания'))); return; }
                  Navigator.pop(ctx);
                  await BatchRoutingStorage.exportProjectsCsv(context: context, projects: targets, sections: Set<BatchExportSection>.from(sections), pressKinds: Set<PressTestKind>.from(pressKinds), filePrefix: prefixForSelection());
                },
                icon: const Icon(Icons.table_view, size: 16),
                label: const Text('Выгрузить CSV'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openEditor([BatchRoutingProject? project]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => BatchRoutingEditorScreen(existingProject: project)),
    );
    _load();
  }

  Future<void> _importBatchFromFile() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json', 'csv', 'tsv', 'txt', 'xlsx', 'xml', 'zip'],
      );
      if (picked == null || picked.files.isEmpty) return;
      final path = picked.files.first.path;
      if (path == null) return;

      final file = File(path);
      final bytes = await file.readAsBytes();
      final ext = path.split('.').last.toLowerCase();
      final baseName = picked.files.first.name.replaceAll(
          RegExp(r'\.(json|csv|tsv|txt|xlsx|xml|zip)$', caseSensitive: false), '');

      List<BatchRoutingProject> imported = [];
      final importReport = DelimitedImportReport();
      String? importMode;
      String? targetProjectId;
      var cancelled = false;

      Future<void> applyDelimited(String contentForImport) async {
        final prepared = await _showDelimitedImportDialog(
            content: contentForImport, fallbackTitle: baseName);
        if (prepared == null) {
          cancelled = true;
          return;
        }
        final title = (prepared['title'] as String?)?.trim() ?? '';
        imported = BatchRoutingStorage.parseCsvContent(
          contentForImport,
          fallbackTitle: title.isNotEmpty ? title : baseName,
          columnMapping: prepared['mapping'] as Map<String, int>,
          hasHeaderOverride: prepared['hasHeader'] as bool?,
          report: importReport,
        );
        importMode = prepared['mode'] as String?;
        targetProjectId = prepared['targetProjectId'] as String?;
      }

      Future<bool> rejectEmpty(String message) async {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                backgroundColor: const Color(0xFFDC2626),
                content: Text(message)),
          );
        }
        return true;
      }

      if (ext == 'zip') {
        final archive = ZipDecoder().decodeBytes(bytes);
        final manifest = BatchRoutingStorage.readBundleManifest(archive);
        if (manifest != null) {
          imported = BatchRoutingStorage.parseJsonContent(
            jsonEncode(manifest),
            report: importReport,
          );
        } else {
          final xmlText = BatchRoutingStorage.readBundleNativeXml(archive);
          if (xmlText == null) {
            await rejectEmpty('В ZIP не найден файл партии RockArea.');
            return;
          }
          imported = BatchRoutingStorage.parseInternalXml(
            XmlDocument.parse(xmlText),
            report: importReport,
          );
        }
        if (imported.isEmpty) {
          await rejectEmpty('Не удалось восстановить партию из ZIP.');
          return;
        }
        for (var i = 0; i < imported.length; i++) {
          final dir = await BatchRoutingStorage.ensureBundlePhotosDir(
              imported[i].displayBatchName);
          final safe = BatchRoutingStorage._safeExportFolder(
              imported[i].displayBatchName);
          final prefix = imported.length > 1 ? 'Партии/$safe/' : '';
          importReport.restoredPhotos +=
              await BatchRoutingStorage.extractBundlePhotosForProject(
            archive: archive,
            targetDir: dir,
            manifest: manifest,
            project: imported[i],
            projectIndex: i,
            archivePrefix: prefix,
          );
        }
      } else if (ext == 'json') {
        final content = BatchRoutingStorage.decodeCustomerText(bytes);
        if (BatchRoutingStorage.isInternalJsonText(content)) {
          imported = BatchRoutingStorage.parseJsonContent(content,
              report: importReport);
        } else {
          final foreign = BatchRoutingStorage.foreignJsonToDelimited(content);
          if (foreign.trim().isEmpty) {
            await rejectEmpty('В JSON не найдено записей для импорта.');
            return;
          }
          await applyDelimited(foreign);
          if (cancelled) return;
        }
      } else if (ext == 'xml') {
        final content = BatchRoutingStorage.decodeCustomerText(bytes);
        final doc = XmlDocument.parse(content);
        if (BatchRoutingStorage.isInternalXml(doc)) {
          imported =
              BatchRoutingStorage.parseInternalXml(doc, report: importReport);
        } else {
          final foreign = BatchRoutingStorage.foreignXmlToDelimited(doc);
          if (foreign.trim().isEmpty) {
            await rejectEmpty('В XML не найдено записей для импорта.');
            return;
          }
          await applyDelimited(foreign);
          if (cancelled) return;
        }
      } else {
        String content;
        if (ext == 'xlsx') {
          final sheets = BatchRoutingStorage.xlsxSheetNames(bytes);
          if (sheets.isEmpty) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  backgroundColor: Color(0xFFDC2626),
                  content: Text('В XLSX не найдено листов для импорта.')));
            }
            return;
          }
          String selectedSheet = sheets.first;
          if (sheets.length > 1 && mounted) {
            final pickedSheet = await showDialog<String>(
              context: context,
              builder: (ctx) => StatefulBuilder(
                builder: (ctx, setLocal) => AlertDialog(
                  backgroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  title: const Text('Выберите лист Excel',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  content: DropdownButtonFormField<String>(
                    value: selectedSheet,
                    isExpanded: true,
                    items: sheets
                        .map((s) => DropdownMenuItem(
                            value: s,
                            child:
                                Text(s, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) =>
                        setLocal(() => selectedSheet = v ?? selectedSheet),
                    decoration: const InputDecoration(
                        border: OutlineInputBorder(), isDense: true),
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Отмена')),
                    ElevatedButton(
                        onPressed: () => Navigator.pop(ctx, selectedSheet),
                        child: const Text('Далее')),
                  ],
                ),
              ),
            );
            if (pickedSheet == null) return;
            selectedSheet = pickedSheet;
          }
          content = BatchRoutingStorage.xlsxSheetToDelimitedText(bytes,
              sheetName: selectedSheet);
        } else {
          content = BatchRoutingStorage.decodeCustomerText(bytes);
        }
        await applyDelimited(content);
        if (cancelled) return;
      }

      // Общий режим: добавить в существующую партию (для JSON/CSV/XLSX/TSV/XML)
      if (mounted &&
          (importReport.totalRows > 0 ||
              importReport.skipped.isNotEmpty ||
              importReport.ignoredColumns.isNotEmpty)) {
        await _showImportReportDialog(importReport);
      }

      final existingTargetId = targetProjectId;
      if (importMode == 'existing' &&
          existingTargetId != null &&
          existingTargetId.isNotEmpty) {
        final existing = await BatchRoutingStorage.getProjects();
        BatchRoutingProject? target;
        for (final p in existing) {
          if (p.id == existingTargetId) {
            target = p;
            break;
          }
        }
        if (target == null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                backgroundColor: Color(0xFFDC2626),
                content: Text('Выбранная партия не найдена. Импорт отменён.')));
          }
          return;
        }
        for (final src in imported) {
          for (final probe in src.probes) {
            target.probes.add(probe);
          }
        }
        await BatchRoutingStorage.saveProject(target);
        await _load();
        final probesCount =
            imported.fold<int>(0, (sum, p) => sum + p.probes.length);
        final samplesCount = imported.fold<int>(
            0,
            (sum, p) => sum + p.probes.fold<int>(0, (s2, pr) => s2 + pr.samples.length));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                backgroundColor: const Color(0xFF059669),
                content: Text(
                    'Добавлено в партию "${target.displayBatchName}": проб $probesCount, образцов $samplesCount${importReport.restoredPhotos > 0 ? ' • фото: ${importReport.restoredPhotos}' : ''}')),
          );
        }
        return;
      }

      if (imported.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                backgroundColor: Color(0xFFDC2626),
                content: Text(
                    'Не удалось распознать данные в файле. Проверьте разделитель и сопоставление колонок.')),
          );
        }
        return;
      }

      for (final proj in imported) {
        await BatchRoutingStorage.saveProject(proj);
      }
      await _load();

      final probesCount =
          imported.fold<int>(0, (sum, p) => sum + p.probes.length);
      final samplesCount = imported.fold<int>(
          0,
          (sum, p) => sum + p.probes.fold<int>(0, (s2, pr) => s2 + pr.samples.length));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF059669),
            content: Text(
                'Импортировано партий: ${imported.length} • проб: $probesCount • образцов: $samplesCount${importReport.restoredPhotos > 0 ? ' • фото: ${importReport.restoredPhotos}' : ''}'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              backgroundColor: const Color(0xFFDC2626),
              content: Text('Ошибка импорта: $e')),
        );
      }
    }
  }

  Future<void> _showImportReportDialog(DelimitedImportReport report) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(Icons.fact_check_outlined, color: Color(0xFF2563EB)),
            SizedBox(width: 8),
            Text('Отчёт об импорте', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _importReportLine('Строк с данными', '${report.totalRows}'),
                _importReportLine('Создано образцов', '${report.importedSamples}'),
                if (report.restoredPhotos > 0)
                  _importReportLine('Восстановлено фото', '${report.restoredPhotos}'),
                _importReportLine('Пропущено строк', '${report.skipped.length}'),
                if (report.skipped.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('Пропущенные строки:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 4),
                  ...report.skipped.take(10).map(
                    (row) => Text('• $row', style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C))),
                  ),
                  if (report.skipped.length > 10)
                    Text('… и ещё ${report.skipped.length - 10}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                ],
                if (report.ignoredColumns.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('Столбцы без сопоставления:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 4),
                  ...report.ignoredColumns.take(10).map(
                    (col) => Text('• $col', style: const TextStyle(fontSize: 12, color: Color(0xFFB45309))),
                  ),
                  if (report.ignoredColumns.length > 10)
                    Text('… и ещё ${report.ignoredColumns.length - 10}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Понятно')),
        ],
      ),
    );
  }

  Widget _importReportLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13, color: Color(0xFF475569)))),
          Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Future<Map<String, dynamic>?> _showDelimitedImportDialog({
    required String content,
    required String fallbackTitle,
  }) async {
    Map<String, dynamic> analysis = BatchRoutingStorage.analyzeDelimited(content);
    List<String> headers = (analysis['headers'] as List<String>);
    bool hasHeader = analysis['hasHeader'] as bool;
    List<List<String>> rows = (analysis['rows'] as List<List<String>>);
    final sep = analysis['sep'] as String;
    final mapping = <String, int>{...BatchRoutingStorage._autoDetectCsvMapping(headers.map((e) => e.toLowerCase()).toList(), hasHeader)};
    final existingProjects = await BatchRoutingStorage.getProjects();
    String importMode = 'new'; // new | existing
    String? targetProjectId = existingProjects.isNotEmpty ? existingProjects.first.id : null;
    final titleCtrl = TextEditingController(text: fallbackTitle);

    final fields = <Map<String, String>>[
      {'key': 'batch', 'label': 'Партия / название'},
      {'key': 'lithotype', 'label': 'Литотип / порода'},
      {'key': 'probe', 'label': 'Шифр пробы'},
      {'key': 'sample', 'label': '№ образца'},
      {'key': 'condition', 'label': 'Состояние (n/w/d)'},
      {'key': 'massBefore', 'label': 'Масса до, г'},
      {'key': 'massAfter', 'label': 'Масса после / сухая, г'},
      {'key': 'diameter', 'label': 'Диаметр, мм'},
      {'key': 'height', 'label': 'Высота, мм'},
      {'key': 'sampleMass', 'label': 'Масса образца, г'},
      {'key': 'inWaterMass', 'label': 'Масса в воде, г'},
      {'key': 'splitArea', 'label': 'Площадь раскола, см²'},
      {'key': 'pressKind', 'label': 'Тип пресса'},
      {'key': 'load', 'label': 'Нагрузка, кН'},
      {'key': 'vp', 'label': 'Vp / скорость'},
      {'key': 'protoLn', 'label': 'Протодьяконов l/n'},
      {'key': 'shearAngle', 'label': 'Угол среза, град'},
      {'key': 'shearLoad', 'label': 'Нагрузка среза, кН'},
      {'key': 'triaxialLateral', 'label': 'Боковая нагрузка (трёхосное), кН'},
      {'key': 'triaxialVertical', 'label': 'Вертикальная нагрузка (трёхосное), кН'},
      {'key': 'time', 'label': 'Дата/время'},
    ];

    String colLabel(int index) {
      if (index < 0 || index >= headers.length) return 'Колонка ${index + 1}';
      final h = headers[index].trim();
      return h.isEmpty ? 'Колонка ${index + 1}' : '${index + 1}. $h';
    }

    final maxCols = [
      headers.length,
      ...rows.map((r) => r.length),
    ].fold<int>(0, (a, b) => a > b ? a : b);

    if (!mounted) return null;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Text('Импорт данных заказчика (CSV/TSV)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 860, maxHeight: MediaQuery.of(ctx).size.height * 0.82),
            child: SizedBox(
              width: double.infinity,
              child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Разделитель: ${sep == '\t' ? 'TAB' : sep} • Строк данных: ${rows.length} • ${hasHeader ? 'первая строка — заголовок' : 'заголовок не используется'}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Checkbox(
                        value: hasHeader,
                        onChanged: (v) {
                          setLocal(() {
                            hasHeader = v ?? false;
                            analysis = BatchRoutingStorage.analyzeDelimited(content, hasHeaderOverride: hasHeader);
                            headers = (analysis['headers'] as List<String>);
                            rows = (analysis['rows'] as List<List<String>>);
                            final auto = BatchRoutingStorage._autoDetectCsvMapping(headers.map((e) => e.toLowerCase()).toList(), hasHeader);
                            for (final e in auto.entries) {
                              final cur = mapping[e.key] ?? -1;
                              if (cur < 0) mapping[e.key] = e.value;
                            }
                          });
                        },
                      ),
                      const Expanded(child: Text('Первая строка содержит заголовки колонок', style: TextStyle(fontSize: 12))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: importMode,
                    decoration: const InputDecoration(
                      labelText: 'Куда импортировать',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem(value: 'new', child: Text('Создать новую партию')),
                      DropdownMenuItem(
                        value: 'existing',
                        enabled: existingProjects.isNotEmpty,
                        child: Text(existingProjects.isNotEmpty ? 'Добавить в существующую партию' : 'Добавить в существующую партию (нет партий)'),
                      ),
                    ],
                    onChanged: (v) => setLocal(() => importMode = v ?? 'new'),
                  ),
                  const SizedBox(height: 8),
                  if (importMode == 'existing')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: DropdownButtonFormField<String>(
                        value: targetProjectId,
                        decoration: const InputDecoration(
                          labelText: 'Выберите партию',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: existingProjects
                            .map((p) => DropdownMenuItem<String>(value: p.id, child: Text('${p.displayBatchName} (${p.date})', overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: (v) => setLocal(() => targetProjectId = v),
                      ),
                    ),
                  if (importMode == 'new')
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Название новой партии',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  const SizedBox(height: 10),
                  const Text('Сопоставление колонок', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155))),
                  const SizedBox(height: 6),
                  ...fields.map((f) {
                    final key = f['key']!;
                    final value = mapping[key] ?? -1;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Expanded(flex: 4, child: Text(f['label']!, style: const TextStyle(fontSize: 12))),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 6,
                            child: DropdownButtonFormField<int>(
                              value: (value >= 0 && value < maxCols) ? value : -1,
                              isExpanded: true,
                              decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                              items: [
                                const DropdownMenuItem<int>(value: -1, child: Text('Не импортировать')),
                                for (int i = 0; i < maxCols; i++)
                                  DropdownMenuItem<int>(value: i, child: Text(colLabel(i), overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (v) => setLocal(() => mapping[key] = v ?? -1),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  const Text('Предпросмотр (первые строки)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF334155))),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFE2E8F0))),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Text(
                        rows.take(5).map((r) => r.join(' | ')).join('\n').trim().isEmpty ? 'Нет строк для предпросмотра' : rows.take(5).map((r) => r.join(' | ')).join('\n'),
                        style: const TextStyle(fontSize: 11, color: Color(0xFF475569), fontFamily: 'monospace'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text('Импорт создаст новые партии (существующие не перезаписываются).', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                ],
              ),
            ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
              onPressed: () {
                if (importMode == 'existing' && (targetProjectId == null || targetProjectId!.isEmpty)) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Выберите партию для добавления данных.')));
                  return;
                }
                Navigator.pop(ctx, {
                  'mapping': mapping,
                  'title': titleCtrl.text,
                  'hasHeader': hasHeader,
                  'mode': importMode,
                  'targetProjectId': targetProjectId,
                });
              },
              child: const Text('Импортировать'),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
    return result;
  }

  List<BatchRoutingProject> get _selectedProjects =>
      _projects.where((p) => _selectedIds.contains(p.id)).toList();

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
        if (_selectedIds.isEmpty) _selectionMode = false;
      } else {
        _selectedIds.add(id);
        _selectionMode = true;
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_selectedIds.length == _projects.length && _projects.isNotEmpty) {
        _selectedIds.clear();
        _selectionMode = false;
      } else {
        _selectedIds
          ..clear()
          ..addAll(_projects.map((p) => p.id));
        _selectionMode = _selectedIds.isNotEmpty;
      }
    });
  }

  Future<void> _confirmAndDeleteProject(BatchRoutingProject project) async {
    if (!AuthService.instance.canDeleteData) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Удаление партий доступно только администратору')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text(
          'Удалить партию?',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
        ),
        content: Text(
          'Партия «${project.displayBatchName}» и все введённые пробы будут удалены без возможности восстановления.',
          style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await BatchRoutingStorage.deleteProject(project.id);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(_selectionMode ? 'Выбрано: ${_selectedIds.length}' : 'Проработка партии'),
        actions: [
          if (_projects.isNotEmpty)
            IconButton(
              icon: Icon(
                _selectionMode ? Icons.check_box : Icons.checklist,
                color: const Color(0xFF2563EB),
              ),
              tooltip: _selectionMode ? 'Выбрать все / снять выбор' : 'Выбрать несколько партий',
              onPressed: _toggleSelectAll,
            ),
          IconButton(
            icon: const Icon(Icons.file_upload_outlined, color: Color(0xFF2563EB)),
            tooltip: 'Импорт (.csv / .json / .xml / .zip)',
            onPressed: _importBatchFromFile,
          ),
          if (_projects.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.file_download_outlined, color: Color(0xFF2563EB)),
              tooltip: 'Экспорт',
              onPressed: () async {
                final targets = _selectionMode && _selectedProjects.isNotEmpty
                    ? List<BatchRoutingProject>.from(_selectedProjects)
                    : List<BatchRoutingProject>.from(_projects);
                if (targets.isEmpty || !context.mounted) return;
                await _openExportDialog(targets);
              },
            ),
        ],
      ),
      floatingActionButton: _selectionMode
          ? null
          : FloatingActionButton.extended(
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add),
              label: const Text('Новая партия', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
      bottomNavigationBar: _selectionMode && _selectedProjects.isNotEmpty
          ? Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
                        onPressed: () => BatchRoutingStorage.exportProjectsCsv(
                          context: context,
                          projects: _selectedProjects,
                        ),
                        icon: const Icon(Icons.table_view, size: 16),
                        label: Text('CSV (${_selectedProjects.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                        onPressed: () => BatchRoutingStorage.exportProjectsJson(
                          context: context,
                          projects: _selectedProjects,
                        ),
                        icon: const Icon(Icons.data_object, size: 16),
                        label: Text('JSON (${_selectedProjects.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Color(0xFF64748B)),
                      tooltip: 'Снять выделение',
                      onPressed: () => setState(() {
                        _selectedIds.clear();
                        _selectionMode = false;
                      }),
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _projects.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: const BoxDecoration(color: Color(0xFFEFF6FF), shape: BoxShape.circle),
                          child: const Icon(Icons.account_tree_outlined, size: 42, color: Color(0xFF2563EB)),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Нет проработанных партий',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Создайте новую партию или импортируйте готовый файл .csv / .json / .xml / .zip.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF2563EB),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              onPressed: () => _openEditor(),
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Начать проработку', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              onPressed: _importBatchFromFile,
                              icon: const Icon(Icons.file_upload_outlined),
                              label: const Text('Импорт файла'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final maxWidth = constraints.maxWidth >= 1000 ? 1100.0 : constraints.maxWidth;
                    return Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxWidth),
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                          itemCount: _projects.length,
                          itemBuilder: (context, idx) {
                    final p = _projects[idx];
                    final totalSamples = p.probes.fold<int>(0, (acc, pr) => acc + pr.samples.length);
                    final checked = _selectedIds.contains(p.id);
                    return Card(
                      color: checked ? const Color(0xFFF0F9FF) : Colors.white,
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: checked ? const Color(0xFF2563EB) : Colors.transparent),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onLongPress: () => _toggleSelection(p.id),
                        onTap: () {
                          if (_selectionMode) {
                            _toggleSelection(p.id);
                          } else {
                            _openEditor(p);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (_selectionMode)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Checkbox(
                                        value: checked,
                                        activeColor: const Color(0xFF2563EB),
                                        onChanged: (_) => _toggleSelection(p.id),
                                      ),
                                    ),
                                  Expanded(
                                    child: Text(
                                      p.displayBatchName,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(6)),
                                    child: Text(
                                      'Проб: ${p.probes.length} • Обр.: $totalSamples',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF2563EB)),
                                    ),
                                  ),
                                  PopupMenuButton<String>(
                                    icon: const Icon(Icons.more_vert, size: 18, color: Color(0xFF64748B)),
                                    onSelected: (val) {
                                      if (val == 'csv') {
                                        BatchRoutingStorage.exportSummaryCsv(context: context, project: p);
                                      } else if (val == 'json') {
                                        BatchRoutingStorage.exportDesktopJson(context: context, project: p);
                                      } else if (val == 'xml') {
                                        BatchRoutingStorage.exportProjectsXml(context: context, projects: [p]);
                                      } else if (val == 'zip') {
                                        BatchRoutingStorage.exportProjectsBundle(context: context, projects: [p]);
                                      } else if (val == 'delete') {
                                        _confirmAndDeleteProject(p);
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(value: 'csv', child: Text('Экспорт в .csv')),
                                      PopupMenuItem(value: 'json', child: Text('Экспорт в .json')),
                                      PopupMenuItem(value: 'xml', child: Text('Экспорт в .xml')),
                                      PopupMenuItem(value: 'zip', child: Text('ZIP + фото')),
                                      PopupMenuItem(value: 'delete', child: Text('Удалить', style: TextStyle(color: Color(0xFFDC2626)))),
                                    ],
                                  ),
                                ],
                              ),
                              Text(
                                '${p.lithotype.name} • ${p.date}',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                      ),
                    );
                  },
                ),
    );
  }
}

class BatchRoutingEditorScreen extends StatefulWidget {
  final BatchRoutingProject? existingProject;
  const BatchRoutingEditorScreen({super.key, this.existingProject});

  @override
  State<BatchRoutingEditorScreen> createState() => _BatchRoutingEditorScreenState();
}

class _BatchRoutingEditorScreenState extends State<BatchRoutingEditorScreen>
    with SingleTickerProviderStateMixin {
  late BatchRoutingProject _project;
  late TabController _tabCtrl;
  late TextEditingController _titleCtrl;
  bool _headerCollapsed = false;
  final Set<String> _expandedProbes = <String>{};

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 6, vsync: this);
    final dateStr = formatDateTimeNow();

    _project = widget.existingProject ??
        BatchRoutingProject(
          id: 'Партия #${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}',
          date: dateStr,
        );
    _titleCtrl = TextEditingController(text: _project.title);
    _autoSaveSilently();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _autoSaveSilently() async {
    if (!AuthService.instance.canEditData) return;
    _project.title = _titleCtrl.text.trim();
    await BatchRoutingStorage.saveProject(_project);
  }

  void _mutateAndAutoSave(VoidCallback action) {
    if (!AuthService.instance.canEditData) return;
    setState(action);
    _autoSaveSilently();
  }

  Future<bool> _confirmExit() async {
    await _autoSaveSilently();
    if (!mounted) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text(
          'Выйти из проработки партии?',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
        ),
        content: const Text(
          'Данные автоматически сохранены в базе партии и зеркале журнала. Выйти на предыдущий экран?',
          style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Остаться'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  int _nextProbeNumber() {
    int maxNo = 0;
    for (final p in _project.probes) {
      final n = int.tryParse(TestCipher.probeNumber(p.code));
      if (n != null && n > maxNo) maxNo = n;
    }
    return maxNo >= _project.probes.length ? maxNo + 1 : _project.probes.length + 1;
  }

  void _addProbe() {
    final id = 'p_${DateTime.now().microsecondsSinceEpoch}';
    _mutateAndAutoSave(() {
      _project.probes.add(
        ProbeGroup(
          id: id,
          code: 'Проба ${_nextProbeNumber()}',
          plannedCount: 1,
          routes: <TestRouteType>{},
        ),
      );
      _expandedProbes.add(id);
    });
  }

  void _insertProbeAt(int index) {
    final id = 'p_${DateTime.now().microsecondsSinceEpoch}';
    _mutateAndAutoSave(() {
      final pos = index.clamp(0, _project.probes.length);
      _project.probes.insert(
        pos,
        ProbeGroup(
          id: id,
          code: 'Проба ${_nextProbeNumber()}',
          plannedCount: 1,
          routes: <TestRouteType>{},
        ),
      );
      _expandedProbes.add(id);
    });
  }

  void _duplicateProbe(int index) {
    final source = _project.probes[index];
    final nextNum = _project.probes.length + 1;
    final baseCode = source.code.isNotEmpty ? source.code : 'Проба';
    _mutateAndAutoSave(() {
      _project.probes.insert(
        index + 1,
        source.cloneWith(
          newId: 'p_${DateTime.now().microsecondsSinceEpoch}',
          newCode: '$baseCode ($nextNum)',
          overrideRoutes: Set<TestRouteType>.from(source.routes),
        ),
      );
    });
  }

  String _routeShortTitle(TestRouteType t) {
    switch (t) {
      case TestRouteType.moisture:
        return 'Влажность';
      case TestRouteType.dimensions:
        return 'Размеры';
      case TestRouteType.waterDensity:
        return 'Плотность (вода)';
      case TestRouteType.press:
        return 'Пресс';
      case TestRouteType.ultrasonic:
        return 'УЗК';
      case TestRouteType.protodyakonov:
        return 'Протодьяконов';
      case TestRouteType.shearCompression:
        return 'Срез + сжатие';
      case TestRouteType.triaxialCompression:
        return 'Трёхосное сжатие';
      case TestRouteType.shearAlong:
        return 'Сдвиг (распил/трещина)';
      case TestRouteType.deformation:
        return 'Деформационные характеристики';
    }
  }

  String _sampleCipher(ProbeGroup probe, RoutedSample s, TestRouteType route) {
    return TestCipher.sampleCipher(
      objectName: probe.objectName,
      probeCode: probe.code,
      sampleNo: s.sampleNo,
      testCode: TestCipher.routeCode(route, pressKind: s.pressKind),
      condition: s.condition,
    );
  }

  String _pressKindLabel(PressTestKind k) {
    switch (k) {
      case PressTestKind.compression:
        return 'Сжатие Rc';
      case PressTestKind.tension:
        return 'Растяжение σр';
      case PressTestKind.brazilian:
        return 'Бразильский';
      case PressTestKind.spheres:
        return 'Сфер. инд.';
    }
  }

  Future<void> _openBatchGeneratorDialog() async {
    final prefixCtrl = TextEditingController(text: 'Проба');
    final countCtrl = TextEditingController();
    final startIdxCtrl = TextEditingController(text: '1');
    final samplesCtrl = TextEditingController();
    final selectedConds = <String>{'n'};
    final selectedRoutes = <TestRouteType>{};
    final selectedPressKinds = <PressTestKind>{PressTestKind.compression};

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Text(
            'Серийное добавление проб',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
          ),
          content: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 760, maxHeight: MediaQuery.of(ctx).size.height * 0.82),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                TextField(
                  controller: prefixCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Префикс шифра',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: startIdxCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Старт №',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: countCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Кол-во проб',
                          hintText: 'напр. 5',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: samplesCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Обр. в пробе',
                          hintText: 'напр. 6',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text('Состояние (n / w / d):', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    for (final c in ['n', 'w', 'd']) ...[
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        selected: selectedConds.contains(c),
                        selectedColor: const Color(0xFF2563EB),
                        label: Text(
                          c,
                          style: TextStyle(
                            fontSize: 11,
                            color: selectedConds.contains(c) ? Colors.white : const Color(0xFF334155),
                          ),
                        ),
                        onSelected: (val) {
                          setLocal(() {
                            if (val) {
                              selectedConds.add(c);
                            } else if (selectedConds.length > 1) {
                              selectedConds.remove(c);
                            }
                          });
                        },
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                const Text('Испытания для всей серии:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final r in TestRouteType.values)
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        selected: selectedRoutes.contains(r),
                        selectedColor: const Color(0xFFEFF6FF),
                        checkmarkColor: const Color(0xFF2563EB),
                        label: Text(
                          _routeShortTitle(r),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: selectedRoutes.contains(r) ? FontWeight.bold : FontWeight.normal,
                            color: selectedRoutes.contains(r) ? const Color(0xFF1D4ED8) : const Color(0xFF475569),
                          ),
                        ),
                        onSelected: (val) {
                          setLocal(() {
                            if (val) {
                              selectedRoutes.add(r);
                            } else {
                              selectedRoutes.remove(r);
                            }
                          });
                        },
                      ),
                  ],
                ),
                if (selectedRoutes.contains(TestRouteType.press)) ...[
                  const SizedBox(height: 8),
                  const Text('Типы пресса (можно несколько):', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final k in PressTestKind.values)
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          selected: selectedPressKinds.contains(k),
                          selectedColor: const Color(0xFFEFF6FF),
                          checkmarkColor: const Color(0xFF2563EB),
                          label: Text(
                            _pressKindLabel(k),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: selectedPressKinds.contains(k) ? FontWeight.bold : FontWeight.normal,
                              color: selectedPressKinds.contains(k) ? const Color(0xFF1D4ED8) : const Color(0xFF334155),
                            ),
                          ),
                          onSelected: (v) => setLocal(() {
                            if (v) {
                              selectedPressKinds.add(k);
                            } else if (selectedPressKinds.length > 1) {
                              selectedPressKinds.remove(k);
                            }
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text('Для каждого выбранного типа пресса будет создана отдельная серия (по каждому состоянию).', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                ],
              ],
            ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
              onPressed: () {
                final countRaw = countCtrl.text.trim();
                final samplesRaw = samplesCtrl.text.trim();
                final countParsed = int.tryParse(countRaw);
                final samplesParsed = int.tryParse(samplesRaw);
                if (countRaw.isEmpty || countParsed == null || countParsed < 1) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Укажите количество проб')));
                  return;
                }
                if (samplesRaw.isEmpty || samplesParsed == null || samplesParsed < 1) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Укажите число образцов в пробе')));
                  return;
                }
                final count = countParsed.clamp(1, 200);
                final startNo = int.tryParse(startIdxCtrl.text.trim()) ?? 1;
                final perProbe = samplesParsed.clamp(1, 100);
                final prefix = prefixCtrl.text.trim().isNotEmpty ? prefixCtrl.text.trim() : 'Проба';

                _mutateAndAutoSave(() {
                  if (_project.probes.length == 1 &&
                      _project.probes.first.code == 'Проба 1' &&
                      _project.probes.first.routes.isEmpty &&
                      _project.probes.first.samples.every((s) => s.massBeforeG == null && s.loadKn == null)) {
                    _project.probes.clear();
                  }
                  final tsBase = DateTime.now().microsecondsSinceEpoch;
                  final pressKindsToCreate = (selectedRoutes.contains(TestRouteType.press) && selectedPressKinds.isNotEmpty)
                      ? PressTestKind.values.where((k) => selectedPressKinds.contains(k)).toList()
                      : <PressTestKind>[PressTestKind.compression];
                  for (int i = 0; i < count; i++) {
                    final no = startNo + i;
                    for (final cond in ['n', 'w', 'd'].where((c) => selectedConds.contains(c))) {
                      if (selectedRoutes.contains(TestRouteType.press)) {
                        for (int kIdx = 0; kIdx < pressKindsToCreate.length; kIdx++) {
                          final pk = pressKindsToCreate[kIdx];
                          final suffix = String.fromCharCode(97 + kIdx); // a,b,c,d...
                          _project.probes.add(
                            ProbeGroup(
                              id: 'p_${tsBase}_${cond}_${i}_$suffix',
                              code: pressKindsToCreate.length > 1 ? '$prefix $no (${_pressKindLabel(pk)})' : '$prefix $no',
                              condition: cond,
                              plannedCount: perProbe,
                              defaultPressKind: pk,
                              routes: Set<TestRouteType>.from(selectedRoutes),
                            ),
                          );
                        }
                      } else {
                        _project.probes.add(
                          ProbeGroup(
                            id: 'p_${tsBase}_${cond}_${i}_a',
                            code: '$prefix $no',
                            condition: cond,
                            plannedCount: perProbe,
                            defaultPressKind: PressTestKind.compression,
                            routes: Set<TestRouteType>.from(selectedRoutes),
                          ),
                        );
                      }
                    }
                  }
                });
                Navigator.pop(ctx);
              },
              child: const Text('Создать'),
            ),
          ],
        ),
      ),
    );
  }

  String _safePhotoToken(String value) {
    final cleaned = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').replaceAll(RegExp(r'\s+'), '_');
    return cleaned.isEmpty ? 'item' : cleaned;
  }

  Future<Directory> _ensurePhotosDir() async {
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    Directory dir;
    if (!isDesktop) {
      // Android: видимая папка (Документы) чтобы фото можно было открыть из проводника/галереи.
      final visible = Directory('/storage/emulated/0/Documents/RockArea/Photos/${_safePhotoToken(_project.displayBatchName)}');
      try {
        if (!await visible.exists()) await visible.create(recursive: true);
        dir = visible;
      } catch (_) {
        final base = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
        dir = Directory('${base.path}${(kIsWeb ? '/' : Platform.pathSeparator)}RockArea${(kIsWeb ? '/' : Platform.pathSeparator)}Photos${(kIsWeb ? '/' : Platform.pathSeparator)}${_safePhotoToken(_project.displayBatchName)}');
        if (!await dir.exists()) await dir.create(recursive: true);
      }
    } else {
      final base = await getApplicationDocumentsDirectory();
      dir = Directory('${base.path}${(kIsWeb ? '/' : Platform.pathSeparator)}RockArea${(kIsWeb ? '/' : Platform.pathSeparator)}Photos${(kIsWeb ? '/' : Platform.pathSeparator)}${_safePhotoToken(_project.displayBatchName)}');
      if (!await dir.exists()) await dir.create(recursive: true);
    }
    return dir;
  }

  String _probePhotoCode(ProbeGroup probe) {
    final base = probe.code.trim().isNotEmpty ? probe.code.trim() : 'probe_${probe.id}';
    return base;
  }

  String _samplePhotoCode(ProbeGroup probe, RoutedSample s) {
    final probeCode = probe.code.trim().isNotEmpty ? probe.code.trim() : 'probe';
    final no = s.sampleNo.trim().isNotEmpty ? s.sampleNo.trim() : '1';
    return '$probeCode-$no';
  }

  Future<String?> _captureAndStorePhoto(String code) async {
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    String? pickedPath;
    if (isDesktop) {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        dialogTitle: 'Выберите фото образца',
      );
      if (picked == null || picked.files.isEmpty) return null;
      pickedPath = picked.files.single.path;
    } else {
      final picker = ImagePicker();
      final source = await showModalBottomSheet<ImageSource>(
        context: context,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Фото: $code', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 10),
                ListTile(
                  leading: const Icon(Icons.camera_alt_outlined, color: Color(0xFF2563EB)),
                  title: const Text('Сделать фото камерой'),
                  onTap: () => Navigator.pop(ctx, ImageSource.camera),
                ),
                ListTile(
                  leading: const Icon(Icons.photo_library_outlined, color: Color(0xFFF97316)),
                  title: const Text('Выбрать из галереи'),
                  onTap: () => Navigator.pop(ctx, ImageSource.gallery),
                ),
              ],
            ),
          ),
        ),
      );
      if (source == null || !mounted) return null;
      final XFile? file = await picker.pickImage(source: source, maxWidth: 2400, maxHeight: 2400, imageQuality: 95);
      if (file == null || !mounted) return null;
      pickedPath = file.path;
    }
    if (pickedPath == null || !mounted) return null;
    final dir = await _ensurePhotosDir();
    final ext = pickedPath.toLowerCase().endsWith('.png') ? '.png' : '.jpg';
    final target = File('${dir.path}${(kIsWeb ? '/' : Platform.pathSeparator)}${_safePhotoToken(code)}$ext');
    final saved = await File(pickedPath).copy(target.path);
    return saved.path;
  }

  Future<void> _captureProbePhoto(ProbeGroup probe) async {
    final code = _probePhotoCode(probe);
    final path = await _captureAndStorePhoto(code);
    if (path == null) return;
    _mutateAndAutoSave(() {
      probe.photoPath = path;
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Фото пробы сохранено: $code')));
  }

  Future<void> _captureSamplePhoto(ProbeGroup probe, RoutedSample s) async {
    final code = _samplePhotoCode(probe, s);
    final path = await _captureAndStorePhoto(code);
    if (path == null) return;
    _mutateAndAutoSave(() {
      s.photoPath = path;
      s.touchTimestamp();
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Фото образца сохранено: $code')));
  }

  Future<void> _showPhoto(String path, String title) async {
    if (!await File(path).exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: const Color(0xFFDC2626), content: Text('Фото не найдено:\n$path')));
      return;
    }
    if (!mounted) return;
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
                child: Row(children: [Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold))), IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close))]),
              ),
              Flexible(child: InteractiveViewer(child: Image.file(File(path)))),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
                child: SelectableText(path, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => isDesktop ? BatchRoutingStorage._openExportLocation(path) : Share.shareXFiles([XFile(path)], text: title),
                      icon: Icon(isDesktop ? Icons.folder_open_outlined : Icons.share_outlined, size: 16),
                      label: Text(isDesktop ? 'Открыть папку' : 'Поделиться / открыть'),
                    ),
                  ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportPhotos() async {
    final photos = await BatchRoutingStorage.collectProjectPhotoFiles(_project);
    if (photos.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('В партии нет сохранённых фото.')));
      return;
    }
    final isDesktop =
        !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    if (isDesktop) {
      final dir = await _ensurePhotosDir();
      final operatorName = await DeviceOperatorService.getOperatorName();
      final safeName =
          BatchRoutingStorage._safeExportFolder(_project.displayBatchName);
      final csvStr =
          BatchRoutingStorage._buildCsvForProjects([_project], operatorName);
      final csvBytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(csvStr)];
      await File('${dir.path}${Platform.pathSeparator}Сводка_$safeName.csv')
          .writeAsBytes(csvBytes, flush: true);
      final jsonStr = const JsonEncoder.withIndent('  ').convert(
          {'deviceOperator': operatorName, 'project': _project.toJson()});
      await File('${dir.path}${Platform.pathSeparator}Партия_$safeName.json')
          .writeAsString(jsonStr, flush: true);
      await File('${dir.path}${Platform.pathSeparator}Партия_$safeName.xml')
          .writeAsString(
              BatchRoutingStorage.projectsToXml([_project],
                  operatorName: operatorName),
              flush: true);
      final bundle = await BatchRoutingStorage.buildProjectBundleBytes(
          [_project],
          operatorName: operatorName);
      await File('${dir.path}${Platform.pathSeparator}Партия_$safeName.zip')
          .writeAsBytes(bundle, flush: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Фото, сводка и ZIP-архив сохранены в папке:\n${dir.path}')));
      await BatchRoutingStorage._openExportLocation(dir.path);
      return;
    }
    if (!mounted) return;
    await BatchRoutingStorage.exportProjectsBundle(
      context: context,
      projects: [_project],
      shareImmediately: true,
    );
  }

  Future<void> _pickPhotoAreasForProbe(ProbeGroup probe) async {
    final picker = ImagePicker();
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    final ImageSource? source;
    if (isDesktop) {
      source = ImageSource.gallery;
    } else {
      source = await showModalBottomSheet<ImageSource>(
        context: context,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
        builder: (ctx) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Площадь эскизов по фото "${probe.code.isNotEmpty ? probe.code : "проба"}"',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined, color: Color(0xFF2563EB)),
                title: const Text('Сделать фото А4'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined, color: Color(0xFFF97316)),
                title: const Text('Выбрать фото из галереи'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
    }
    if (source == null || !mounted) return;
    final XFile? file = await picker.pickImage(source: source, maxWidth: 2400, maxHeight: 2400, imageQuality: 95);
    if (file == null || !mounted) return;

    final res = await Navigator.push<List<dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => VectorPolygonEditor(imagePath: file.path, returnSamplesMode: true),
      ),
    );

    if (res != null && res.isNotEmpty && mounted) {
      _mutateAndAutoSave(() {
        if (probe.samples.length < res.length) {
          probe.syncSampleCount(res.length);
        }
        for (int i = 0; i < res.length && i < probe.samples.length; i++) {
          final dynamic item = res[i];
          final double? areaVal = (item.areaCm2 as num?)?.toDouble();
          if (areaVal != null) {
            probe.samples[i].splitAreaCm2 = areaVal;
            probe.samples[i].touchTimestamp();
          }
        }
      });
    }
  }

  Future<void> _saveWithFeedback() async {
    if (!AuthService.instance.canEditData) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Роль «Наблюдатель»: изменение и сохранение партий недоступны')),
        );
      }
      return;
    }
    await _autoSaveSilently();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Color(0xFF059669), content: Text('Партия сохранена автоматически!')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _project.title = _titleCtrl.text.trim();
    final bool readOnly = !AuthService.instance.canEditData;

    return Stack(
      children: [
        PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final shouldLeave = await _confirmExit();
        if (shouldLeave && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () async {
              final shouldLeave = await _confirmExit();
              if (shouldLeave && context.mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
          title: Text(_project.displayBatchName),
          actions: [
            IconButton(
              icon: Icon(
                _headerCollapsed ? Icons.unfold_more : Icons.unfold_less,
                color: const Color(0xFF475569),
              ),
              tooltip: _headerCollapsed ? 'Развернуть шапку' : 'Свернуть шапку',
              onPressed: () => setState(() => _headerCollapsed = !_headerCollapsed),
            ),
            if (!kIsWeb && !Platform.isWindows && !Platform.isLinux && !Platform.isMacOS)
              IconButton(
                icon: const Icon(Icons.photo_library_outlined, color: Color(0xFF7C3AED)),
                tooltip: 'Фото + сводка (ZIP)',
                onPressed: _exportPhotos,
              ),
            IconButton(
              icon: const Icon(Icons.file_download_outlined, color: Color(0xFF2563EB)),
              tooltip: 'Экспорт',
              onPressed: () async {
                await _autoSaveSilently();
                if (!context.mounted) return;
                await _openExportDialog();
              },
            ),
            IconButton(
              icon: const Icon(Icons.save_outlined, color: Color(0xFF2563EB)),
              tooltip: 'Сохранить сейчас',
              onPressed: _saveWithFeedback,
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
              Tab(text: '1. Пробы и маршрут'),
              Tab(text: '2. Взвешивание (W)'),
              Tab(text: '3. Обмер (d, h)'),
              Tab(text: '4. Плотность (вода)'),
              Tab(text: '5. Испытания'),
              Tab(text: '6. Сводная'),
            ],
          ),
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 1100;
            final maxWidth = wide ? 1500.0 : 980.0;
            final hPad = wide ? 12.0 : 0.0;
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: hPad),
                  child: Column(
                    children: [
                      if (!_headerCollapsed) ...[
                        Container(
                          color: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: _titleCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Название партии',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  ),
                                  onChanged: (_) {
                                    setState(() {});
                                    _autoSaveSilently();
                                  },
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                flex: 2,
                                child: DropdownButtonFormField<String>(
                                  value: _project.lithotypeId,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Литотип',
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
                                  onChanged: (v) {
                                    if (v != null) {
                                      _mutateAndAutoSave(() => _project.lithotypeId = v);
                                    }
                                  },
                                ),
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
                            _buildProbesAndRoutingTab(),
                            _buildMoistureTab(),
                            _buildDimensionsTab(),
                            _buildWaterDensityTab(),
                            _buildTestsTab(),
                            _buildSummaryTab(),
                          ],
                        ),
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
        if (readOnly)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Material(
              color: const Color(0xFFFFF7ED),
              elevation: 6,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: const [
                      Icon(Icons.lock_outline, size: 16, color: Color(0xFFB45309)),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Режим просмотра: роль «Наблюдатель» не позволяет изменять партии',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildProbesAndRoutingTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 28),
      children: [
        for (int i = 0; i < _project.probes.length; i++) ...[
          _buildProbeCard(i),
          if (i < _project.probes.length - 1) _buildInsertProbeRow(i + 1),
        ],
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _addProbe,
                icon: const Icon(Icons.add_circle_outline, size: 17),
                label: const Text('Добавить пробу', style: TextStyle(fontSize: 12)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                ),
                onPressed: _openBatchGeneratorDialog,
                icon: const Icon(Icons.copy_all, size: 17),
                label: const Text('Серия проб', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Светлый «плюсик» между пробами для вставки новой пробы в нужное место.
  Widget _buildInsertProbeRow(int atIndex) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          const Expanded(child: Divider(color: Color(0xFFE2E8F0), height: 1)),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _insertProbeAt(atIndex),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: const [
                  Icon(Icons.add, size: 14, color: Color(0xFF94A3B8)),
                  SizedBox(width: 2),
                  Text('Проба', style: TextStyle(fontSize: 10, color: Color(0xFF94A3B8), fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          const Expanded(child: Divider(color: Color(0xFFE2E8F0), height: 1)),
        ],
      ),
    );
  }

  Widget _buildProbeCard(int index) {
    final probe = _project.probes[index];
    final expanded = _expandedProbes.contains(probe.id);
    final numberText = TestCipher.probeNumber(probe.code);
    final routesSummary = probe.routes.isEmpty
        ? 'Испытания не выбраны'
        : probe.routes.map(_routeShortTitle).join(' • ');
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 20,
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF2563EB)),
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 9),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                          borderRadius: const BorderRadius.horizontal(left: Radius.circular(4)),
                        ),
                        child: const Text(
                          'Проба',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                        ),
                      ),
                      Expanded(
                        child: TextFormField(
                          key: ValueKey('probe_code_${probe.id}'),
                          initialValue: numberText,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: const InputDecoration(
                            hintText: '№',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.horizontal(right: Radius.circular(4)),
                            ),
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 8),
                          ),
                          onChanged: (v) {
                            final n = v.trim();
                            probe.code = n.isEmpty ? '' : 'Проба $n';
                            _autoSaveSilently();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                _condMiniSelector(probe),
                const SizedBox(width: 4),
                SizedBox(
                  width: 50,
                  child: TextFormField(
                    key: ValueKey('probe_cnt_${probe.id}'),
                    initialValue: probe.plannedCount.toString(),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Обр.',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v.trim());
                      if (n != null && n > 0) {
                        _mutateAndAutoSave(() => probe.syncSampleCount(n));
                      }
                    },
                  ),
                ),
                InkWell(
                  onTap: () => _duplicateProbe(index),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.control_point_duplicate, size: 18, color: Color(0xFF2563EB)),
                  ),
                ),
                if (_project.probes.length > 1)
                  InkWell(
                    onTap: () => _mutateAndAutoSave(() => _project.probes.removeAt(index)),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 2),
                      child: Icon(Icons.close, size: 17, color: Color(0xFF94A3B8)),
                    ),
                  ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 2, top: 4),
                    child: Text(
                      routesSummary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.25,
                        color: probe.routes.isEmpty ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                      ),
                    ),
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => setState(() {
                    if (expanded) {
                      _expandedProbes.remove(probe.id);
                    } else {
                      _expandedProbes.add(probe.id);
                    }
                  }),
                  icon: Icon(expanded ? Icons.expand_less : Icons.expand_more, size: 16, color: const Color(0xFF2563EB)),
                  label: Text(
                    expanded ? 'Свернуть' : 'Детали',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (expanded) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _probeMetaTextField(
                    key: ValueKey('probe_obj_${probe.id}'),
                    label: 'Объект',
                    hint: 'Объект-1',
                    width: 96,
                    initialValue: probe.objectName,
                    onChanged: (v) {
                      probe.objectName = v.trim();
                      _autoSaveSilently();
                    },
                  ),
                  _probeMetaTextField(
                    key: ValueKey('probe_well_${probe.id}'),
                    label: '№ скважины',
                    hint: 'СКВ-1',
                    width: 104,
                    initialValue: probe.wellNo,
                    onChanged: (v) {
                      probe.wellNo = v.trim();
                      _autoSaveSilently();
                    },
                  ),
                  _probeMetaNumField(
                    key: ValueKey('probe_int_from_${probe.id}'),
                    label: 'Интервал от',
                    hint: '0,00',
                    width: 92,
                    initialValue: probe.intervalFrom,
                    onChanged: (v) => _mutateAndAutoSave(() => probe.intervalFrom = v),
                  ),
                  _probeMetaNumField(
                    key: ValueKey('probe_int_to_${probe.id}'),
                    label: 'Интервал до',
                    hint: '0,00',
                    width: 92,
                    initialValue: probe.intervalTo,
                    onChanged: (v) => _mutateAndAutoSave(() => probe.intervalTo = v),
                  ),
                  _probeMetaTextField(
                    key: ValueKey('probe_series_${probe.id}'),
                    label: 'Код серии',
                    hint: 'авто',
                    width: 84,
                    initialValue: probe.seriesCode,
                    onChanged: (v) {
                      probe.seriesCode = v.trim();
                      _autoSaveSilently();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _routeChip(probe, TestRouteType.moisture, 'Взвешивание (W)'),
                  _routeChip(probe, TestRouteType.dimensions, 'Обмер (d, h)'),
                  _routeChip(probe, TestRouteType.waterDensity, 'Плотность (вода)'),
                  _routeChip(probe, TestRouteType.press, 'Пресс'),
                  _routeChip(probe, TestRouteType.ultrasonic, 'Ультразвук'),
                  _routeChip(probe, TestRouteType.protodyakonov, 'Протодьяконов'),
                  _routeChip(probe, TestRouteType.shearCompression, 'Срез+сжатие'),
                  _routeChip(probe, TestRouteType.triaxialCompression, 'Трёхосное'),
                  _routeChip(probe, TestRouteType.shearAlong, 'Сдвиг (распил/трещина)'),
                  _routeChip(probe, TestRouteType.deformation, 'Деформации (E, E0, ν, μ)'),
                ],
              ),
              if (probe.routes.contains(TestRouteType.press)) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Метод пресса:', style: TextStyle(fontSize: 11, color: Color(0xFF475569))),
                    _pressKindChip(probe, PressTestKind.compression, 'Сжатие Rc', const Color(0xFF2563EB)),
                    _pressKindChip(probe, PressTestKind.tension, 'Растяжение σр', const Color(0xFF059669)),
                    _pressKindChip(probe, PressTestKind.brazilian, 'Бразильский', const Color(0xFF0D9488)),
                    _pressKindChip(probe, PressTestKind.spheres, 'Сфер. инд.', const Color(0xFFF97316)),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _probeMetaTextField({
    required Key key,
    required String label,
    required String hint,
    required double width,
    required String initialValue,
    required ValueChanged<String> onChanged,
  }) {
    return SizedBox(
      width: width,
      child: TextFormField(
        key: key,
        initialValue: initialValue,
        style: const TextStyle(fontSize: 11.5),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          labelStyle: const TextStyle(fontSize: 11),
        ),
        onChanged: onChanged,
      ),
    );
  }

  Widget _probeMetaNumField({
    required Key key,
    required String label,
    required String hint,
    required double width,
    required double? initialValue,
    required ValueChanged<double?> onChanged,
  }) {
    return SizedBox(
      width: width,
      child: TextFormField(
        key: key,
        initialValue: initialValue != null
            ? initialValue.toStringAsFixed(2).replaceAll('.', ',')
            : '',
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: const TextStyle(fontSize: 11.5),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          labelStyle: const TextStyle(fontSize: 11),
        ),
        onChanged: (v) {
          final cleaned = v.trim().replaceAll(',', '.');
          onChanged(cleaned.isEmpty ? null : double.tryParse(cleaned));
        },
      ),
    );
  }

  Widget _condMiniSelector(ProbeGroup probe) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFCBD5E1)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final c in ['n', 'w', 'd'])
            InkWell(
              onTap: () => _mutateAndAutoSave(() => probe.applyConditionToAll(c)),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
                decoration: BoxDecoration(
                  color: probe.condition == c ? const Color(0xFF2563EB) : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  c,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: probe.condition == c ? Colors.white : const Color(0xFF475569),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pressKindChip(ProbeGroup probe, PressTestKind kind, String label, Color activeColor) {
    final selected = probe.defaultPressKind == kind;
    return ChoiceChip(
      visualDensity: VisualDensity.compact,
      selected: selected,
      selectedColor: activeColor,
      label: Text(
        label,
        style: TextStyle(fontSize: 11, color: selected ? Colors.white : const Color(0xFF334155)),
      ),
      onSelected: (_) => _mutateAndAutoSave(() => probe.applyPressKindToAll(kind)),
    );
  }

  Widget _routeChip(ProbeGroup probe, TestRouteType type, String label) {
    final active = probe.routes.contains(type);
    return FilterChip(
      visualDensity: VisualDensity.compact,
      selected: active,
      selectedColor: const Color(0xFFEFF6FF),
      checkmarkColor: const Color(0xFF2563EB),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: active ? FontWeight.bold : FontWeight.normal,
          color: active ? const Color(0xFF1D4ED8) : const Color(0xFF475569),
        ),
      ),
      onSelected: (val) {
        _mutateAndAutoSave(() {
          if (val) {
            probe.routes.add(type);
          } else {
            probe.routes.remove(type);
          }
        });
      },
    );
  }

  Widget _buildMoistureTab() {
    final relevantProbes = _project.probes.where((p) => p.routes.contains(TestRouteType.moisture)).toList();

    if (relevantProbes.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'На 1-й вкладке ни одна проба не отмечена на «Взвешивание (W)».',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 28),
      children: [
        for (final probe in relevantProbes) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              '${probe.code.isNotEmpty ? probe.code : "Проба"} [${probe.condition}] (${probe.samples.length} обр.)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
            ),
          ),
          _responsiveRows([for (int i = 0; i < probe.samples.length; i++) _buildMoistureSampleCard(probe, i)]),
        ],
      ],
    );
  }

  Widget _buildMoistureSampleCard(ProbeGroup probe, int idx) {
    final s = probe.samples[idx];
    final w = s.moisturePercent;

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              child: Text(
                'Обр. ${s.sampleNo}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF2563EB)),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('m до, г', s.massBeforeG, (v) {
                _mutateAndAutoSave(() {
                  s.massBeforeG = v;
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('m после, г', s.massAfterG, (v) {
                _mutateAndAutoSave(() {
                  s.massAfterG = v;
                  if (!s.sampleMassManual) {
                    s.sampleMassG = v;
                  }
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 64,
              child: Text(
                w != null ? 'W=${w.toStringAsFixed(1)}%' : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDimensionsTab() {
    final relevantProbes = _project.probes.where((p) => p.routes.contains(TestRouteType.dimensions)).toList();

    if (relevantProbes.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'На 1-й вкладке ни одна проба не отмечена на «Обмер (d, h)».',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 28),
      children: [
        for (final probe in relevantProbes) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              '${probe.code.isNotEmpty ? probe.code : "Проба"} [${probe.condition}] (${probe.samples.length} обр.)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
            ),
          ),
          _responsiveRows([for (int i = 0; i < probe.samples.length; i++) _buildDimensionsCard(probe, i)]),
        ],
      ],
    );
  }

  Widget _buildDimensionsCard(ProbeGroup probe, int idx) {
    final s = probe.samples[idx];
    final rhoGeom = s.geomDensityGcm3;

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              child: Text(
                'Обр. ${s.sampleNo}',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF2563EB)),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('d, мм', s.diameterMm, (v) {
                _mutateAndAutoSave(() {
                  s.diameterMm = v;
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('h, мм', s.heightMm, (v) {
                _mutateAndAutoSave(() {
                  s.heightMm = v;
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 68,
              child: Text(
                rhoGeom != null ? 'ρ=${rhoGeom.toStringAsFixed(2)}' : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWaterDensityTab() {
    final relevantProbes = _project.probes.where((p) => p.routes.contains(TestRouteType.waterDensity)).toList();

    if (relevantProbes.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'На 1-й вкладке ни одна проба не отмечена на «Плотность (вода)».',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 28),
      children: [
        for (final probe in relevantProbes) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              '${probe.code.isNotEmpty ? probe.code : "Проба"} [${probe.condition}] (${probe.samples.length} обр.)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
            ),
          ),
          _responsiveRows([for (int i = 0; i < probe.samples.length; i++) _buildWaterDensityCard(probe, i)]),
        ],
      ],
    );
  }

  Widget _buildWaterDensityCard(ProbeGroup probe, int idx) {
    final s = probe.samples[idx];
    final rhoWater = s.waterDensityCalcGcm3;

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Row(
              children: [
                Text(
                  'Обр. ${s.sampleNo}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF2563EB)),
                ),
                const Spacer(),
                if (rhoWater != null)
                  Text(
                    'ρ в воде = ${rhoWater.toStringAsFixed(3)} г/см³',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF2563EB)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: ValueKey('m_sample_${probe.id}_${s.sampleNo}'),
                    initialValue: s.sampleMassG != null ? s.sampleMassG.toString() : '',
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'm обр., г',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                    ),
                    onChanged: (v) {
                      _mutateAndAutoSave(() {
                        s.sampleMassManual = true;
                        s.sampleMassG = double.tryParse(v.trim().replaceAll(',', '.'));
                        s.touchTimestamp();
                      });
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _smallDoubleField('m в воде, г', s.inWaterMassG, (v) {
                    _mutateAndAutoSave(() {
                      s.inWaterMassG = v;
                      s.touchTimestamp();
                    });
                  }),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _smallDoubleField('ρ воды', s.waterDensityGcm3, (v) {
                    _mutateAndAutoSave(() {
                      s.waterDensityGcm3 = v ?? 1.0;
                      s.touchTimestamp();
                    });
                  }),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTestsTab() {
    final pressProbes = _project.probesWithRoute(TestRouteType.press);
    final usProbes = _project.probesWithRoute(TestRouteType.ultrasonic);
    final protoProbes = _project.probesWithRoute(TestRouteType.protodyakonov);
    final shearProbes = _project.probesWithRoute(TestRouteType.shearCompression);
    final triaxialProbes = _project.probesWithRoute(TestRouteType.triaxialCompression);
    final shearAlongProbes = _project.probesWithRoute(TestRouteType.shearAlong);
    final deformationProbes = _project.probesWithRoute(TestRouteType.deformation);

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 28),
      children: [
        if (pressProbes.isNotEmpty) ...[
          const Text('ПРЕСС (СЖАТИЕ / РАСТЯЖЕНИЕ / БРАЗИЛЬСКИЙ / СФЕР. ИНД.)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
          const SizedBox(height: 4),
          for (final probe in pressProbes) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${probe.code.isNotEmpty ? probe.code : "Проба"} [${probe.condition}]',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                ),
                _photoIconButton(
                  hasPhoto: probe.photoPath != null && probe.photoPath!.isNotEmpty,
                  onTake: () => _captureProbePhoto(probe),
                  onView: () => _showPhoto(probe.photoPath!, _probePhotoCode(probe)),
                ),
                const SizedBox(width: 4),
                TextButton.icon(
                  onPressed: () => _pickPhotoAreasForProbe(probe),
                  icon: const Icon(Icons.crop_free, size: 15),
                  label: const Text('Площадь по фото', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
            _responsiveRows([for (final s in probe.samples) _buildPressRow(probe, s)]),
            const SizedBox(height: 6),
          ],
        ],
        if (usProbes.isNotEmpty) ...[
          const Text('УЛЬТРАЗВУК (tp, ts, мкс)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669))),
          const SizedBox(height: 4),
          _responsiveRows([
            for (final probe in usProbes)
              for (final s in probe.samples) _buildUsRow(probe, s),
          ]),
          const SizedBox(height: 10),
        ],
        if (protoProbes.isNotEmpty) ...[
          const Text('ПРОТОДЬЯКОНОВ (ВЫСОТА l И УДАРЫ n)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFEA580C))),
          const SizedBox(height: 4),
          _responsiveRows([
            for (final probe in protoProbes)
              for (final s in probe.samples) _buildProtoRow(probe, s),
          ]),

          const SizedBox(height: 10),
        ],
        if (shearProbes.isNotEmpty) ...[
          const Text('Срез со сжатием (угол, кН) / ГОСТ 21153.5-88', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF7C3AED))),
          const SizedBox(height: 4),
          _responsiveRows([
            for (final probe in shearProbes)
              for (final s in probe.samples) _buildShearRow(probe, s),
          ]),
          const SizedBox(height: 10),
        ],
        if (triaxialProbes.isNotEmpty) ...[
          const Text('Трёхосное сжатие (боковая/вертикальная, кН) / ГОСТ 21153.3-85', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F766E))),
          const SizedBox(height: 4),
          _responsiveRows([
            for (final probe in triaxialProbes)
              for (final s in probe.samples) _buildTriaxialRow(probe, s),
          ]),
          const SizedBox(height: 10),
        ],
        if (shearAlongProbes.isNotEmpty) ...[
          const Text('СДВИГ ПО РАСПИЛУ / ПО ТРЕЩИНЕ (ГОСТ 21153.5-88)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFB45309))),
          const SizedBox(height: 4),
          _responsiveRows([
            for (final probe in shearAlongProbes)
              for (final s in probe.samples) _buildShearAlongRow(probe, s),
          ]),
          const SizedBox(height: 10),
        ],
        if (deformationProbes.isNotEmpty) ...[
          const Text('ДЕФОРМАЦИОННЫЕ ХАРАКТЕРИСТИКИ (E, E0, ν)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0E7490))),
          const SizedBox(height: 4),
          _responsiveRows([
            for (final probe in deformationProbes)
              for (final s in probe.samples) _buildDeformationRow(probe, s),
          ]),
        ],
        if (pressProbes.isEmpty && usProbes.isEmpty && protoProbes.isEmpty && shearProbes.isEmpty && triaxialProbes.isEmpty && shearAlongProbes.isEmpty && deformationProbes.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Выберите испытания для проб на 1-й вкладке «Пробы и маршрут».',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
            ),
          ),
      ],
    );
  }

  Widget _responsiveRows(List<Widget> children, {double minItemWidth = 560}) {
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, c) {
        final twoCols = c.maxWidth >= (minItemWidth * 2);
        if (!twoCols) return Column(children: children);
        final rows = <Widget>[];
        for (int i = 0; i < children.length; i += 2) {
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: children[i]),
                const SizedBox(width: 8),
                Expanded(child: i + 1 < children.length ? children[i + 1] : const SizedBox.shrink()),
              ],
            ),
          );
        }
        return Column(children: rows);
      },
    );
  }

  Widget _buildPressRow(ProbeGroup probe, RoutedSample s) {
    final strength = s.pressStrengthMpa;
    final isBrazilian = s.pressKind == PressTestKind.brazilian;
    final isSpheres = s.pressKind == PressTestKind.spheres;
    final strengthLabel = isBrazilian ? 'Rt' : (isSpheres ? 'Предел' : 'Rc');

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            _rowLabel(probe, s, _sampleCipher(probe, s, TestRouteType.press)),
            _photoIconButton(
              hasPhoto: s.photoPath != null && s.photoPath!.isNotEmpty,
              onTake: () => _captureSamplePhoto(probe, s),
              onView: () => _showPhoto(s.photoPath!, _samplePhotoCode(probe, s)),
            ),
            const SizedBox(width: 4),
            if (isSpheres) ...[
              Expanded(
                child: TextFormField(
                  key: ValueKey('press_split_${probe.id}_${s.sampleNo}'),
                  initialValue: s.splitAreaCm2 != null ? s.splitAreaCm2.toString() : '',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Площадь, см2',
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  ),
                  onChanged: (v) {
                    _mutateAndAutoSave(() {
                      s.splitAreaCm2 = double.tryParse(v.trim().replaceAll(',', '.'));
                      s.touchTimestamp();
                    });
                  },
                ),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: TextFormField(
                key: ValueKey('press_load_${probe.id}_${s.sampleNo}'),
                initialValue: s.loadKn != null ? s.loadKn.toString() : '',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: isSpheres ? 'Нагрузка, кН' : 'P, кН',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                ),
                onChanged: (v) {
                  _mutateAndAutoSave(() {
                    s.loadKn = double.tryParse(v.trim().replaceAll(',', '.'));
                    s.touchTimestamp();
                  });
                },
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 82,
              child: Text(
                strength != null ? '$strengthLabel ${strength.toStringAsFixed(1)}' : '$strengthLabel —',
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: isBrazilian ? const Color(0xFFB45309) : const Color(0xFF059669)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildShearRow(ProbeGroup probe, RoutedSample s) {
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            _rowLabel(probe, s, _sampleCipher(probe, s, TestRouteType.shearCompression)),
            _photoIconButton(
              hasPhoto: s.photoPath != null && s.photoPath!.isNotEmpty,
              onTake: () => _captureSamplePhoto(probe, s),
              onView: () => _showPhoto(s.photoPath!, _samplePhotoCode(probe, s)),
            ),
            const SizedBox(width: 4),
            Expanded(child: _smallDoubleField('\u0423\u0433\u043e\u043b, \u0433\u0440\u0430\u0434', s.shearAngleDeg, (v) { _mutateAndAutoSave(() { s.shearAngleDeg = v; s.touchTimestamp(); }); })),
            const SizedBox(width: 6),
            Expanded(child: _smallDoubleField('Нагрузка, кН', s.shearLoadKn, (v) { _mutateAndAutoSave(() { s.shearLoadKn = v; s.touchTimestamp(); }); })),
          ],
        ),
      ),
    );
  }

  Widget _buildTriaxialRow(ProbeGroup probe, RoutedSample s) {
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            _rowLabel(probe, s, _sampleCipher(probe, s, TestRouteType.triaxialCompression)),
            _photoIconButton(
              hasPhoto: s.photoPath != null && s.photoPath!.isNotEmpty,
              onTake: () => _captureSamplePhoto(probe, s),
              onView: () => _showPhoto(s.photoPath!, _samplePhotoCode(probe, s)),
            ),
            const SizedBox(width: 4),
            Expanded(child: _smallDoubleField('\u0411\u043e\u043a\u043e\u0432\u0430\u044f, \u043a\u041d', s.triaxialLateralLoadKn, (v) { _mutateAndAutoSave(() { s.triaxialLateralLoadKn = v; s.touchTimestamp(); }); })),
            const SizedBox(width: 6),
            Expanded(child: _smallDoubleField('Вертикальная, кН', s.triaxialVerticalLoadKn, (v) { _mutateAndAutoSave(() { s.triaxialVerticalLoadKn = v; s.touchTimestamp(); }); })),
          ],
        ),
      ),
    );
  }

  Widget _rowLabel(ProbeGroup probe, RoutedSample s, String cipher) {
    return SizedBox(
      width: 96,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${probe.code.isNotEmpty ? probe.code : "-"} #${s.sampleNo}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
          ),
          Text(
            cipher,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 8.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _buildShearAlongRow(ProbeGroup probe, RoutedSample s) {
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            _rowLabel(probe, s, _sampleCipher(probe, s, TestRouteType.shearAlong)),
            _photoIconButton(
              hasPhoto: s.photoPath != null && s.photoPath!.isNotEmpty,
              onTake: () => _captureSamplePhoto(probe, s),
              onView: () => _showPhoto(s.photoPath!, _samplePhotoCode(probe, s)),
            ),
            const SizedBox(width: 4),
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _mutateAndAutoSave(() {
                s.shearCutKind = s.shearCutKind == 'saw' ? 'fracture' : 'saw';
                s.touchTimestamp();
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                  borderRadius: BorderRadius.circular(6),
                  color: s.shearCutKind == 'saw' ? const Color(0xFFFFF7ED) : const Color(0xFFF1F5F9),
                ),
                child: Text(
                  s.shearCutKind == 'saw' ? 'Распил' : 'Трещина',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('σ норм., кН', s.shearCutNormalLoadKn, (v) {
                _mutateAndAutoSave(() {
                  s.shearCutNormalLoadKn = v;
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('Сдвиг, кН', s.shearCutLoadKn, (v) {
                _mutateAndAutoSave(() {
                  s.shearCutLoadKn = v;
                  s.touchTimestamp();
                });
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeformationRow(ProbeGroup probe, RoutedSample s) {
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _rowLabel(probe, s, _sampleCipher(probe, s, TestRouteType.deformation)),
                const SizedBox(width: 4),
                const Expanded(
                  child: Text(
                    'Показания с пресса (ГОСТ 28985)',
                    style: TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                  ),
                ),
                _photoIconButton(
                  hasPhoto: s.photoPath != null && s.photoPath!.isNotEmpty,
                  onTake: () => _captureSamplePhoto(probe, s),
                  onView: () => _showPhoto(s.photoPath!, _samplePhotoCode(probe, s)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: _smallDoubleField('E, ГПа', s.deformationE, (v) {
                    _mutateAndAutoSave(() {
                      s.deformationE = v;
                      s.touchTimestamp();
                    });
                  }),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _smallDoubleField('E0, ГПа', s.deformationE0, (v) {
                    _mutateAndAutoSave(() {
                      s.deformationE0 = v;
                      s.touchTimestamp();
                    });
                  }),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _smallDoubleField('ν', s.deformationNu, (v) {
                    _mutateAndAutoSave(() {
                      s.deformationNu = v;
                      s.touchTimestamp();
                    });
                  }),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _smallDoubleField('μ', s.deformationMu, (v) {
                    _mutateAndAutoSave(() {
                      s.deformationMu = v;
                      s.touchTimestamp();
                    });
                  }),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUsRow(ProbeGroup probe, RoutedSample s) {
    final vp = s.vpMs;
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                '${probe.code.isNotEmpty ? probe.code : "\u2014"} \u2022 #${s.sampleNo}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
            _photoIconButton(
              hasPhoto: s.photoPath != null && s.photoPath!.isNotEmpty,
              onTake: () => _captureSamplePhoto(probe, s),
              onView: () => _showPhoto(s.photoPath!, _samplePhotoCode(probe, s)),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _smallDoubleField('tp, \u043c\u043a\u0441', s.tpUs, (v) {
                _mutateAndAutoSave(() {
                  s.tpUs = v;
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('ts, мкс', s.tsUs, (v) {
                _mutateAndAutoSave(() {
                  s.tsUs = v;
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 66,
              child: Text(
                vp != null ? '${vp.toStringAsFixed(0)} м/с' : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProtoRow(ProbeGroup probe, RoutedSample s) {
    final ln = s.protoHeightPerDropMm;
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                '${probe.code.isNotEmpty ? probe.code : "\u2014"} \u2022 #${s.sampleNo}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
            _photoIconButton(
              hasPhoto: s.photoPath != null && s.photoPath!.isNotEmpty,
              onTake: () => _captureSamplePhoto(probe, s),
              onView: () => _showPhoto(s.photoPath!, _samplePhotoCode(probe, s)),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _smallDoubleField('l, \u043c\u043c', s.dustHeightMm, (v) {
                _mutateAndAutoSave(() {
                  s.dustHeightMm = v;
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextFormField(
                initialValue: s.dropsN != null ? s.dropsN.toString() : '',
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Ударов n',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                ),
                onChanged: (v) => _mutateAndAutoSave(() {
                  s.dropsN = int.tryParse(v.trim());
                  s.touchTimestamp();
                }),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 64,
              child: Text(
                ln != null ? '${ln.toStringAsFixed(2)}' : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFEA580C)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryTab() {
    final batchLabel = _project.displayBatchName;
    final rowsData = <List<String>>[];
    for (final probe in _project.probes) {
      final probeLabel = probe.code.isNotEmpty ? probe.code : '—';
      for (final s in probe.samples) {
        rowsData.add([
          batchLabel,
          probeLabel,
          s.sampleNo,
          s.condition,
          s.massBeforeG?.toStringAsFixed(2) ?? '—',
          s.massAfterG?.toStringAsFixed(2) ?? '—',
          s.moisturePercent?.toStringAsFixed(2) ?? '—',
          s.diameterMm?.toStringAsFixed(1) ?? '—',
          s.heightMm?.toStringAsFixed(1) ?? '—',
          s.geomDensityGcm3?.toStringAsFixed(2) ?? '—',
          s.sampleMassG?.toStringAsFixed(2) ?? '—',
          s.inWaterMassG?.toStringAsFixed(2) ?? '—',
          s.waterDensityCalcGcm3?.toStringAsFixed(2) ?? '—',
          s.splitAreaCm2?.toStringAsFixed(1) ?? '—',
          s.pressStrengthMpa?.toStringAsFixed(1) ?? '—',
          s.protoHeightPerDropMm?.toStringAsFixed(2) ?? '—',
        ]);
      }
    }

    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          Expanded(
            child: Card(
              color: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SingleChildScrollView(
                  child: DataTable(
                    columnSpacing: 12,
                    headingRowHeight: 34,
                    dataRowMinHeight: 32,
                    dataRowMaxHeight: 36,
                    columns: const [
                      DataColumn(label: Text('Партия', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('Шифр', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('Обр.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('Сост.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('m до', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('m посл.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('W, %', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('d, мм', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('h, мм', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('ρ геом.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('m обр.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('m вода', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('ρ вода', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('S раск.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('Прочн.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('l/n', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                    ],
                    rows: rowsData
                        .map(
                          (cells) => DataRow(
                            cells: cells.map((c) => DataCell(Text(c, style: const TextStyle(fontSize: 11)))).toList(),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
                      onPressed: () async {
                        await _autoSaveSilently();
                        if (context.mounted) {
                          BatchRoutingStorage.exportSummaryCsv(context: context, project: _project);
                        }
                      },
                      icon: const Icon(Icons.table_view, size: 16),
                      label: const Text('В Excel (.csv)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                      onPressed: () async {
                        await _autoSaveSilently();
                        if (context.mounted) {
                          BatchRoutingStorage.exportDesktopJson(context: context, project: _project);
                        }
                      },
                      icon: const Icon(Icons.data_object, size: 16),
                      label: const Text('Пакет ПК (.json)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openExportDialog() async {
    final sections = <BatchExportSection>{...BatchExportSection.values};
    final pressKinds = <PressTestKind>{...PressTestKind.values};
    bool allSections = true;

    String sectionLabel(BatchExportSection sec) {
      switch (sec) {
        case BatchExportSection.moisture: return 'Влажность (W)';
        case BatchExportSection.dimensions: return 'Размеры (d, h)';
        case BatchExportSection.waterDensity: return 'Плотность (гидростат.)';
        case BatchExportSection.press: return 'Пресс / прочность';
        case BatchExportSection.ultrasonic: return 'УЗК';
        case BatchExportSection.protodyakonov: return 'Протодьяконов';
        case BatchExportSection.shearCompression: return 'Срез со сжатием (угол, кН) / ГОСТ 21153.5-88';
        case BatchExportSection.triaxialCompression: return 'Трёхосное сжатие (бок/верт, кН) / ГОСТ 21153.3-85';
      }
    }
    String pressKindLabel(PressTestKind k) {
      switch (k) {
        case PressTestKind.compression: return 'Сжатие Rc';
        case PressTestKind.tension: return 'Растяжение Rt';
        case PressTestKind.brazilian: return 'Бразильский';
        case PressTestKind.spheres: return 'Сфер. инд.';
      }
    }
    String prefixForSelection() {
      if (allSections && sections.length == BatchExportSection.values.length && pressKinds.length == PressTestKind.values.length) {
        return 'Сводка_партии';
      }
      if (sections.length == 1 && sections.first == BatchExportSection.press && pressKinds.length == 1 && pressKinds.first == PressTestKind.tension) {
        return 'Растяжение_партии';
      }
      if (sections.length == 1) {
        final only = sections.first;
        if (only == BatchExportSection.press) return 'Прочность_партии';
        if (only == BatchExportSection.shearCompression) return 'Срез_со_сжатием_партии';
        if (only == BatchExportSection.triaxialCompression) return 'Трехосное_сжатие_партии';
      }
      return 'Выборочная_сводка_партии';
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          void syncAllFlag() {
            allSections = sections.length == BatchExportSection.values.length && pressKinds.length == PressTestKind.values.length;
          }
          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Text('Экспорт сводной', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            content: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.of(ctx).size.height * 0.82),
              child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                CheckboxListTile(
                  dense: true, contentPadding: EdgeInsets.zero, value: allSections,
                  title: const Text('Общая сводная (все модули)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  onChanged: (v) {
                    setLocal(() {
                      allSections = v ?? false;
                      if (allSections) {
                        sections..clear()..addAll(BatchExportSection.values);
                        pressKinds..clear()..addAll(PressTestKind.values);
                      } else {
                        sections.clear();
                        pressKinds.clear();
                      }
                    });
                  },
                ),
                const Divider(height: 10),
                const Text('Модули для выгрузки:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
                ...BatchExportSection.values.map((sec) => CheckboxListTile(
                  dense: true, contentPadding: EdgeInsets.zero, value: sections.contains(sec),
                  title: Text(sectionLabel(sec), style: const TextStyle(fontSize: 12)),
                  onChanged: (v) {
                    setLocal(() {
                      if (v == true) {
                        sections.add(sec);
                        if (sec == BatchExportSection.press && pressKinds.isEmpty) pressKinds.addAll(PressTestKind.values);
                      } else {
                        sections.remove(sec);
                      }
                      syncAllFlag();
                    });
                  },
                )),
                if (sections.contains(BatchExportSection.press)) ...[
                  const SizedBox(height: 6),
                  const Text('Фильтр по пресс-испытаниям:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final k in PressTestKind.values)
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        selected: pressKinds.contains(k),
                        label: Text(pressKindLabel(k), style: const TextStyle(fontSize: 11)),
                        onSelected: (v) { setLocal(() { v ? pressKinds.add(k) : pressKinds.remove(k); syncAllFlag(); }); },
                      ),
                  ]),
                  const SizedBox(height: 4),
                  const Text('Если выбрать не все типы пресса, в выгрузку попадут только строки с отмеченными типами.', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                ],
              ]),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _autoSaveSilently();
                  if (!mounted) return;
                  await BatchRoutingStorage.exportTemplateExcel(context: context, project: _project);
                },
                child: const Text('Excel по шаблонам (ZIP)'),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _autoSaveSilently();
                  if (!mounted) return;
                  await BatchRoutingStorage.exportProjectsBundle(context: context, projects: [_project]);
                },
                child: const Text('ZIP + фото'),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _autoSaveSilently();
                  if (!mounted) return;
                  await BatchRoutingStorage.exportProjectsXml(context: context, projects: [_project]);
                },
                child: const Text('XML (весь проект)'),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _autoSaveSilently();
                  if (!mounted) return;
                  await BatchRoutingStorage.exportDesktopJson(context: context, project: _project);
                },
                child: const Text('JSON (весь проект)'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
                onPressed: () async {
                  if (sections.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Выберите хотя бы один модуль для выгрузки'))); return; }
                  if (sections.contains(BatchExportSection.press) && pressKinds.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Для модуля \"Пресс\" выберите хотя бы один тип испытания'))); return; }
                  Navigator.pop(ctx);
                  await _autoSaveSilently();
                  if (!mounted) return;
                  await BatchRoutingStorage.exportSummaryCsv(context: context, project: _project, sections: Set<BatchExportSection>.from(sections), pressKinds: Set<PressTestKind>.from(pressKinds), filePrefix: prefixForSelection());
                },
                icon: const Icon(Icons.table_view, size: 16),
                label: const Text('Выгрузить CSV'),
              ),
            ],
          );
        },
      ),
    );
  }

  bool get _photoFeatureEnabled => !kIsWeb; // фото: mobile/desktop (file picker), web отключено

  Widget _photoIconButton({required bool hasPhoto, required VoidCallback onTake, required VoidCallback onView}) {
    if (!_photoFeatureEnabled) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          tooltip: hasPhoto ? 'Переснять фото' : 'Сделать фото',
          onPressed: onTake,
          icon: Icon(hasPhoto ? Icons.photo_camera : Icons.photo_camera_outlined, size: 18, color: hasPhoto ? const Color(0xFF059669) : const Color(0xFF2563EB)),
        ),
        if (hasPhoto)
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            tooltip: 'Открыть фото',
            onPressed: onView,
            icon: const Icon(Icons.image_outlined, size: 18, color: Color(0xFF475569)),
          ),
      ],
    );
  }

  Widget _smallDoubleField(String label, double? initial, ValueChanged<double?> onChanged) {
    return TextFormField(
      initialValue: initial != null ? initial.toString() : '',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
