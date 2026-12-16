import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'lithotype_db.dart';

class IndentorTrial {
  double p1Kn;
  double p2Kn;
  double h1Mm;
  double h2Mm;
  double h1UnloadMm;

  double? h1Ch1Mm;
  double? h1Ch2Mm;
  double? h2Ch1Mm;
  double? h2Ch2Mm;
  double? h1UnloadCh1Mm;
  double? h1UnloadCh2Mm;

  IndentorTrial({
    this.p1Kn = 0.0,
    this.p2Kn = 0.0,
    this.h1Mm = 0.0,
    this.h2Mm = 0.0,
    this.h1UnloadMm = 0.0,
    this.h1Ch1Mm,
    this.h1Ch2Mm,
    this.h2Ch1Mm,
    this.h2Ch2Mm,
    this.h1UnloadCh1Mm,
    this.h1UnloadCh2Mm,
  });

  double get skewPercent {
    if (h2Ch1Mm == null || h2Ch2Mm == null) return 0.0;
    final avg = (h2Ch1Mm! + h2Ch2Mm!) / 2.0;
    if (avg <= 0.005) return 0.0;
    return ((h2Ch1Mm! - h2Ch2Mm!).abs() / avg) * 100.0;
  }

  Map<String, dynamic> toJson() => {
        'p1Kn': p1Kn,
        'p2Kn': p2Kn,
        'h1Mm': h1Mm,
        'h2Mm': h2Mm,
        'h1UnloadMm': h1UnloadMm,
        'h1Ch1Mm': h1Ch1Mm,
        'h1Ch2Mm': h1Ch2Mm,
        'h2Ch1Mm': h2Ch1Mm,
        'h2Ch2Mm': h2Ch2Mm,
        'h1UnloadCh1Mm': h1UnloadCh1Mm,
        'h1UnloadCh2Mm': h1UnloadCh2Mm,
      };

  factory IndentorTrial.fromJson(Map<String, dynamic> json) => IndentorTrial(
        p1Kn: (json['p1Kn'] as num?)?.toDouble() ?? 0.0,
        p2Kn: (json['p2Kn'] as num?)?.toDouble() ?? 0.0,
        h1Mm: (json['h1Mm'] as num?)?.toDouble() ?? 0.0,
        h2Mm: (json['h2Mm'] as num?)?.toDouble() ?? 0.0,
        h1UnloadMm: (json['h1UnloadMm'] as num?)?.toDouble() ?? 0.0,
        h1Ch1Mm: (json['h1Ch1Mm'] as num?)?.toDouble(),
        h1Ch2Mm: (json['h1Ch2Mm'] as num?)?.toDouble(),
        h2Ch1Mm: (json['h2Ch1Mm'] as num?)?.toDouble(),
        h2Ch2Mm: (json['h2Ch2Mm'] as num?)?.toDouble(),
        h1UnloadCh1Mm: (json['h1UnloadCh1Mm'] as num?)?.toDouble(),
        h1UnloadCh2Mm: (json['h1UnloadCh2Mm'] as num?)?.toDouble(),
      );
}

class DeformationRecord {
  final String id;
  final String date;
  String cipher;
  String borehole;
  String interval;
  String lithotypeId;
  String condition;
  int methodBranch;
  bool useDualLvdtSensors;

  double sphereRadiusMm;
  double frameComplianceMmPerKn;
  double? knownRcMpa;
  List<IndentorTrial> trials;

  double? protodyakonovF;
  double? rhoDGcm3;
  double? rhoSGcm3;

  // Способ 3 (основной): реальные показания с пресса (ГОСТ 28985-91)
  double? pressEGpa;
  double? pressE0Gpa;
  double? pressNu;
  double? pressMu;

  DeformationRecord({
    required this.id,
    required this.date,
    this.cipher = '',
    this.borehole = '',
    this.interval = '',
    this.lithotypeId = 'unknown_rock',
    this.condition = 'n',
    this.methodBranch = 2,
    this.useDualLvdtSensors = true,
    this.sphereRadiusMm = 7.5,
    this.frameComplianceMmPerKn = 0.0,
    this.knownRcMpa,
    List<IndentorTrial>? trials,
    this.protodyakonovF,
    this.rhoDGcm3,
    this.rhoSGcm3,
    this.pressEGpa,
    this.pressE0Gpa,
    this.pressNu,
    this.pressMu,
  }) : trials = trials ?? [IndentorTrial()];

  LithotypeProfile get lithotype => LithotypeDatabase.getById(lithotypeId);

  double get effectiveCompliance => useDualLvdtSensors ? 0.0 : frameComplianceMmPerKn;

  double? get porosityPercent {
    final rhoS = (rhoSGcm3 != null && rhoSGcm3! > 1.0) ? rhoSGcm3! : lithotype.rhoSDefault;
    if (rhoDGcm3 != null && rhoDGcm3! > 0.5 && rhoDGcm3! < rhoS) {
      return ((rhoS - rhoDGcm3!) / rhoS) * 100.0;
    }
    return null;
  }

  double get recommendedP1Kn {
    if (knownRcMpa != null && knownRcMpa! > 0) {
      final pMaxEst = (knownRcMpa! * 2.5) / 14.0;
      return (pMaxEst * 0.15).clamp(0.3, 15.0);
    }
    return 1.5;
  }

  double get recommendedP2Kn {
    if (knownRcMpa != null && knownRcMpa! > 0) {
      final pMaxEst = (knownRcMpa! * 2.5) / 14.0;
      return (pMaxEst * 0.55).clamp(1.0, 55.0);
    }
    return 6.0;
  }

  Map<String, double> calculate() {
    final profile = lithotype;
    double eGpa = 0.0;
    double e0Gpa = 0.0;
    double nu = profile.nu0;
    double mu = profile.nu0;

    final nPct = porosityPercent;
    if (nPct != null) {
      nu = (profile.nu0 + 0.0025 * nPct).clamp(0.12, 0.42);
    }
    if (condition == 'w') {
      nu = (nu + 0.02).clamp(0.12, 0.45);
    }

    if (methodBranch == 2) {
      // Основной способ: реальные показания с пресса (ГОСТ 28985-91)
      eGpa = (pressEGpa ?? 0.0).clamp(0.0, 1000.0);
      e0Gpa = (pressE0Gpa ?? 0.0).clamp(0.0, 1000.0);
      if (pressNu != null) nu = pressNu!.clamp(0.05, 0.49);
      mu = (pressMu ?? nu).clamp(0.05, 0.49);
      return {
        'E': eGpa,
        'E0': e0Gpa,
        'nu': nu,
        'mu': mu,
        'nPct': nPct ?? -1.0,
      };
    }

    if (methodBranch == 0) {
      final List<double> eList = [];
      final List<double> e0List = [];
      final double rMm = sphereRadiusMm > 0 ? sphereRadiusMm : 7.5;
      final double oneMinusNu2 = 1.0 - nu * nu;
      final double comp = effectiveCompliance;

      for (final t in trials) {
        final dpKn = t.p2Kn - t.p1Kn;
        if (dpKn <= 0.05) continue;

        final dhTotalRaw = (t.h2Mm - t.h1Mm) - (dpKn * comp);
        if (dhTotalRaw > 0.002) {
          final double dhHalf = dhTotalRaw / 2.0;
          final double dpN = dpKn * 1000.0;
          final double e0Mpa = (0.75 * dpN * oneMinusNu2) / (math.sqrt(rMm) * math.pow(dhHalf, 1.5));
          e0List.add(e0Mpa / 1000.0);
        }

        final baseH = (t.h1UnloadMm > t.h1Mm) ? t.h1UnloadMm : t.h1Mm;
        final dhElasticRaw = (t.h2Mm - baseH) - (dpKn * comp);
        if (dhElasticRaw > 0.002) {
          final double dhHalfEl = dhElasticRaw / 2.0;
          final double dpN = dpKn * 1000.0;
          final double eMpa = (0.75 * dpN * oneMinusNu2) / (math.sqrt(rMm) * math.pow(dhHalfEl, 1.5));
          eList.add(eMpa / 1000.0);
        }
      }

      if (e0List.isNotEmpty) {
        e0Gpa = e0List.reduce((a, b) => a + b) / e0List.length;
      }
      if (eList.isNotEmpty) {
        eGpa = eList.reduce((a, b) => a + b) / eList.length;
      } else if (e0Gpa > 0) {
        eGpa = e0Gpa / profile.kElasticBase;
      }
      if (e0Gpa > eGpa && eGpa > 0) {
        e0Gpa = eGpa;
      }
    } else {
      final f = protodyakonovF ?? 0.0;
      if (f > 0) {
        final double rcEstMpa = f * 10.0;
        if (nPct != null) {
          final double ePorosity = profile.eSkeletonGpa * math.exp(-profile.porosityDecayB * nPct);
          final double eStrength = (profile.alphaLit * rcEstMpa) / 1000.0;
          eGpa = 0.65 * ePorosity + 0.35 * eStrength;
        } else {
          eGpa = (profile.alphaLit * rcEstMpa) / 1000.0;
        }

        if (condition == 'w') {
          eGpa *= profile.softeningFactor;
        }

        final double kEl = nPct != null
            ? (profile.kElasticBase - 0.004 * nPct).clamp(0.45, 0.95)
            : profile.kElasticBase;
        e0Gpa = eGpa * kEl;
      }
    }

    if (eGpa > 0 && e0Gpa > 0) {
      final double plasticShare = (1.0 - (e0Gpa / eGpa)).clamp(0.0, 0.55);
      mu = (nu + (0.50 - nu) * plasticShare).clamp(nu, 0.49);
    } else {
      mu = nu;
    }

    return {
      'E': eGpa,
      'E0': e0Gpa,
      'nu': nu,
      'mu': mu,
      'nPct': nPct ?? -1.0,
    };
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'cipher': cipher,
        'borehole': borehole,
        'interval': interval,
        'lithotypeId': lithotypeId,
        'condition': condition,
        'methodBranch': methodBranch,
        'useDualLvdtSensors': useDualLvdtSensors,
        'sphereRadiusMm': sphereRadiusMm,
        'frameComplianceMmPerKn': frameComplianceMmPerKn,
        'knownRcMpa': knownRcMpa,
        'trials': trials.map((t) => t.toJson()).toList(),
        'protodyakonovF': protodyakonovF,
        'rhoDGcm3': rhoDGcm3,
        'rhoSGcm3': rhoSGcm3,
        'pressEGpa': pressEGpa,
        'pressE0Gpa': pressE0Gpa,
        'pressNu': pressNu,
        'pressMu': pressMu,
      };

  factory DeformationRecord.fromJson(Map<String, dynamic> json) => DeformationRecord(
        id: json['id'] as String? ?? '',
        date: json['date'] as String? ?? '',
        cipher: json['cipher'] as String? ?? '',
        borehole: json['borehole'] as String? ?? '',
        interval: json['interval'] as String? ?? '',
        lithotypeId: json['lithotypeId'] as String? ?? 'unknown_rock',
        condition: json['condition'] as String? ?? 'n',
        methodBranch: (json['methodBranch'] as num?)?.toInt() ?? 0,
        useDualLvdtSensors: json['useDualLvdtSensors'] as bool? ?? true,
        sphereRadiusMm: (json['sphereRadiusMm'] as num?)?.toDouble() ?? 7.5,
        frameComplianceMmPerKn: (json['frameComplianceMmPerKn'] as num?)?.toDouble() ?? 0.0,
        knownRcMpa: (json['knownRcMpa'] as num?)?.toDouble(),
        trials: (json['trials'] as List<dynamic>?)
            ?.map((e) => IndentorTrial.fromJson(e as Map<String, dynamic>))
            .toList(),
        protodyakonovF: (json['protodyakonovF'] as num?)?.toDouble(),
        rhoDGcm3: (json['rhoDGcm3'] as num?)?.toDouble(),
        rhoSGcm3: (json['rhoSGcm3'] as num?)?.toDouble(),
        pressEGpa: (json['pressEGpa'] as num?)?.toDouble(),
        pressE0Gpa: (json['pressE0Gpa'] as num?)?.toDouble(),
        pressNu: (json['pressNu'] as num?)?.toDouble(),
        pressMu: (json['pressMu'] as num?)?.toDouble(),
      );
}

class DeformationStorageService {
  static const String _key = 'rockarea_deformation_records';

  static Future<List<DeformationRecord>> getRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => DeformationRecord.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveRecord(DeformationRecord record) async {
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

  static Future<void> exportCsv({
    required BuildContext context,
    required DeformationRecord record,
  }) async {
    final res = record.calculate();
    final sb = StringBuffer();
    sb.write('Деформационные характеристики (ГОСТ 24941-81 / ГОСТ Р 59958-2021)\r\n');
    sb.write('Шифр пробы;${record.cipher.isNotEmpty ? record.cipher : record.id};Дата;${record.date}\r\n');
    sb.write('Скважина;${record.borehole};Интервал;${record.interval};Состояние;${record.condition}\r\n');
    final methodLabel = record.methodBranch == 0
        ? (record.useDualLvdtSensors ? "Инденторы + 2 датчика LVDT" : "Инденторы (ручной)")
        : record.methodBranch == 1
            ? "Протодьяконов + пористость"
            : "Пресс ГОСТ 28985 (основной)";
    sb.write('Литотип;${record.lithotype.name};Метод;$methodLabel\r\n');
    sb.write('\r\n');
    sb.write('Модуль упругости E, ГПа;Модуль деформации E0, ГПа;Коэф. Пуассона v;Коэф. поперечной деформации mu;Пористость n, %\r\n');
    sb.write(
      '${res['E']!.toStringAsFixed(2)};'
      '${res['E0']!.toStringAsFixed(2)};'
      '${res['nu']!.toStringAsFixed(3)};'
      '${res['mu']!.toStringAsFixed(3)};'
      '${res['nPct']! >= 0 ? res['nPct']!.toStringAsFixed(1) : "-"}\r\n',
    );

    if (record.methodBranch == 0) {
      sb.write('\r\n');
      sb.write('Цикл;P1, кН;P2, кН;h1 исх., мкм;h2 исх., мкм;h1 разг., мкм;h2 дат.1, мкм;h2 дат.2, мкм;Перекос, %\r\n');
      for (int i = 0; i < record.trials.length; i++) {
        final t = record.trials[i];
        sb.write(
          '${i + 1};${t.p1Kn};${t.p2Kn};${t.h1Mm};${t.h2Mm};${t.h1UnloadMm};'
          '${t.h2Ch1Mm ?? "-"};${t.h2Ch2Mm ?? "-"};${t.skewPercent.toStringAsFixed(1)}\r\n',
        );
      }
    }

    final formatted = 'sep=;\r\n${sb.toString()}';
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(formatted)];
    final safeCipher = (record.cipher.isNotEmpty ? record.cipher : record.id).replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_');
    final filename = 'Деформации_$safeCipher.csv';

    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    File? file;
    try {
      if (isDesktop) {
        final savePath = await FilePicker.platform.saveFile(
          dialogTitle: 'Сохранить ведомость деформаций',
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
}

class DeformationModuleScreen extends StatefulWidget {
  const DeformationModuleScreen({super.key});

  @override
  State<DeformationModuleScreen> createState() => _DeformationModuleScreenState();
}

class _DeformationModuleScreenState extends State<DeformationModuleScreen> {
  List<DeformationRecord> _records = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await DeformationStorageService.getRecords();
    if (mounted) {
      setState(() {
        _records = list;
        _loading = false;
      });
    }
  }

  Future<void> _openEditor([DeformationRecord? record]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DeformationEditorScreen(existingRecord: record)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Деформационные характеристики'),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CalibrationCompareScreen()),
            ),
            icon: const Icon(Icons.compare_arrows, size: 18, color: Color(0xFF2563EB)),
            label: const Text(
              'Сравнить',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF2563EB)),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF2563EB),
        foregroundColor: Colors.white,
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add),
        label: const Text('Новое испытание', style: TextStyle(fontWeight: FontWeight.bold)),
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
                          child: const Icon(Icons.architecture, size: 42, color: Color(0xFF2563EB)),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Нет сохранённых испытаний',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Расчёт модулей E, E₀ и коэффициентов ν, μ: основной способ — ввод реальных показаний с пресса (ГОСТ 28985), тестовые — сферические инденторы (LVDT) и копёр Протодьяконова.',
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
                          label: const Text('Начать расчёт', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                )
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1200),
                    child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                  itemCount: _records.length,
                  itemBuilder: (context, idx) {
                    final r = _records[idx];
                    final res = r.calculate();
                    return Card(
                      color: Colors.white,
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _openEditor(r),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      r.cipher.isNotEmpty ? r.cipher : r.id,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: r.methodBranch == 0
                                          ? const Color(0xFFEFF6FF)
                                          : r.methodBranch == 1
                                              ? const Color(0xFFFFF7ED)
                                              : const Color(0xFFECFDF5),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      r.methodBranch == 0
                                          ? (r.useDualLvdtSensors ? '2 датчика LVDT' : 'Инденторы')
                                          : r.methodBranch == 1
                                              ? 'Протодьяконов'
                                              : 'Пресс (осн.)',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: r.methodBranch == 0
                                            ? const Color(0xFF2563EB)
                                            : r.methodBranch == 1
                                                ? const Color(0xFFEA580C)
                                                : const Color(0xFF059669),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFF94A3B8)),
                                    onPressed: () async {
                                      await DeformationStorageService.deleteRecord(r.id);
                                      _load();
                                    },
                                  ),
                                ],
                              ),
                              Text('${r.lithotype.name} • ${r.date}', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  _miniStat('E', '${res['E']!.toStringAsFixed(1)} ГПа'),
                                  _miniStat('E₀', '${res['E0']!.toStringAsFixed(1)} ГПа'),
                                  _miniStat('ν', res['nu']!.toStringAsFixed(3)),
                                  _miniStat('μ', res['mu']!.toStringAsFixed(3)),
                                ],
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

  Widget _miniStat(String label, String val) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8), fontWeight: FontWeight.bold)),
        Text(val, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
      ],
    );
  }
}

class DeformationEditorScreen extends StatefulWidget {
  final DeformationRecord? existingRecord;
  const DeformationEditorScreen({super.key, this.existingRecord});

  @override
  State<DeformationEditorScreen> createState() => _DeformationEditorScreenState();
}

class _DeformationEditorScreenState extends State<DeformationEditorScreen> {
  late DeformationRecord _record;
  late TextEditingController _cipherCtrl;
  late TextEditingController _boreholeCtrl;
  late TextEditingController _intervalCtrl;
  late TextEditingController _sphereRadiusCtrl;
  late TextEditingController _complianceCtrl;
  late TextEditingController _knownRcCtrl;
  late TextEditingController _protoFCtrl;
  late TextEditingController _rhoDCtrl;
  late TextEditingController _rhoSCtrl;
  late TextEditingController _pressECtrl;
  late TextEditingController _pressE0Ctrl;
  late TextEditingController _pressNuCtrl;
  late TextEditingController _pressMuCtrl;
  bool _showLvdtGuide = false;
  bool _manualTwoChannels = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    _record = widget.existingRecord ??
        DeformationRecord(
          id: 'Деф #${now.millisecondsSinceEpoch.toString().substring(8)}',
          date: dateStr,
        );

    _cipherCtrl = TextEditingController(text: _record.cipher);
    _boreholeCtrl = TextEditingController(text: _record.borehole);
    _intervalCtrl = TextEditingController(text: _record.interval);
    _sphereRadiusCtrl = TextEditingController(text: _record.sphereRadiusMm.toString());
    _complianceCtrl = TextEditingController(text: _record.frameComplianceMmPerKn.toString());
    _knownRcCtrl = TextEditingController(text: _record.knownRcMpa?.toString() ?? '');
    _protoFCtrl = TextEditingController(text: _record.protodyakonovF?.toString() ?? '');
    _rhoDCtrl = TextEditingController(text: _record.rhoDGcm3?.toString() ?? '');
    _rhoSCtrl = TextEditingController(text: _record.rhoSGcm3?.toString() ?? '');
    _pressECtrl = TextEditingController(text: _record.pressEGpa?.toString() ?? '');
    _pressE0Ctrl = TextEditingController(text: _record.pressE0Gpa?.toString() ?? '');
    _pressNuCtrl = TextEditingController(text: _record.pressNu?.toString() ?? '');
    _pressMuCtrl = TextEditingController(text: _record.pressMu?.toString() ?? '');
  }

  @override
  void dispose() {
    _cipherCtrl.dispose();
    _boreholeCtrl.dispose();
    _intervalCtrl.dispose();
    _sphereRadiusCtrl.dispose();
    _complianceCtrl.dispose();
    _knownRcCtrl.dispose();
    _protoFCtrl.dispose();
    _rhoDCtrl.dispose();
    _rhoSCtrl.dispose();
    _pressECtrl.dispose();
    _pressE0Ctrl.dispose();
    _pressNuCtrl.dispose();
    _pressMuCtrl.dispose();
    super.dispose();
  }

  double? _parseOpt(String text) {
    final v = text.trim().replaceAll(',', '.');
    if (v.isEmpty) return null;
    return double.tryParse(v);
  }

  void _syncInputs() {
    _record.cipher = _cipherCtrl.text.trim();
    _record.borehole = _boreholeCtrl.text.trim();
    _record.interval = _intervalCtrl.text.trim();
    _record.sphereRadiusMm = _parseOpt(_sphereRadiusCtrl.text) ?? 7.5;
    _record.frameComplianceMmPerKn = _parseOpt(_complianceCtrl.text) ?? 0.0;
    _record.knownRcMpa = _parseOpt(_knownRcCtrl.text);
    _record.protodyakonovF = _parseOpt(_protoFCtrl.text);
    _record.rhoDGcm3 = _parseOpt(_rhoDCtrl.text);
    _record.rhoSGcm3 = _parseOpt(_rhoSCtrl.text);
    _record.pressEGpa = _parseOpt(_pressECtrl.text);
    _record.pressE0Gpa = _parseOpt(_pressE0Ctrl.text);
    _record.pressNu = _parseOpt(_pressNuCtrl.text);
    _record.pressMu = _parseOpt(_pressMuCtrl.text);
  }

  void _recalcTrialFromChannels(IndentorTrial t) {
    if (t.h1Ch1Mm != null && t.h1Ch2Mm != null) {
      t.h1Mm = (t.h1Ch1Mm! + t.h1Ch2Mm!) / 2.0;
    }
    if (t.h2Ch1Mm != null && t.h2Ch2Mm != null) {
      t.h2Mm = (t.h2Ch1Mm! + t.h2Ch2Mm!) / 2.0;
    }
    if (t.h1UnloadCh1Mm != null && t.h1UnloadCh2Mm != null) {
      t.h1UnloadMm = (t.h1UnloadCh1Mm! + t.h1UnloadCh2Mm!) / 2.0;
    }
  }

  Future<void> _save() async {
    _syncInputs();
    await DeformationStorageService.saveRecord(_record);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Color(0xFF059669), content: Text('Расчёт сохранён!')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncInputs();
    final res = _record.calculate();
    final eVal = res['E']!;
    final e0Val = res['E0']!;
    final nuVal = res['nu']!;
    final muVal = res['mu']!;
    final nPct = res['nPct']!;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(_record.cipher.isNotEmpty ? _record.cipher : 'Расчёт деформаций'),
        actions: [
          IconButton(
            icon: Icon(_showLvdtGuide ? Icons.help : Icons.help_outline, color: const Color(0xFF2563EB)),
            tooltip: 'Инструкция по датчикам LVDT (EWT-300X)',
            onPressed: () => setState(() => _showLvdtGuide = !_showLvdtGuide),
          ),
          IconButton(
            icon: const Icon(Icons.save_outlined, color: Color(0xFF2563EB)),
            tooltip: 'Сохранить',
            onPressed: _save,
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (_showLvdtGuide)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(14)),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'РАБОТА С 2 ДАТЧИКАМИ LVDT НА ПРЕССЕ EWT-300X',
                    style: TextStyle(color: Color(0xFF60A5FA), fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  SizedBox(height: 6),
                  Text(
                    '1. Закрепите оба датчика слева и справа на нижней платформе оснастки так, чтобы их штоки упирались в верхнюю траверсу оснастки с преднатягом 3–5 мм.\n'
                    '2. В программе EVOTest проверьте табло «Деформация (mm) / Большая деформация»: при нажатии на штоки должны меняться Каналы 1 и 2.\n'
                    '3. Обнулите деформацию перед контактом сфер с образцом.\n'
                    '4. Податливость станины при работе с LVDT автоматически обнулена (0.000), так как датчики меряют чистое сближение инденторов.',
                    style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 11, height: 1.45),
                  ),
                ],
              ),
            ),

          _sectionHeader('1. ПАСПОРТ ОБРАЗЦА И ПОРОДА'),
          Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _cipherCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Шифр пробы',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<String>(
                          value: _record.condition,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Сост.',
                            border: OutlineInputBorder(),
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'n', child: Text('n (ест.)', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: 'w', child: Text('w (вод.)', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: 'h', child: Text('h (сух.)', overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _record.condition = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: _record.lithotypeId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Литологический тип (БД упругих параметров)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: LithotypeDatabase.profiles
                        .map((p) => DropdownMenuItem(
                              value: p.id,
                              child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                            ))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _record.lithotypeId = val);
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          _sectionHeader('2. МЕТОДИКА ИСПЫТАНИЯ'),
          SegmentedButton<int>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment<int>(
                value: 2,
                label: Text('Пресс (осн.)', style: TextStyle(fontSize: 11.5)),
              ),
              ButtonSegment<int>(
                value: 0,
                label: Text('Инденторы', style: TextStyle(fontSize: 11.5)),
              ),
              ButtonSegment<int>(
                value: 1,
                label: Text('Протодьяконов', style: TextStyle(fontSize: 11.5)),
              ),
            ],
            selected: {_record.methodBranch},
            onSelectionChanged: (set) => setState(() => _record.methodBranch = set.first),
          ),
          const SizedBox(height: 12),

          if (_record.methodBranch == 0) ...[
            Card(
              color: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      activeColor: const Color(0xFF059669),
                      title: const Text(
                        'Внешние датчики LVDT (Канал 1 + Канал 2)',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
                      ),
                      subtitle: Text(
                        _record.useDualLvdtSensors
                            ? 'Включено: податливость станины = 0 (чистое сближение сфер)'
                            : 'Выключено: замер по траверсе с поправкой на жесткость рамы',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                      ),
                      value: _record.useDualLvdtSensors,
                      onChanged: (val) => setState(() => _record.useDualLvdtSensors = val),
                    ),
                    if (_record.useDualLvdtSensors)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment<bool>(
                              value: false,
                              label: Text('Среднее EVOTest', style: TextStyle(fontSize: 11)),
                            ),
                            ButtonSegment<bool>(
                              value: true,
                              label: Text('Кан. 1 и Кан. 2', style: TextStyle(fontSize: 11)),
                            ),
                          ],
                          selected: {_manualTwoChannels},
                          onSelectionChanged: (set) => setState(() => _manualTwoChannels = set.first),
                        ),
                      ),
                    const Divider(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _sphereRadiusCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Радиус сферы R (мм)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _record.useDualLvdtSensors
                              ? TextField(
                                  controller: _knownRcCtrl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  onChanged: (_) => setState(() {}),
                                  decoration: const InputDecoration(
                                    labelText: 'Ожид. Rc (МПа)',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                )
                              : TextField(
                                  controller: _complianceCtrl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  onChanged: (_) => setState(() {}),
                                  decoration: const InputDecoration(
                                    labelText: 'Податл. рамы (мм/кН)',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(8)),
                      child: Text(
                        'Рекомендуемые ступени: P₁ ≈ ${_record.recommendedP1Kn.toStringAsFixed(1)} кН, P₂ ≈ ${_record.recommendedP2Kn.toStringAsFixed(1)} кН',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF1D4ED8)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            for (int i = 0; i < _record.trials.length; i++)
              _buildTrialCard(i),

            TextButton.icon(
              onPressed: () => setState(() => _record.trials.add(IndentorTrial())),
              icon: const Icon(Icons.add_circle_outline),
              label: const Text('Добавить параллельный образец серии'),
            ),
          ] else if (_record.methodBranch == 1) ...[
            Card(
              color: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    TextField(
                      controller: _protoFCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Коэффициент крепости f (по Протодьяконову)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _rhoDCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Плотность скелета ρd (г/см³)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _rhoSCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Плотн. частиц ρs (${_record.lithotype.rhoSDefault})',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],

          if (_record.methodBranch == 2)
            Card(
              color: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Основной способ: ввод реальных показаний с пресса (ГОСТ 28985-91). '
                      'Инденторы, ультразвук и Протодьяконов — тестовые (сравнительные) методы.',
                      style: TextStyle(fontSize: 11, color: Color(0xFF64748B), height: 1.35),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _pressECtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'E, ГПа',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _pressE0Ctrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'E₀, ГПа',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _pressNuCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Коэф. Пуассона ν',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _pressMuCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Попереч. деформация μ',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

          const SizedBox(height: 16),

          _sectionHeader('3. РЕЗУЛЬТАТЫ РАСЧЁТА'),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _metricBox(
                        'Модуль упругости E',
                        eVal > 0 ? '${eVal.toStringAsFixed(2)} ГПа' : '—',
                        const Color(0xFF2563EB),
                        const Color(0xFFEFF6FF),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _metricBox(
                        'Модуль деформации E₀',
                        e0Val > 0 ? '${e0Val.toStringAsFixed(2)} ГПа' : '—',
                        const Color(0xFF059669),
                        const Color(0xFFECFDF5),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _metricBox(
                        'Коэф. Пуассона ν',
                        nuVal.toStringAsFixed(3),
                        const Color(0xFF0F172A),
                        const Color(0xFFF1F5F9),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _metricBox(
                        'Попереч. деф. μ',
                        muVal.toStringAsFixed(3),
                        const Color(0xFFEA580C),
                        const Color(0xFFFFF7ED),
                      ),
                    ),
                  ],
                ),
                if (nPct >= 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'Расчётная пористость образца: n = ${nPct.toStringAsFixed(1)}%',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                  ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () async {
                      await _save();
                      if (context.mounted) {
                        DeformationStorageService.exportCsv(context: context, record: _record);
                      }
                    },
                    icon: const Icon(Icons.table_view, size: 18),
                    label: const Text('Сохранить и выгрузить в Excel', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ],
      )
        ),
      ),
    );
  }

  Widget _buildTrialCard(int index) {
    final t = _record.trials[index];
    final skew = t.skewPercent;
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Образец #${index + 1}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                if (_record.trials.length > 1)
                  InkWell(
                    onTap: () => setState(() => _record.trials.removeAt(index)),
                    child: const Icon(Icons.close, size: 18, color: Color(0xFF94A3B8)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _numField(
                    'P₁ (кН)',
                    t.p1Kn,
                    (v) => setState(() => t.p1Kn = v),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _numField(
                    'P₂ (кН)',
                    t.p2Kn,
                    (v) => setState(() => t.p2Kn = v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_record.useDualLvdtSensors && _manualTwoChannels) ...[
              const Text('Показания LVDT при P₁ (мм):', style: TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: _numField('h₁ Кан.1', t.h1Ch1Mm ?? 0.0, (v) {
                      setState(() {
                        t.h1Ch1Mm = v;
                        _recalcTrialFromChannels(t);
                      });
                    }),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _numField('h₁ Кан.2', t.h1Ch2Mm ?? 0.0, (v) {
                      setState(() {
                        t.h1Ch2Mm = v;
                        _recalcTrialFromChannels(t);
                      });
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text('Показания LVDT при P₂ (мм):', style: TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: _numField('h₂ Кан.1', t.h2Ch1Mm ?? 0.0, (v) {
                      setState(() {
                        t.h2Ch1Mm = v;
                        _recalcTrialFromChannels(t);
                      });
                    }),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _numField('h₂ Кан.2', t.h2Ch2Mm ?? 0.0, (v) {
                      setState(() {
                        t.h2Ch2Mm = v;
                        _recalcTrialFromChannels(t);
                      });
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _numField('h₁ разгр. ср. (мм)', t.h1UnloadMm, (v) => setState(() => t.h1UnloadMm = v)),
              if (skew > 25.0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Внимание: перекос между датчиками ${skew.toStringAsFixed(0)}% (>25%). Проверьте центрирование куска.',
                    style: const TextStyle(fontSize: 11, color: Color(0xFFEA580C), fontWeight: FontWeight.w600),
                  ),
                ),
            ] else
              Row(
                children: [
                  Expanded(
                    child: _numField('h₁ (мм)', t.h1Mm, (v) => setState(() => t.h1Mm = v)),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _numField('h₂ (мм)', t.h2Mm, (v) => setState(() => t.h2Mm = v)),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _numField('h₁ разгр.', t.h1UnloadMm, (v) => setState(() => t.h1UnloadMm = v)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _numField(String label, double initial, ValueChanged<double> onChanged) {
    return TextFormField(
      initialValue: initial > 0 ? initial.toString() : '',
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
      onChanged: (v) => onChanged(double.tryParse(v.replaceAll(',', '.')) ?? 0.0),
    );
  }

  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF64748B), letterSpacing: 0.8),
      ),
    );
  }

  Widget _metricBox(String label, String value, Color accent, Color bg) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF475569), fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: accent)),
        ],
      ),
    );
  }
}

class CalibrationCompareScreen extends StatefulWidget {
  const CalibrationCompareScreen({super.key});

  @override
  State<CalibrationCompareScreen> createState() => _CalibrationCompareScreenState();
}

class _CalibrationCompareScreenState extends State<CalibrationCompareScreen> {
  String _lithotypeId = 'unknown_rock';
  final _cipherCtrl = TextEditingController(text: 'Калибр-1');
  final _dCtrl = TextEditingController();
  final _hCtrl = TextEditingController();
  final _massCtrl = TextEditingController();

  final _pressECtrl = TextEditingController();
  final _pressE0Ctrl = TextEditingController();
  final _pressNuCtrl = TextEditingController();
  final _pressMuCtrl = TextEditingController();

  final _tpCtrl = TextEditingController();
  final _tsCtrl = TextEditingController();

  final _rSphereCtrl = TextEditingController(text: '7.5');
  final _p1Ctrl = TextEditingController();
  final _p2Ctrl = TextEditingController();
  final _h1Ctrl = TextEditingController();
  final _h2Ctrl = TextEditingController();
  final _h1UnloadCtrl = TextEditingController();

  bool _twoChannels = false;
  final _h1Ch1Ctrl = TextEditingController();
  final _h1Ch2Ctrl = TextEditingController();
  final _h2Ch1Ctrl = TextEditingController();
  final _h2Ch2Ctrl = TextEditingController();

  @override
  void dispose() {
    _cipherCtrl.dispose();
    _dCtrl.dispose();
    _hCtrl.dispose();
    _massCtrl.dispose();
    _pressECtrl.dispose();
    _pressE0Ctrl.dispose();
    _pressNuCtrl.dispose();
    _pressMuCtrl.dispose();
    _tpCtrl.dispose();
    _tsCtrl.dispose();
    _rSphereCtrl.dispose();
    _p1Ctrl.dispose();
    _p2Ctrl.dispose();
    _h1Ctrl.dispose();
    _h2Ctrl.dispose();
    _h1UnloadCtrl.dispose();
    _h1Ch1Ctrl.dispose();
    _h1Ch2Ctrl.dispose();
    _h2Ch1Ctrl.dispose();
    _h2Ch2Ctrl.dispose();
    super.dispose();
  }

  double? _val(TextEditingController c) {
    final s = c.text.trim().replaceAll(',', '.');
    if (s.isEmpty) return null;
    return double.tryParse(s);
  }

  LithotypeProfile get _profile => LithotypeDatabase.getById(_lithotypeId);

  double get _rhoGcm3 {
    final d = _val(_dCtrl) ?? 0.0;
    final h = _val(_hCtrl) ?? 0.0;
    final m = _val(_massCtrl) ?? 0.0;
    if (d > 0 && h > 0 && m > 0) {
      final volCm3 = (math.pi * math.pow(d / 10.0, 2) / 4.0) * (h / 10.0);
      if (volCm3 > 0) return m / volCm3;
    }
    return _profile.rhoSDefault;
  }

  double? get _vpMs {
    final h = _val(_hCtrl) ?? 0.0;
    final tp = _val(_tpCtrl) ?? 0.0;
    if (h <= 0 || tp <= 0) return null;
    return (h / tp) * 1000.0;
  }

  double? get _vsMs {
    final h = _val(_hCtrl) ?? 0.0;
    final ts = _val(_tsCtrl) ?? 0.0;
    if (h <= 0 || ts <= 0) return null;
    return (h / ts) * 1000.0;
  }

  double? get _usNuDyn {
    final vp = _vpMs;
    final vs = _vsMs;
    if (vp == null || vs == null || vp <= vs * 1.15) return null;
    final vp2 = vp * vp;
    final vs2 = vs * vs;
    return (vp2 - 2.0 * vs2) / (2.0 * (vp2 - vs2));
  }

  double? get _usEDynGpa {
    final vp = _vpMs;
    final vs = _vsMs;
    if (vp == null || vs == null || vp <= vs * 1.15) return null;
    final rhoKgM3 = _rhoGcm3 * 1000.0;
    final vp2 = vp * vp;
    final vs2 = vs * vs;
    return (rhoKgM3 * vs2 * ((3.0 * vp2 - 4.0 * vs2) / (vp2 - vs2))) / 1e9;
  }

  double? get _effH1 {
    if (_twoChannels) {
      final c1 = _val(_h1Ch1Ctrl);
      final c2 = _val(_h1Ch2Ctrl);
      if (c1 != null && c2 != null) return (c1 + c2) / 2.0;
    }
    return _val(_h1Ctrl);
  }

  double? get _effH2 {
    if (_twoChannels) {
      final c1 = _val(_h2Ch1Ctrl);
      final c2 = _val(_h2Ch2Ctrl);
      if (c1 != null && c2 != null) return (c1 + c2) / 2.0;
    }
    return _val(_h2Ctrl);
  }

  Map<String, double>? get _indentorResult {
    final p1 = _val(_p1Ctrl) ?? 0.0;
    final p2 = _val(_p2Ctrl) ?? 0.0;
    final h1 = _effH1 ?? 0.0;
    final h2 = _effH2 ?? 0.0;
    final h1Unl = _val(_h1UnloadCtrl) ?? h1;
    final rMm = _val(_rSphereCtrl) ?? 7.5;

    final dpKn = p2 - p1;
    if (dpKn <= 0.05 || h2 <= h1 + 0.002) return null;

    final double nu = _val(_pressNuCtrl) ?? _profile.nu0;
    final double oneMinusNu2 = 1.0 - nu * nu;
    final double dpN = dpKn * 1000.0;

    final double dh0Half = (h2 - h1) / 2.0;
    final double e0Gpa = ((0.75 * dpN * oneMinusNu2) / (math.sqrt(rMm) * math.pow(dh0Half, 1.5))) / 1000.0;

    final double baseH = h1Unl > h1 ? h1Unl : h1;
    final double dhElHalf = ((h2 - baseH) > 0.002 ? (h2 - baseH) : (h2 - h1)) / 2.0;
    final double eGpa = ((0.75 * dpN * oneMinusNu2) / (math.sqrt(rMm) * math.pow(dhElHalf, 1.5))) / 1000.0;

    final double plasticShare = (eGpa > 0 && e0Gpa > 0) ? (1.0 - (e0Gpa / eGpa)).clamp(0.0, 0.55) : 0.0;
    final double mu = (nu + (0.50 - nu) * plasticShare).clamp(nu, 0.49);

    return {'E': eGpa, 'E0': e0Gpa, 'nu': nu, 'mu': mu};
  }

  String _diffBadge(double? testVal, double? pressVal) {
    if (testVal == null || pressVal == null || pressVal <= 0) return '—';
    final pct = ((testVal - pressVal) / pressVal) * 100.0;
    final sign = pct >= 0 ? '+' : '';
    return '$sign${pct.toStringAsFixed(1)}%';
  }

  Future<void> _exportComparisonCsv() async {
    final pE = _val(_pressECtrl);
    final pE0 = _val(_pressE0Ctrl);
    final pNu = _val(_pressNuCtrl);
    final pMu = _val(_pressMuCtrl);
    final usE = _usEDynGpa;
    final usNu = _usNuDyn;
    final ind = _indentorResult;

    final sb = StringBuffer();
    sb.write('СРАВНИТЕЛЬНЫЙ ПРОТОКОЛ ДЕФОРМАЦИОННЫХ ХАРАКТЕРИСТИК (1 ОБРАЗЕЦ)\r\n');
    sb.write('Образец;${_cipherCtrl.text};Порода;${_profile.name};Плотность, г/см3;${_rhoGcm3.toStringAsFixed(3)}\r\n');
    sb.write('\r\n');
    sb.write('Метод испытания;E, ГПа;Откл. E;E0, ГПа;Откл. E0;Коэф. Пуассона v;Попереч. деф. mu\r\n');
    sb.write(
      '1. Пресс ГОСТ 28985 (Эталон);'
      '${pE?.toStringAsFixed(2) ?? "-"};0.0%;'
      '${pE0?.toStringAsFixed(2) ?? "-"};0.0%;'
      '${pNu?.toStringAsFixed(3) ?? "-"};'
      '${pMu?.toStringAsFixed(3) ?? "-"}\r\n',
    );
    sb.write(
      '2. Сферические инденторы (LVDT);'
      '${ind?['E']?.toStringAsFixed(2) ?? "-"};${_diffBadge(ind?['E'], pE)};'
      '${ind?['E0']?.toStringAsFixed(2) ?? "-"};${_diffBadge(ind?['E0'], pE0)};'
      '${ind?['nu']?.toStringAsFixed(3) ?? "-"};'
      '${ind?['mu']?.toStringAsFixed(3) ?? "-"}\r\n',
    );
    sb.write(
      '3. Ультразвук ГОСТ 21153.7 (дин.);'
      '${usE?.toStringAsFixed(2) ?? "-"};${_diffBadge(usE, pE)};'
      '-;-;'
      '${usNu?.toStringAsFixed(3) ?? "-"};-\r\n',
    );

    if (pE != null && pE > 0 && usE != null && usE > 0) {
      sb.write('\r\nКалибровочный коэф. ультразвука k_дин = E_пресс / E_дин;${(pE / usE).toStringAsFixed(3)}\r\n');
    }
    if (pE != null && pE > 0 && ind != null && ind['E']! > 0) {
      sb.write('Калибровочный коэф. индентора k_инд = E_пресс / E_инд;${(pE / ind['E']!).toStringAsFixed(3)}\r\n');
    }

    final formatted = 'sep=;\r\n${sb.toString()}';
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(formatted)];
    final filename = 'Калибровка_${_cipherCtrl.text.replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_')}.csv';

    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    File? file;
    try {
      if (isDesktop) {
        final savePath = await FilePicker.platform.saveFile(
          dialogTitle: 'Сохранить сравнение методов (CSV)',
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

    if (mounted) {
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

  @override
  Widget build(BuildContext context) {
    final pE = _val(_pressECtrl);
    final pE0 = _val(_pressE0Ctrl);
    final pNu = _val(_pressNuCtrl);
    final pMu = _val(_pressMuCtrl);
    final usE = _usEDynGpa;
    final usNu = _usNuDyn;
    final ind = _indentorResult;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Сравнение методов (1 образец)'),
        actions: [
          IconButton(
            icon: const Icon(Icons.file_download_outlined, color: Color(0xFF2563EB)),
            tooltip: 'Выгрузить сравнение в Excel',
            onPressed: _exportComparisonCsv,
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(12)),
            child: const Text(
              'Порядок на одном цилиндре:\n'
              '1) Ультразвук (не разрушает) → 2) Пресс до 0.4–0.5 Rc в упругой зоне → 3) Сферические инденторы до скола.',
              style: TextStyle(fontSize: 11, color: Color(0xFF1E40AF), fontWeight: FontWeight.w600, height: 1.4),
            ),
          ),

          _sectionTitle('0. ОБРАЗЕЦ И ГЕОМЕТРИЯ'),
          Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _cipherCtrl,
                          decoration: const InputDecoration(labelText: 'Шифр образца', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<String>(
                          value: _lithotypeId,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Порода', border: OutlineInputBorder(), isDense: true),
                          items: LithotypeDatabase.profiles
                              .map((p) => DropdownMenuItem(
                                    value: p.id,
                                    child: Text(p.name.split('/').first.trim(), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _lithotypeId = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: _numBox('d, мм', _dCtrl)),
                      const SizedBox(width: 6),
                      Expanded(child: _numBox('h, мм', _hCtrl)),
                      const SizedBox(width: 6),
                      Expanded(child: _numBox('Масса, г', _massCtrl)),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Плотность для расчёта: ρ = ${_rhoGcm3.toStringAsFixed(3)} г/см³',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          _sectionTitle('1. ЭТАЛОН — ПРЕСС (ГОСТ 28985-91)'),
          Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: _numBox('E пресс, ГПа', _pressECtrl)),
                      const SizedBox(width: 8),
                      Expanded(child: _numBox('E₀ пресс, ГПа', _pressE0Ctrl)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: _numBox('Коэф. Пуассона ν', _pressNuCtrl)),
                      const SizedBox(width: 8),
                      Expanded(child: _numBox('Попереч. деф. μ', _pressMuCtrl)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          _sectionTitle('2. СФЕРИЧЕСКИЕ ИНДЕНТОРЫ (2 ДАТЧИКА LVDT)'),
          Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: _numBox('R сферы, мм', _rSphereCtrl)),
                      const SizedBox(width: 6),
                      Expanded(child: _numBox('P₁, кН', _p1Ctrl)),
                      const SizedBox(width: 6),
                      Expanded(child: _numBox('P₂, кН', _p2Ctrl)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<bool>(value: false, label: Text('Среднее EVOTest', style: TextStyle(fontSize: 11))),
                      ButtonSegment<bool>(value: true, label: Text('Кан. 1 и Кан. 2', style: TextStyle(fontSize: 11))),
                    ],
                    selected: {_twoChannels},
                    onSelectionChanged: (s) => setState(() => _twoChannels = s.first),
                  ),
                  const SizedBox(height: 8),
                  if (!_twoChannels)
                    Row(
                      children: [
                        Expanded(child: _numBox('h₁, мм', _h1Ctrl)),
                        const SizedBox(width: 6),
                        Expanded(child: _numBox('h₂, мм', _h2Ctrl)),
                        const SizedBox(width: 6),
                        Expanded(child: _numBox('h₁ разгр.', _h1UnloadCtrl)),
                      ],
                    )
                  else ...[
                    Row(
                      children: [
                        Expanded(child: _numBox('h₁ Кан.1', _h1Ch1Ctrl)),
                        const SizedBox(width: 6),
                        Expanded(child: _numBox('h₁ Кан.2', _h1Ch2Ctrl)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(child: _numBox('h₂ Кан.1', _h2Ch1Ctrl)),
                        const SizedBox(width: 6),
                        Expanded(child: _numBox('h₂ Кан.2', _h2Ch2Ctrl)),
                        const SizedBox(width: 6),
                        Expanded(child: _numBox('h₁ разгр.', _h1UnloadCtrl)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          _sectionTitle('3. УЛЬТРАЗВУК (ГОСТ 21153.7-75)'),
          Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: _numBox('tp (прод.), мкс', _tpCtrl)),
                      const SizedBox(width: 8),
                      Expanded(child: _numBox('ts (попер.), мкс', _tsCtrl)),
                    ],
                  ),
                  if (_vpMs != null || _vsMs != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Vp = ${_vpMs?.toStringAsFixed(0) ?? "—"} м/с  |  Vs = ${_vsMs?.toStringAsFixed(0) ?? "—"} м/с',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          _sectionTitle('4. СВОДКА СРАВНЕНИЯ И ПОПРАВОЧНЫЕ КОЭФФИЦИЕНТЫ'),
          Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columnSpacing: 14,
                      headingRowHeight: 34,
                      dataRowMinHeight: 36,
                      dataRowMaxHeight: 40,
                      columns: const [
                        DataColumn(label: Text('Метод', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                        DataColumn(label: Text('E, ГПа', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                        DataColumn(label: Text('ΔE', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                        DataColumn(label: Text('E₀, ГПа', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                        DataColumn(label: Text('ν', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                        DataColumn(label: Text('μ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                      ],
                      rows: [
                        DataRow(cells: [
                          const DataCell(Text('Пресс (эталон)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                          DataCell(Text(pE?.toStringAsFixed(2) ?? '—', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                          const DataCell(Text('0%', style: TextStyle(fontSize: 11, color: Color(0xFF059669)))),
                          DataCell(Text(pE0?.toStringAsFixed(2) ?? '—', style: const TextStyle(fontSize: 11))),
                          DataCell(Text(pNu?.toStringAsFixed(3) ?? '—', style: const TextStyle(fontSize: 11))),
                          DataCell(Text(pMu?.toStringAsFixed(3) ?? '—', style: const TextStyle(fontSize: 11))),
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Инденторы LVDT', style: TextStyle(fontSize: 11))),
                          DataCell(Text(ind?['E']?.toStringAsFixed(2) ?? '—', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: Color(0xFF2563EB)))),
                          DataCell(Text(_diffBadge(ind?['E'], pE), style: const TextStyle(fontSize: 11))),
                          DataCell(Text(ind?['E0']?.toStringAsFixed(2) ?? '—', style: const TextStyle(fontSize: 11))),
                          DataCell(Text(ind?['nu']?.toStringAsFixed(3) ?? '—', style: const TextStyle(fontSize: 11))),
                          DataCell(Text(ind?['mu']?.toStringAsFixed(3) ?? '—', style: const TextStyle(fontSize: 11))),
                        ]),
                        DataRow(cells: [
                          const DataCell(Text('Ультразвук (дин.)', style: TextStyle(fontSize: 11))),
                          DataCell(Text(usE?.toStringAsFixed(2) ?? '—', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: Color(0xFFEA580C)))),
                          DataCell(Text(_diffBadge(usE, pE), style: const TextStyle(fontSize: 11))),
                          const DataCell(Text('—', style: TextStyle(fontSize: 11))),
                          DataCell(Text(usNu?.toStringAsFixed(3) ?? '—', style: const TextStyle(fontSize: 11))),
                          const DataCell(Text('—', style: TextStyle(fontSize: 11))),
                        ]),
                      ],
                    ),
                  ),
                  if (pE != null && pE > 0 && ind != null && ind['E']! > 0) ...[
                    const Divider(height: 16),
                    Text(
                      'Калибровочный множитель индентора (E_пресс / E_инд): ${(pE / ind['E']!).toStringAsFixed(3)}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF2563EB)),
                    ),
                  ],
                  if (pE != null && pE > 0 && usE != null && usE > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Переводной коэф. ультразвука (E_пресс / E_дин): ${(pE / usE).toStringAsFixed(3)}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFEA580C)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      )
        ),
      ),
    );
  }

  Widget _numBox(String label, TextEditingController ctrl) {
    return TextField(
      controller: ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF64748B), letterSpacing: 0.8),
      ),
    );
  }
}
