import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../deformation/lithotype_db.dart';
import '../segmentation/vector_polygon_editor.dart';

enum TestRouteType {
  moisture,
  dimensions,
  waterDensity,
  press,
  ultrasonic,
  protodyakonov,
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
  double? tpUs;
  double? tsUs;
  double? dustHeightMm;
  int? dropsN;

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
    this.tpUs,
    this.tsUs,
    this.dustHeightMm,
    this.dropsN,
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
        'tpUs': tpUs,
        'tsUs': tsUs,
        'dustHeightMm': dustHeightMm,
        'dropsN': dropsN,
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
      tpUs: (json['tpUs'] as num?)?.toDouble(),
      tsUs: (json['tsUs'] as num?)?.toDouble(),
      dustHeightMm: (json['dustHeightMm'] as num?)?.toDouble(),
      dropsN: (json['dropsN'] as num?)?.toInt(),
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

  ProbeGroup({
    required this.id,
    this.code = '',
    this.condition = 'n',
    this.plannedCount = 6,
    this.defaultPressKind = PressTestKind.compression,
    Set<TestRouteType>? routes,
    List<RoutedSample>? samples,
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
      };

  factory ProbeGroup.fromJson(Map<String, dynamic> json) {
    final rawRoutes = (json['routes'] as List<dynamic>?)?.map((e) => e.toString()).toSet() ?? {};
    final parsedRoutes = TestRouteType.values.where((t) => rawRoutes.contains(t.name)).toSet();
    if (rawRoutes.contains('dimensionsDensity')) {
      parsedRoutes.add(TestRouteType.dimensions);
      parsedRoutes.add(TestRouteType.waterDensity);
    }
    final count = (json['plannedCount'] as num?)?.toInt() ?? 6;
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

  BatchRoutingProject({
    required this.id,
    required this.date,
    this.title = '',
    this.lithotypeId = 'unknown_rock',
    List<ProbeGroup>? probes,
  }) : probes = probes ?? [ProbeGroup(id: 'p_1', code: 'Проба 1', plannedCount: 6)];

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

  static Future<void> saveProject(BatchRoutingProject project) async {
    final prefs = await SharedPreferences.getInstance();
    final list = await getProjects();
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

  static Future<void> exportSummaryCsv({
    required BuildContext context,
    required BatchRoutingProject project,
  }) async {
    await saveProject(project);
    if (!context.mounted) return;
    final operatorName = await DeviceOperatorService.ensureOperatorName(context);
    final batchLabel = project.displayBatchName;

    final sb = StringBuffer();
    sb.write('СВОДНАЯ ТАБЛИЦА ПАРТИИ\r\n');
    sb.write(
      'Партия;$batchLabel;'
      'Порода;${project.lithotype.name};'
      'Исполнитель;$operatorName\r\n',
    );
    sb.write('\r\n');
    sb.write(
      'Партия;'
      'Шифр пробы;'
      'Образец;'
      'Сост. (n/w/d);'
      'm до, г;'
      'm после, г;'
      'Влажность W, %;'
      'Диаметр d, мм;'
      'Высота h, мм;'
      'Плотн. геом., г/см3;'
      'm обр., г;'
      'm в воде, г;'
      'Плотн. в воде, г/см3;'
      'Площадь раскола, см2;'
      'Метод пресса;'
      'Нагрузка P, кН;'
      'Прочность / Показатель, МПа;'
      'Vp, м/с;'
      'Протод. l/n, мм/уд.;'
      'Исполнитель;'
      'Дата и время выполнения образца\r\n',
    );

    for (final probe in project.probes) {
      final probeCode = probe.code.isNotEmpty ? probe.code : '—';
      for (final s in probe.samples) {
        sb.write(
          '$batchLabel;'
          '$probeCode;'
          '${s.sampleNo};'
          '${s.condition};'
          '${_fmtNum(s.massBeforeG, 2)};'
          '${_fmtNum(s.massAfterG, 2)};'
          '${_fmtNum(s.moisturePercent, 2)};'
          '${_fmtNum(s.diameterMm, 2)};'
          '${_fmtNum(s.heightMm, 2)};'
          '${_fmtNum(s.geomDensityGcm3, 3)};'
          '${_fmtNum(s.sampleMassG, 2)};'
          '${_fmtNum(s.inWaterMassG, 2)};'
          '${_fmtNum(s.waterDensityCalcGcm3, 3)};'
          '${_fmtNum(s.splitAreaCm2, 2)};'
          '${s.pressKindShortLabel};'
          '${_fmtNum(s.loadKn, 2)};'
          '${_fmtNum(s.pressStrengthMpa, 1)};'
          '${_fmtNum(s.vpMs, 0)};'
          '${_fmtNum(s.protoHeightPerDropMm, 2)};'
          '$operatorName;'
          '${s.recordedAt}\r\n',
        );
      }
    }

    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(sb.toString())];
    final safeTitle = batchLabel.replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_');
    final filename = 'Сводка_партии_$safeTitle.csv';

    File file;
    try {
      final downloadDir = Directory('/storage/emulated/0/Download');
      file = File('${downloadDir.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {
      final dir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      file = File('${dir.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF059669),
          content: Text('Сводная таблица сохранена:\n${file.path}'),
          action: SnackBarAction(
            label: 'Отправить',
            textColor: Colors.white,
            onPressed: () => Share.shareXFiles([XFile(file.path)]),
          ),
        ),
      );
    }
  }

  static Future<void> exportDesktopJson({
    required BuildContext context,
    required BatchRoutingProject project,
  }) async {
    await saveProject(project);
    if (!context.mounted) return;
    final operatorName = await DeviceOperatorService.getOperatorName();
    final payload = {
      'deviceOperator': operatorName,
      'project': project.toJson(),
    };
    final jsonStr = const JsonEncoder.withIndent('  ').convert(payload);
    final bytes = utf8.encode(jsonStr);
    final safeTitle = project.displayBatchName.replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_');
    final filename = 'Партия_ПК_$safeTitle.json';

    File file;
    try {
      final downloadDir = Directory('/storage/emulated/0/Download');
      file = File('${downloadDir.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {
      final dir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      file = File('${dir.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF2563EB),
          content: Text('JSON-пакет для ПК сохранён:\n${file.path}'),
          action: SnackBarAction(
            label: 'Отправить',
            textColor: Colors.white,
            onPressed: () => Share.shareXFiles([XFile(file.path)]),
          ),
        ),
      );
    }
  }
}

class BatchRoutingModuleScreen extends StatefulWidget {
  const BatchRoutingModuleScreen({super.key});

  @override
  State<BatchRoutingModuleScreen> createState() => _BatchRoutingModuleScreenState();
}

class _BatchRoutingModuleScreenState extends State<BatchRoutingModuleScreen> {
  List<BatchRoutingProject> _projects = [];
  bool _loading = true;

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
        _loading = false;
      });
    }
  }

  Future<void> _openEditor([BatchRoutingProject? project]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => BatchRoutingEditorScreen(existingProject: project)),
    );
    _load();
  }

  Future<void> _confirmAndDeleteProject(BatchRoutingProject project) async {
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
        title: const Text('Проработка партии'),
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
                          'Задайте партии и пробы, выберите нужные испытания, дублируйте серии и выгрузите сводную таблицу.',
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
                          label: const Text('Начать проработку', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                  itemCount: _projects.length,
                  itemBuilder: (context, idx) {
                    final p = _projects[idx];
                    final totalSamples = p.probes.fold<int>(0, (acc, pr) => acc + pr.samples.length);
                    return Card(
                      color: Colors.white,
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _openEditor(p),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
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
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFF94A3B8)),
                                    onPressed: () => _confirmAndDeleteProject(p),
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
    _project.title = _titleCtrl.text.trim();
    await BatchRoutingStorage.saveProject(_project);
  }

  void _mutateAndAutoSave(VoidCallback action) {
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

  void _addProbe() {
    _mutateAndAutoSave(() {
      final idx = _project.probes.length + 1;
      _project.probes.add(
        ProbeGroup(
          id: 'p_${DateTime.now().microsecondsSinceEpoch}',
          code: 'Проба $idx',
          plannedCount: 6,
          routes: <TestRouteType>{}, // Испытания не заполняются при регистрации
        ),
      );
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
        return 'Взвешивание (W)';
      case TestRouteType.dimensions:
        return 'Обмер (d, h)';
      case TestRouteType.waterDensity:
        return 'Плотность (вода)';
      case TestRouteType.press:
        return 'Пресс';
      case TestRouteType.ultrasonic:
        return 'Ультразвук';
      case TestRouteType.protodyakonov:
        return 'Протодьяконов';
    }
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
    final countCtrl = TextEditingController(text: '44');
    final startIdxCtrl = TextEditingController(text: '1');
    final samplesCtrl = TextEditingController(text: '6');
    String cond = 'n';
    final selectedRoutes = <TestRouteType>{};
    PressTestKind kind = PressTestKind.compression;
    bool createPairedPress = false;
    PressTestKind pairedKind = PressTestKind.tension;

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
          content: SingleChildScrollView(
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
                        selected: cond == c,
                        selectedColor: const Color(0xFF2563EB),
                        label: Text(c, style: TextStyle(fontSize: 11, color: cond == c ? Colors.white : const Color(0xFF334155))),
                        onSelected: (_) => setLocal(() => cond = c),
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
                  const Text('Метод пресса:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final k in PressTestKind.values)
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          selected: kind == k,
                          selectedColor: const Color(0xFF2563EB),
                          label: Text(
                            _pressKindLabel(k),
                            style: TextStyle(fontSize: 11, color: kind == k ? Colors.white : const Color(0xFF334155)),
                          ),
                          onSelected: (_) => setLocal(() {
                            kind = k;
                            if (pairedKind == kind) {
                              pairedKind = PressTestKind.values.firstWhere((item) => item != kind);
                            }
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: createPairedPress,
                    title: const Text(
                      'Добавить вторую серию на другой метод пресса',
                      style: TextStyle(fontSize: 11),
                    ),
                    onChanged: (v) => setLocal(() => createPairedPress = v ?? false),
                  ),
                  if (createPairedPress)
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final k in PressTestKind.values.where((item) => item != kind))
                          ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            selected: pairedKind == k,
                            selectedColor: const Color(0xFF059669),
                            label: Text(
                              _pressKindLabel(k),
                              style: TextStyle(fontSize: 11, color: pairedKind == k ? Colors.white : const Color(0xFF334155)),
                            ),
                            onSelected: (_) => setLocal(() => pairedKind = k),
                          ),
                      ],
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
              onPressed: () {
                final count = (int.tryParse(countCtrl.text.trim()) ?? 1).clamp(1, 200);
                final startNo = int.tryParse(startIdxCtrl.text.trim()) ?? 1;
                final perProbe = (int.tryParse(samplesCtrl.text.trim()) ?? 6).clamp(1, 100);
                final prefix = prefixCtrl.text.trim().isNotEmpty ? prefixCtrl.text.trim() : 'Проба';

                _mutateAndAutoSave(() {
                  if (_project.probes.length == 1 &&
                      _project.probes.first.code == 'Проба 1' &&
                      _project.probes.first.routes.isEmpty &&
                      _project.probes.first.samples.every((s) => s.massBeforeG == null && s.loadKn == null)) {
                    _project.probes.clear();
                  }
                  final tsBase = DateTime.now().microsecondsSinceEpoch;
                  for (int i = 0; i < count; i++) {
                    final no = startNo + i;
                    _project.probes.add(
                      ProbeGroup(
                        id: 'p_${tsBase}_${i}_a',
                        code: '$prefix $no',
                        condition: cond,
                        plannedCount: perProbe,
                        defaultPressKind: kind,
                        routes: Set<TestRouteType>.from(selectedRoutes),
                      ),
                    );
                    if (selectedRoutes.contains(TestRouteType.press) && createPairedPress) {
                      _project.probes.add(
                        ProbeGroup(
                          id: 'p_${tsBase}_${i}_b',
                          code: '$prefix $no (${_pressKindLabel(pairedKind)})',
                          condition: cond,
                          plannedCount: perProbe,
                          defaultPressKind: pairedKind,
                          routes: Set<TestRouteType>.from(selectedRoutes),
                        ),
                      );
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

  Future<void> _pickPhotoAreasForProbe(ProbeGroup probe) async {
    final picker = ImagePicker();
    final source = await showModalBottomSheet<ImageSource>(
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
              'Площадь раскола по фото для "${probe.code.isNotEmpty ? probe.code : "Проба"}"',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 10),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined, color: Color(0xFF2563EB)),
              title: const Text('Сделать фото на А4'),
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

    return PopScope(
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
            PopupMenuButton<String>(
              icon: const Icon(Icons.file_download_outlined, color: Color(0xFF2563EB)),
              tooltip: 'Выгрузка',
              onSelected: (val) async {
                await _autoSaveSilently();
                if (!context.mounted) return;
                if (val == 'csv') {
                  BatchRoutingStorage.exportSummaryCsv(context: context, project: _project);
                } else if (val == 'json') {
                  BatchRoutingStorage.exportDesktopJson(context: context, project: _project);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'csv', child: Text('Сводная таблица (.csv / Excel)')),
                PopupMenuItem(value: 'json', child: Text('Пакет для ПК (.json)')),
              ],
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
        body: Column(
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
    );
  }

  Widget _buildProbesAndRoutingTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 28),
      children: [
        for (int i = 0; i < _project.probes.length; i++) _buildProbeCard(i),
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

  Widget _buildProbeCard(int index) {
    final probe = _project.probes[index];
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
                  width: 22,
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF2563EB)),
                  ),
                ),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('probe_code_${probe.id}_${probe.code}'),
                    initialValue: probe.code,
                    decoration: const InputDecoration(
                      hintText: 'Шифр пробы',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                    ),
                    onChanged: (v) {
                      probe.code = v.trim();
                      _autoSaveSilently();
                    },
                  ),
                ),
                const SizedBox(width: 4),
                _condMiniSelector(probe),
                const SizedBox(width: 4),
                SizedBox(
                  width: 54,
                  child: TextFormField(
                    key: ValueKey('probe_cnt_${probe.id}_${probe.plannedCount}'),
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
        ),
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
          for (int i = 0; i < probe.samples.length; i++) _buildMoistureSampleCard(probe, i),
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
          for (int i = 0; i < probe.samples.length; i++) _buildDimensionsCard(probe, i),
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
          for (int i = 0; i < probe.samples.length; i++) _buildWaterDensityCard(probe, i),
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
                    key: ValueKey('m_sample_${probe.id}_${s.sampleNo}_${s.sampleMassG}'),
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
                TextButton.icon(
                  onPressed: () => _pickPhotoAreasForProbe(probe),
                  icon: const Icon(Icons.camera_alt_outlined, size: 15),
                  label: const Text('Площадь с фото', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
            for (final s in probe.samples) _buildPressRow(probe, s),
            const SizedBox(height: 6),
          ],
        ],
        if (usProbes.isNotEmpty) ...[
          const Text('УЛЬТРАЗВУК (tp, ts, мкс)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669))),
          const SizedBox(height: 4),
          for (final probe in usProbes)
            for (final s in probe.samples) _buildUsRow(probe, s),
          const SizedBox(height: 10),
        ],
        if (protoProbes.isNotEmpty) ...[
          const Text('ПРОТОДЬЯКОНОВ (ВЫСОТА l И УДАРЫ n)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFEA580C))),
          const SizedBox(height: 4),
          for (final probe in protoProbes)
            for (final s in probe.samples) _buildProtoRow(probe, s),
        ],
        if (pressProbes.isEmpty && usProbes.isEmpty && protoProbes.isEmpty)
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

  Widget _buildPressRow(ProbeGroup probe, RoutedSample s) {
    final strength = s.pressStrengthMpa;

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              child: Text('Обр. ${s.sampleNo}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _smallDoubleField('P, кН', s.loadKn, (v) {
                _mutateAndAutoSave(() {
                  s.loadKn = v;
                  s.touchTimestamp();
                });
              }),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextFormField(
                key: ValueKey('press_split_${probe.id}_${s.sampleNo}_${s.splitAreaCm2}'),
                initialValue: s.splitAreaCm2 != null ? s.splitAreaCm2.toString() : '',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Площадь раскола, см²',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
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
            InkWell(
              onTap: () {
                final nextIdx = (s.pressKind.index + 1) % PressTestKind.values.length;
                _mutateAndAutoSave(() {
                  s.pressKind = PressTestKind.values[nextIdx];
                  s.touchTimestamp();
                });
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(6)),
                child: Text(s.pressKindShortLabel, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 58,
              child: Text(
                strength != null ? '${strength.toStringAsFixed(1)}\nМПа' : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
              ),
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
              width: 96,
              child: Text(
                '${probe.code.isNotEmpty ? probe.code : "—"} • #${s.sampleNo}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('tp, мкс', s.tpUs, (v) {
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
              width: 96,
              child: Text(
                '${probe.code.isNotEmpty ? probe.code : "—"} • #${s.sampleNo}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('l, мм', s.dustHeightMm, (v) {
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
          Row(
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
        ],
      ),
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
