import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'lithotype_db.dart';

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

  // 1. Эталон: Пресс (ГОСТ 28985-91)
  final _pressECtrl = TextEditingController();
  final _pressE0Ctrl = TextEditingController();
  final _pressNuCtrl = TextEditingController();
  final _pressMuCtrl = TextEditingController();

  // 2. Ультразвук (ГОСТ 21153.7-75)
  final _tpCtrl = TextEditingController();
  final _tsCtrl = TextEditingController();

  // 3. Сферические инденторы (ГОСТ 24941 / ГОСТ Р 59958)
  final _rSphereCtrl = TextEditingController(text: '7.5');
  final _p1Ctrl = TextEditingController();
  final _p2Ctrl = TextEditingController();
  final _h1Ctrl = TextEditingController();
  final _h2Ctrl = TextEditingController();
  final _h1UnloadCtrl = TextEditingController();

  // Раздельные каналы LVDT (опционально)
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

  /// Плотность образца, г/см3 (по массе и размерам или из БД литотипа)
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

  // --- Расчеты Ультразвука ---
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

  // --- Расчеты Инденторов ---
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
    sb.write('Сравнение методов деформационных характеристик (1 образец)\r\n');
    sb.write('Образец;${_cipherCtrl.text};Порода;${_profile.name};Плотность, г/см3;${_rhoGcm3.toStringAsFixed(3)}\r\n');
    sb.write('\r\n');
    sb.write('Метод испытания;E, ГПа;Откл. E;E0, ГПа;Откл. E0;Коэф. Пуассона v;Попер. деф. mu\r\n');
    sb.write(
      '1. Пресс ГОСТ 28985 (эталон);'
      '${pE?.toStringAsFixed(2) ?? "-"};0.0%;'
      '${pE0?.toStringAsFixed(2) ?? "-"};0.0%;'
      '${pNu?.toStringAsFixed(3) ?? "-"};'
      '${pMu?.toStringAsFixed(3) ?? "-"}\r\n',
    );
    sb.write(
      '2. Плоские инденторы (LVDT);'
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
      sb.write('\r\nКалибровка коэф. ультразвука k_уз = E_пресс / E_дин;${(pE / usE).toStringAsFixed(3)}\r\n');
    }
    if (pE != null && pE > 0 && ind != null && ind['E']! > 0) {
      sb.write('Калибровка коэф. индентор k_инд = E_пресс / E_инд;${(pE / ind['E']!).toStringAsFixed(3)}\r\n');
    }

    final formatted = 'sep=;\r\n${sb.toString()}';
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(formatted)];
    final filename = 'Сравнение_${_cipherCtrl.text.replaceAll(RegExp(r'[^\w\d\u0400-\u04FF-]'), '_')}.csv';

    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    File file;
    try {
      if (isDesktop) {
        final savePath = await FilePicker.platform.saveFile(
          dialogTitle: 'Сохранить сравнение методов',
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
          content: Text('Сравнение сохранено:\n${file.path}'),
          action: SnackBarAction(
            label: 'Поделиться',
            textColor: Colors.white,
            onPressed: () => Share.shareXFiles([XFile(file.path)]),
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
      body: ListView(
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
