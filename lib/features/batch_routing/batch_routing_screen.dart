import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../deformation/lithotype_db.dart';

enum TestRouteType {
  moistureDensity,
  dimensions,
  press,
  ultrasonic,
  protodyakonov,
}

class RoutedSample {
  String sampleNo;

  // Влажность (целиком без бюксов: масса до и масса после)
  double? massBeforeG;
  double? massAfterG;

  // Геометрия
  double? diameterMm;
  double? heightMm;

  // Плотность взвешиванием в воде (масса образца и масса в сосуде с водой)
  double? sampleMassG;
  double? inWaterMassG;
  double waterDensityGcm3;

  // Испытания (выбранные маршрутом)
  double? loadKn;
  int pressMode; // 0 = сжатие Rc, 1 = растяжение/раскалывание σp
  double? tpUs;
  double? tsUs;
  double? dustHeightMm;
  int? dropsN;

  RoutedSample({
    this.sampleNo = '1',
    this.massBeforeG,
    this.massAfterG,
    this.diameterMm,
    this.heightMm,
    this.sampleMassG,
    this.inWaterMassG,
    this.waterDensityGcm3 = 1.0,
    this.loadKn,
    this.pressMode = 0,
    this.tpUs,
    this.tsUs,
    this.dustHeightMm,
    this.dropsN,
  });

  /// Влажность W, %: (m_до - m_после) / m_после * 100
  double? get moisturePercent {
    if (massBeforeG == null || massAfterG == null) return null;
    if (massAfterG! <= 0.001 || massBeforeG! < massAfterG!) return null;
    return ((massBeforeG! - massAfterG!) / massAfterG!) * 100.0;
  }

  /// Площадь торца цилиндра, см2
  double? get areaCm2 {
    if (diameterMm == null || diameterMm! <= 0) return null;
    final dCm = diameterMm! / 10.0;
    return (math.pi * dCm * dCm) / 4.0;
  }

  /// Объем цилиндра по размерам d и h, см3
  double? get geomVolumeCm3 {
    final a = areaCm2;
    if (a == null || heightMm == null || heightMm! <= 0) return null;
    return a * (heightMm! / 10.0);
  }

  /// Плотность по размерам, г/см3
  double? get geomDensityGcm3 {
    final vol = geomVolumeCm3;
    final m = (massAfterG != null && massAfterG! > 0) ? massAfterG : sampleMassG;
    if (vol == null || vol <= 0 || m == null || m <= 0) return null;
    return m / vol;
  }

  /// Плотность взвешиванием в воде: m_образца / ((m_образца - m_в_воде) / rho_воды), г/см3
  double? get waterDensityCalcGcm3 {
    if (sampleMassG == null || inWaterMassG == null) return null;
    final displaced = sampleMassG! - inWaterMassG!;
    if (sampleMassG! <= 0 || displaced <= 0.001) return null;
    final volCm3 = displaced / (waterDensityGcm3 > 0 ? waterDensityGcm3 : 1.0);
    return sampleMassG! / volCm3;
  }

  /// Прочность на прессе, МПа
  double? get pressStrengthMpa {
    if (loadKn == null || loadKn! <= 0) return null;
    if (pressMode == 0) {
      final a = areaCm2;
      if (a == null || a <= 0) return null;
      return (10.0 * loadKn!) / a;
    } else {
      if (diameterMm == null || diameterMm! <= 0 || heightMm == null || heightMm! <= 0) return null;
      final dCm = diameterMm! / 10.0;
      final hCm = heightMm! / 10.0;
      return (20.0 * loadKn!) / (math.pi * dCm * hCm);
    }
  }

  /// Скорость продольной волны Vp, м/с
  double? get vpMs {
    if (heightMm == null || heightMm! <= 0 || tpUs == null || tpUs! <= 0) return null;
    return (heightMm! / tpUs!) * 1000.0;
  }

  /// Протодьяконов: l / n (мм/уд.)
  double? get protoHeightPerDropMm {
    if (dustHeightMm == null || dustHeightMm! <= 0 || dropsN == null || dropsN! <= 0) return null;
    return dustHeightMm! / dropsN!;
  }

  Map<String, dynamic> toJson() => {
        'sampleNo': sampleNo,
        'massBeforeG': massBeforeG,
        'massAfterG': massAfterG,
        'diameterMm': diameterMm,
        'heightMm': heightMm,
        'sampleMassG': sampleMassG,
        'inWaterMassG': inWaterMassG,
        'waterDensityGcm3': waterDensityGcm3,
        'loadKn': loadKn,
        'pressMode': pressMode,
        'tpUs': tpUs,
        'tsUs': tsUs,
        'dustHeightMm': dustHeightMm,
        'dropsN': dropsN,
      };

  factory RoutedSample.fromJson(Map<String, dynamic> json) => RoutedSample(
        sampleNo: json['sampleNo'] as String? ?? '1',
        massBeforeG: (json['massBeforeG'] as num?)?.toDouble(),
        massAfterG: (json['massAfterG'] as num?)?.toDouble(),
        diameterMm: (json['diameterMm'] as num?)?.toDouble(),
        heightMm: (json['heightMm'] as num?)?.toDouble(),
        sampleMassG: (json['sampleMassG'] as num?)?.toDouble(),
        inWaterMassG: (json['inWaterMassG'] as num?)?.toDouble(),
        waterDensityGcm3: (json['waterDensityGcm3'] as num?)?.toDouble() ?? 1.0,
        loadKn: (json['loadKn'] as num?)?.toDouble(),
        pressMode: (json['pressMode'] as num?)?.toInt() ?? 0,
        tpUs: (json['tpUs'] as num?)?.toDouble(),
        tsUs: (json['tsUs'] as num?)?.toDouble(),
        dustHeightMm: (json['dustHeightMm'] as num?)?.toDouble(),
        dropsN: (json['dropsN'] as num?)?.toInt(),
      );
}

class ProbeGroup {
  String id;
  String code;
  int plannedCount;
  Set<TestRouteType> routes;
  List<RoutedSample> samples;

  ProbeGroup({
    required this.id,
    this.code = '',
    this.plannedCount = 6,
    Set<TestRouteType>? routes,
    List<RoutedSample>? samples,
  })  : routes = routes ??
            {
              TestRouteType.moistureDensity,
              TestRouteType.dimensions,
              TestRouteType.press,
            },
        samples = samples ??
            List.generate(
              plannedCount > 0 ? plannedCount : 1,
              (i) => RoutedSample(sampleNo: '${i + 1}'),
            );

  void syncSampleCount(int count) {
    final target = count.clamp(1, 100);
    plannedCount = target;
    if (samples.length < target) {
      for (int i = samples.length; i < target; i++) {
        samples.add(RoutedSample(sampleNo: '${i + 1}'));
      }
    } else if (samples.length > target) {
      samples.removeRange(target, samples.length);
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'plannedCount': plannedCount,
        'routes': routes.map((e) => e.name).toList(),
        'samples': samples.map((e) => e.toJson()).toList(),
      };

  factory ProbeGroup.fromJson(Map<String, dynamic> json) {
    final rawRoutes = (json['routes'] as List<dynamic>?)?.map((e) => e.toString()).toSet() ?? {};
    final parsedRoutes = TestRouteType.values.where((t) => rawRoutes.contains(t.name)).toSet();
    final count = (json['plannedCount'] as num?)?.toInt() ?? 6;
    return ProbeGroup(
      id: json['id'] as String? ?? UniqueKey().toString(),
      code: json['code'] as String? ?? '',
      plannedCount: count,
      routes: parsedRoutes.isNotEmpty
          ? parsedRoutes
          : {TestRouteType.moistureDensity, TestRouteType.dimensions, TestRouteType.press},
      samples: (json['samples'] as List<dynamic>?)
              ?.map((e) => RoutedSample.fromJson(e as Map<String, dynamic>))
              .toList() ??
          List.generate(count, (i) => RoutedSample(sampleNo: '${i + 1}')),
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
    await prefs.setString(_key, jsonEncode(list.map((e) => e.toJson()).toList()));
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
    final sb = StringBuffer();
    sb.write('СВОДНАЯ ТАБЛИЦА ПРОРАБОТКИ ПАРТИИ\r\n');
    sb.write('Партия;${project.title.isNotEmpty ? project.title : project.id};Дата;${project.date};Порода;${project.lithotype.name}\r\n');
    sb.write('\r\n');
    sb.write(
      'Проба;'
      'Образец;'
      'm нач (до), г;'
      'm кон (после), г;'
      'Влажность W, %;'
      'Диаметр d, мм;'
      'Высота h, мм;'
      'Плотн. геом., г/см3;'
      'm образца, г;'
      'm в воде, г;'
      'Плотн. в воде, г/см3;'
      'Нагрузка P, кН;'
      'Прочность, МПа;'
      'Vp, м/с;'
      'Протод. l/n, мм/уд.\r\n',
    );

    for (final probe in project.probes) {
      final pName = probe.code.isNotEmpty ? probe.code : 'Проба';
      for (final s in probe.samples) {
        sb.write(
          '$pName;'
          '${s.sampleNo};'
          '${_fmtNum(s.massBeforeG, 2)};'
          '${_fmtNum(s.massAfterG, 2)};'
          '${_fmtNum(s.moisturePercent, 2)};'
          '${_fmtNum(s.diameterMm, 2)};'
          '${_fmtNum(s.heightMm, 2)};'
          '${_fmtNum(s.geomDensityGcm3, 3)};'
          '${_fmtNum(s.sampleMassG, 2)};'
          '${_fmtNum(s.inWaterMassG, 2)};'
          '${_fmtNum(s.waterDensityCalcGcm3, 3)};'
          '${_fmtNum(s.loadKn, 2)};'
          '${_fmtNum(s.pressStrengthMpa, 1)};'
          '${_fmtNum(s.vpMs, 0)};'
          '${_fmtNum(s.protoHeightPerDropMm, 2)}\r\n',
        );
      }
    }

    // UTF-8 BOM помогает Excel корректно распознавать кириллицу; запятая в числах соответствует русской локали
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(sb.toString())];
    final safeTitle = (project.title.isNotEmpty ? project.title : project.id)
        .replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_');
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
    final jsonStr = const JsonEncoder.withIndent('  ').convert(project.toJson());
    final bytes = utf8.encode(jsonStr);
    final safeTitle = (project.title.isNotEmpty ? project.title : project.id)
        .replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_');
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
                          'Задайте пробы и число образцов, распределите по испытаниям, переключайтесь между вкладками и выгрузите сводную таблицу.',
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
                                      p.title.isNotEmpty ? p.title : p.id,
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
                                    onPressed: () async {
                                      await BatchRoutingStorage.deleteProject(p.id);
                                      _load();
                                    },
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
    _tabCtrl = TabController(length: 4, vsync: this);
    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    _project = widget.existingProject ??
        BatchRoutingProject(
          id: 'Партия #${now.millisecondsSinceEpoch.toString().substring(8)}',
          date: dateStr,
        );
    _titleCtrl = TextEditingController(text: _project.title);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  void _addProbe() {
    setState(() {
      final idx = _project.probes.length + 1;
      _project.probes.add(ProbeGroup(id: 'p_${DateTime.now().microsecondsSinceEpoch}', code: 'Проба $idx', plannedCount: 6));
    });
  }

  Future<void> _save() async {
    _project.title = _titleCtrl.text.trim();
    await BatchRoutingStorage.saveProject(_project);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Color(0xFF059669), content: Text('Партия сохранена!')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _project.title = _titleCtrl.text.trim();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(_project.title.isNotEmpty ? _project.title : 'Проработка партии'),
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
              await _save();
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
            Tab(text: '1. Пробы и маршрут'),
            Tab(text: '2. W, d/h и ρ'),
            Tab(text: '3. Испытания'),
            Tab(text: '4. Сводная'),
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
                        if (v != null) setState(() => _project.lithotypeId = v);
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
                _buildPhysPropsTab(),
                _buildTestsTab(),
                _buildSummaryTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProbesAndRoutingTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 28),
      children: [
        for (int i = 0; i < _project.probes.length; i++) _buildProbeCard(i),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: _addProbe,
          icon: const Icon(Icons.add_circle_outline, size: 18),
          label: const Text('Добавить пробу'),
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
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 24,
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF2563EB)),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    key: ValueKey('probe_code_${probe.id}'),
                    initialValue: probe.code,
                    decoration: const InputDecoration(
                      hintText: 'Шифр пробы',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    ),
                    onChanged: (v) => probe.code = v.trim(),
                  ),
                ),
                const SizedBox(width: 6),
                SizedBox(
                  width: 74,
                  child: TextFormField(
                    key: ValueKey('probe_cnt_${probe.id}_${probe.plannedCount}'),
                    initialValue: probe.plannedCount.toString(),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Обр.',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v.trim());
                      if (n != null && n > 0) {
                        setState(() => probe.syncSampleCount(n));
                      }
                    },
                  ),
                ),
                if (_project.probes.length > 1)
                  IconButton(
                    icon: const Icon(Icons.close, size: 18, color: Color(0xFF94A3B8)),
                    onPressed: () => setState(() => _project.probes.removeAt(index)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'На какие испытания идет проба:',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _routeChip(probe, TestRouteType.moistureDensity, 'W / ρ / Вода'),
                _routeChip(probe, TestRouteType.dimensions, 'Размеры d, h'),
                _routeChip(probe, TestRouteType.press, 'Пресс'),
                _routeChip(probe, TestRouteType.ultrasonic, 'Ультразвук'),
                _routeChip(probe, TestRouteType.protodyakonov, 'Протодьяконов'),
              ],
            ),
          ],
        ),
      ),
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
        setState(() {
          if (val) {
            probe.routes.add(type);
          } else {
            probe.routes.remove(type);
          }
        });
      },
    );
  }

  Widget _buildPhysPropsTab() {
    final relevantProbes = _project.probes
        .where((p) => p.routes.contains(TestRouteType.moistureDensity) || p.routes.contains(TestRouteType.dimensions))
        .toList();

    if (relevantProbes.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'На 1-й вкладке ни одна проба не отмечена на влажность/плотность или размеры.',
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
              '${probe.code.isNotEmpty ? probe.code : "Проба"} (${probe.samples.length} обр.)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
            ),
          ),
          for (int i = 0; i < probe.samples.length; i++) _buildPhysSampleCard(probe, i),
        ],
      ],
    );
  }

  Widget _buildPhysSampleCard(ProbeGroup probe, int idx) {
    final s = probe.samples[idx];
    final w = s.moisturePercent;
    final rhoGeom = s.geomDensityGcm3;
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
                if (w != null)
                  Text('W=${w.toStringAsFixed(1)}%  ', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669))),
                if (rhoGeom != null)
                  Text('ρг=${rhoGeom.toStringAsFixed(2)}  ', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                if (rhoWater != null)
                  Text('ρв=${rhoWater.toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _smallDoubleField('m до, г', s.massBeforeG, (v) => setState(() => s.massBeforeG = v)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: _smallDoubleField('m после, г', s.massAfterG, (v) => setState(() => s.massAfterG = v)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: _smallDoubleField('d, мм', s.diameterMm, (v) => setState(() => s.diameterMm = v)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: _smallDoubleField('h, мм', s.heightMm, (v) => setState(() => s.heightMm = v)),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: _smallDoubleField('m обр., г', s.sampleMassG, (v) => setState(() => s.sampleMassG = v)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: _smallDoubleField('m в воде, г', s.inWaterMassG, (v) => setState(() => s.inWaterMassG = v)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: _smallDoubleField('ρ воды', s.waterDensityGcm3, (v) => setState(() => s.waterDensityGcm3 = v ?? 1.0)),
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
          const Text('ПРЕСС (НАГРУЗКА P, кН)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
          const SizedBox(height: 4),
          for (final probe in pressProbes)
            for (final s in probe.samples) _buildPressRow(probe, s),
          const SizedBox(height: 10),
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
              width: 96,
              child: Text(
                '${probe.code.isNotEmpty ? probe.code : "Проба"} • #${s.sampleNo}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _smallDoubleField('P, кН', s.loadKn, (v) => setState(() => s.loadKn = v)),
            ),
            const SizedBox(width: 6),
            InkWell(
              onTap: () => setState(() => s.pressMode = s.pressMode == 0 ? 1 : 0),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(6)),
                child: Text(s.pressMode == 0 ? 'Rc' : 'σp', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 64,
              child: Text(
                strength != null ? '${strength.toStringAsFixed(1)} МПа' : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF2563EB)),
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
                '${probe.code.isNotEmpty ? probe.code : "Проба"} • #${s.sampleNo}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(child: _smallDoubleField('tp, мкс', s.tpUs, (v) => setState(() => s.tpUs = v))),
            const SizedBox(width: 6),
            Expanded(child: _smallDoubleField('ts, мкс', s.tsUs, (v) => setState(() => s.tsUs = v))),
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
                '${probe.code.isNotEmpty ? probe.code : "Проба"} • #${s.sampleNo}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(child: _smallDoubleField('l, мм', s.dustHeightMm, (v) => setState(() => s.dustHeightMm = v))),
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
                onChanged: (v) => setState(() => s.dropsN = int.tryParse(v.trim())),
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
    final rowsData = <List<String>>[];
    for (final probe in _project.probes) {
      final pLabel = probe.code.isNotEmpty ? probe.code : 'Проба';
      for (final s in probe.samples) {
        rowsData.add([
          pLabel,
          s.sampleNo,
          s.massBeforeG?.toStringAsFixed(2) ?? '—',
          s.massAfterG?.toStringAsFixed(2) ?? '—',
          s.moisturePercent?.toStringAsFixed(2) ?? '—',
          s.diameterMm?.toStringAsFixed(1) ?? '—',
          s.heightMm?.toStringAsFixed(1) ?? '—',
          s.geomDensityGcm3?.toStringAsFixed(2) ?? '—',
          s.sampleMassG?.toStringAsFixed(2) ?? '—',
          s.inWaterMassG?.toStringAsFixed(2) ?? '—',
          s.waterDensityCalcGcm3?.toStringAsFixed(2) ?? '—',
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
                      DataColumn(label: Text('Проба', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('Обр.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('m до', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('m посл.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('W, %', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('d, мм', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('h, мм', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('ρ геом.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('m обр.', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('m вода', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      DataColumn(label: Text('ρ вода', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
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
                    await _save();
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
                    await _save();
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
