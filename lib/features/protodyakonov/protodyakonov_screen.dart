import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../deformation/lithotype_db.dart';

/// Один образец в серии по Протодьяконову (навеска 40–60 г — ориентир)
class ProtoSpecimen {
  String label;
  int dropsN;           // Количество ударов n
  double dustHeightMm;  // Высота столбика пыли l, мм

  ProtoSpecimen({
    required this.label,
    this.dropsN = 7,
    this.dustHeightMm = 0.0,
  });

  bool get isValid => dropsN > 0 && dustHeightMm > 0;

  /// Удельная высота столбика пыли на 1 удар: l / n (мм/уд.)
  double get heightPerDropMm => dropsN > 0 ? dustHeightMm / dropsN : 0.0;

  /// Коэффициент крепости f (при стандартном объемомере Ø 23 мм и гире 2.4 кг / 600 мм: f = 20 * n / l)
  double get strengthCoeffF => isValid ? (20.0 * dropsN) / dustHeightMm : 0.0;

  double estimatedRcMpa(double softeningFactor, bool isWaterSaturated) {
    final f = strengthCoeffF;
    if (f <= 0) return 0.0;
    double rc = f * 10.0;
    if (isWaterSaturated) rc *= softeningFactor;
    return rc;
  }

  Map<String, dynamic> toJson() => {
        'label': label,
        'dropsN': dropsN,
        'dustHeightMm': dustHeightMm,
      };

  factory ProtoSpecimen.fromJson(Map<String, dynamic> json) => ProtoSpecimen(
        label: json['label'] as String? ?? 'Образец',
        dropsN: (json['dropsN'] as num?)?.toInt() ?? 7,
        dustHeightMm: (json['dustHeightMm'] as num?)?.toDouble() ??
            (json['totalDustHeightMm'] as num?)?.toDouble() ??
            0.0,
      );
}

class ProtodyakonovRecord {
  final String id;
  final String date;
  String cipher;
  String lithotypeId;
  String condition; // 'h', 'n', 'w'
  List<ProtoSpecimen> specimens;

  ProtodyakonovRecord({
    required this.id,
    required this.date,
    this.cipher = '',
    this.lithotypeId = 'unknown_rock',
    this.condition = 'n',
    List<ProtoSpecimen>? specimens,
  }) : specimens = specimens ??
            [
              ProtoSpecimen(label: 'Образец 1'),
              ProtoSpecimen(label: 'Образец 2'),
              ProtoSpecimen(label: 'Образец 3'),
              ProtoSpecimen(label: 'Образец 4'),
            ];

  LithotypeProfile get lithotype => LithotypeDatabase.getById(lithotypeId);

  List<ProtoSpecimen> get validSpecimens => specimens.where((s) => s.isValid).toList();

  double get avgHeightPerDropMm {
    final valid = validSpecimens;
    if (valid.isEmpty) return 0.0;
    return valid.map((s) => s.heightPerDropMm).reduce((a, b) => a + b) / valid.length;
  }

  double get avgStrengthF {
    final valid = validSpecimens;
    if (valid.isEmpty) return 0.0;
    return valid.map((s) => s.strengthCoeffF).reduce((a, b) => a + b) / valid.length;
  }

  double get avgRcMpa {
    final f = avgStrengthF;
    if (f <= 0) return 0.0;
    double rc = f * 10.0;
    if (condition == 'w') rc *= lithotype.softeningFactor;
    return rc;
  }

  double get variationPercent {
    final valid = validSpecimens;
    if (valid.length < 2) return 0.0;
    final mean = avgStrengthF;
    if (mean <= 0) return 0.0;
    double sqSum = 0.0;
    for (final s in valid) {
      sqSum += math.pow(s.strengthCoeffF - mean, 2);
    }
    final stdDev = math.sqrt(sqSum / (valid.length - 1));
    return (stdDev / mean) * 100.0;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'cipher': cipher,
        'lithotypeId': lithotypeId,
        'condition': condition,
        'specimens': specimens.map((e) => e.toJson()).toList(),
      };

  factory ProtodyakonovRecord.fromJson(Map<String, dynamic> json) => ProtodyakonovRecord(
        id: json['id'] as String? ?? '',
        date: json['date'] as String? ?? '',
        cipher: json['cipher'] as String? ?? '',
        lithotypeId: json['lithotypeId'] as String? ?? 'unknown_rock',
        condition: json['condition'] as String? ?? 'n',
        specimens: (json['specimens'] as List<dynamic>?)
            ?.map((e) => ProtoSpecimen.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class ProtoStorageService {
  static const String _key = 'rockarea_protodyakonov_records_v3';

  static Future<List<ProtodyakonovRecord>> getRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => ProtodyakonovRecord.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveRecord(ProtodyakonovRecord record) async {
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
    required ProtodyakonovRecord record,
  }) async {
    final sb = StringBuffer();
    sb.write('ВЕДОМОСТЬ ПО ПРОТОДЬЯКОНОВУ (ГОСТ 21153.1-75)\r\n');
    sb.write('Шифр пробы;${record.cipher.isNotEmpty ? record.cipher : record.id};Дата;${record.date}\r\n');
    sb.write('Литотип;${record.lithotype.name};Состояние;${record.condition}\r\n');
    sb.write('\r\n');
    sb.write(
      'Образец;'
      'Ударов n;'
      'Высота столбика l, мм;'
      'l / n, мм/уд.;'
      'Коэф. крепости f;'
      'Rc, МПа\r\n',
    );

    for (final sp in record.specimens) {
      final rc = sp.estimatedRcMpa(record.lithotype.softeningFactor, record.condition == 'w');
      sb.write(
        '${sp.label};'
        '${sp.dropsN};'
        '${sp.dustHeightMm.toStringAsFixed(1)};'
        '${sp.heightPerDropMm.toStringAsFixed(2)};'
        '${sp.strengthCoeffF.toStringAsFixed(2)};'
        '${rc.toStringAsFixed(1)}\r\n',
      );
    }

    sb.write('\r\nСреднее l/n, мм/уд.;${record.avgHeightPerDropMm.toStringAsFixed(2)};Средний f;${record.avgStrengthF.toStringAsFixed(2)};Средний Rc, МПа;${record.avgRcMpa.toStringAsFixed(1)}\r\n');

    final formatted = 'sep=;\r\n${sb.toString()}';
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(formatted)];
    final safeCipher = (record.cipher.isNotEmpty ? record.cipher : record.id)
        .replaceAll(RegExp(r'[^\w\dА-Яа-я]'), '_');
    final filename = 'Протодьяконов_$safeCipher.csv';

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
          content: Text('Ведомость сохранена в Загрузки:\n${file.path}'),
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

class ProtodyakonovModuleScreen extends StatefulWidget {
  const ProtodyakonovModuleScreen({super.key});

  @override
  State<ProtodyakonovModuleScreen> createState() => _ProtodyakonovModuleScreenState();
}

class _ProtodyakonovModuleScreenState extends State<ProtodyakonovModuleScreen> {
  List<ProtodyakonovRecord> _records = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await ProtoStorageService.getRecords();
    if (mounted) {
      setState(() {
        _records = list;
        _loading = false;
      });
    }
  }

  Future<void> _openEditor([ProtodyakonovRecord? record]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProtodyakonovEditorScreen(existingRecord: record)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Метод Протодьяконова'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFFF97316),
        foregroundColor: Colors.white,
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.add),
        label: const Text('Новая проба', style: TextStyle(fontWeight: FontWeight.bold)),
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
                          decoration: const BoxDecoration(color: Color(0xFFFFF7ED), shape: BoxShape.circle),
                          child: const Icon(Icons.hardware, size: 42, color: Color(0xFFF97316)),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Нет проб на копре',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Навеска 40–60 г (ориентир), вводим высоту столбика l (мм) и число ударов n.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFF97316),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () => _openEditor(),
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Создать пробу', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                  itemCount: _records.length,
                  itemBuilder: (context, idx) {
                    final r = _records[idx];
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
                                      color: const Color(0xFFFFF7ED),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'l/n = ${r.avgHeightPerDropMm.toStringAsFixed(2)} • f = ${r.avgStrengthF.toStringAsFixed(2)}',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFEA580C)),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFF94A3B8)),
                                    onPressed: () async {
                                      await ProtoStorageService.deleteRecord(r.id);
                                      _load();
                                    },
                                  ),
                                ],
                              ),
                              Text(
                                '${r.lithotype.name} • Образцов: ${r.validSpecimens.length}/${r.specimens.length} • ${r.date}',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Средний Rc = ${r.avgRcMpa.toStringAsFixed(1)} МПа',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF059669)),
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

class ProtodyakonovEditorScreen extends StatefulWidget {
  final ProtodyakonovRecord? existingRecord;
  const ProtodyakonovEditorScreen({super.key, this.existingRecord});

  @override
  State<ProtodyakonovEditorScreen> createState() => _ProtodyakonovEditorScreenState();
}

class _ProtodyakonovEditorScreenState extends State<ProtodyakonovEditorScreen> {
  late ProtodyakonovRecord _record;
  late TextEditingController _cipherCtrl;
  late TextEditingController _allDropsCtrl;

  List<TextEditingController> _heightCtrls = [];
  List<TextEditingController> _dropsCtrls = [];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    _record = widget.existingRecord ??
        ProtodyakonovRecord(
          id: 'Проба #${now.millisecondsSinceEpoch.toString().substring(8)}',
          date: dateStr,
        );

    _cipherCtrl = TextEditingController(text: _record.cipher);
    final initialDrops = _record.specimens.isNotEmpty ? _record.specimens.first.dropsN : 7;
    _allDropsCtrl = TextEditingController(text: initialDrops.toString());
    _rebuildRowControllers();
  }

  void _rebuildRowControllers() {
    for (final c in _heightCtrls) {
      c.dispose();
    }
    for (final c in _dropsCtrls) {
      c.dispose();
    }
    _heightCtrls = _record.specimens
        .map((sp) => TextEditingController(text: sp.dustHeightMm > 0 ? sp.dustHeightMm.toString() : ''))
        .toList();
    _dropsCtrls = _record.specimens
        .map((sp) => TextEditingController(text: sp.dropsN > 0 ? sp.dropsN.toString() : ''))
        .toList();
  }

  @override
  void dispose() {
    _cipherCtrl.dispose();
    _allDropsCtrl.dispose();
    for (final c in _heightCtrls) {
      c.dispose();
    }
    for (final c in _dropsCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _applyDropsToAll(int drops) {
    if (drops <= 0) return;
    setState(() {
      for (int i = 0; i < _record.specimens.length; i++) {
        _record.specimens[i].dropsN = drops;
        if (i < _dropsCtrls.length) {
          _dropsCtrls[i].text = drops.toString();
        }
      }
    });
  }

  void _addSpecimen() {
    final defaultDrops = int.tryParse(_allDropsCtrl.text.trim()) ?? 7;
    setState(() {
      _record.specimens.add(
        ProtoSpecimen(
          label: 'Образец ${_record.specimens.length + 1}',
          dropsN: defaultDrops > 0 ? defaultDrops : 7,
        ),
      );
      _rebuildRowControllers();
    });
  }

  Future<void> _save() async {
    _record.cipher = _cipherCtrl.text.trim();
    await ProtoStorageService.saveRecord(_record);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Color(0xFF059669), content: Text('Проба сохранена!')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _record.cipher = _cipherCtrl.text.trim();
    final avgLn = _record.avgHeightPerDropMm;
    final avgF = _record.avgStrengthF;
    final avgRc = _record.avgRcMpa;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text(_record.cipher.isNotEmpty ? _record.cipher : 'Протодьяконов'),
        actions: [
          IconButton(
            icon: const Icon(Icons.save_outlined, color: Color(0xFF2563EB)),
            onPressed: _save,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          // Паспорт + общее число ударов (применяется ко всем разом)
          Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Навеска 40–60 г (ориентир). Введите высоту столбика l и удары n.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _cipherCtrl,
                          textInputAction: TextInputAction.next,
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
                          value: _record.lithotypeId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Порода',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: LithotypeDatabase.profiles
                              .map((p) => DropdownMenuItem(
                                    value: p.id,
                                    child: Text(p.name.split('/').first.trim(),
                                        overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                                  ))
                              .toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _record.lithotypeId = val);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      SizedBox(
                        width: 130,
                        child: TextField(
                          controller: _allDropsCtrl,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Ударов (всем)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (v) {
                            final n = int.tryParse(v.trim());
                            if (n != null && n > 0) _applyDropsToAll(n);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFF97316),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: () {
                          final n = int.tryParse(_allDropsCtrl.text.trim());
                          if (n != null && n > 0) _applyDropsToAll(n);
                        },
                        child: const Text('Ко всем', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Строки образцов: высота столбика l и удары n
          for (int i = 0; i < _record.specimens.length; i++)
            _buildSpecimenCard(i),

          TextButton.icon(
            onPressed: _addSpecimen,
            icon: const Icon(Icons.add_circle_outline),
            label: const Text('Добавить образец'),
          ),
          const SizedBox(height: 12),

          // Итог по пробе
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ИТОГ ПО ПРОБЕ',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF64748B), letterSpacing: 0.8),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _metricBox(
                        'Среднее l / n',
                        avgLn > 0 ? '${avgLn.toStringAsFixed(2)} мм/уд.' : '—',
                        const Color(0xFF0F172A),
                        const Color(0xFFF1F5F9),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _metricBox(
                        'Коэф. f',
                        avgF > 0 ? avgF.toStringAsFixed(2) : '—',
                        const Color(0xFFEA580C),
                        const Color(0xFFFFF7ED),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _metricBox(
                        'Rc',
                        avgRc > 0 ? '${avgRc.toStringAsFixed(1)} МПа' : '—',
                        const Color(0xFF2563EB),
                        const Color(0xFFEFF6FF),
                      ),
                    ),
                  ],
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
                    onPressed: avgLn > 0
                        ? () async {
                            await _save();
                            if (context.mounted) {
                              ProtoStorageService.exportCsv(context: context, record: _record);
                            }
                          }
                        : null,
                    icon: const Icon(Icons.table_view, size: 18),
                    label: const Text('Сохранить и выгрузить в Excel', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpecimenCard(int index) {
    final sp = _record.specimens[index];
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                Text(sp.label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A))),
                const Spacer(),
                if (sp.isValid)
                  Text(
                    'l/n = ${sp.heightPerDropMm.toStringAsFixed(2)} • f = ${sp.strengthCoeffF.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669)),
                  ),
                if (_record.specimens.length > 1)
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(Icons.close, size: 16, color: Color(0xFF94A3B8)),
                    onPressed: () {
                      setState(() {
                        _record.specimens.removeAt(index);
                        _rebuildRowControllers();
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _heightCtrls[index],
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Высота l, мм',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) {
                      setState(() {
                        sp.dustHeightMm = double.tryParse(v.replaceAll(',', '.')) ?? 0.0;
                      });
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _dropsCtrls[index],
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Ударов n',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) {
                      setState(() {
                        sp.dropsN = int.tryParse(v.trim()) ?? 0;
                      });
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _metricBox(String label, String value, Color accent, Color bg) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF475569), fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: accent)),
        ],
      ),
    );
  }
}
