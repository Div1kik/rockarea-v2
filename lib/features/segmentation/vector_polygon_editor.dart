import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import '../../core/a4_detector.dart';
import '../../core/archive_service.dart';
import '../../core/contour_detector.dart';
import '../../core/polygon_math.dart';
import '../strength/strength_calculator_sheet.dart';

class _HistoryItem {
  final List<SamplePolygon> polygons;
  final int activeIndex;
  _HistoryItem({required this.polygons, required this.activeIndex});
}

class VectorPolygonEditor extends StatefulWidget {
  final String imagePath;
  final bool returnSamplesMode;

  const VectorPolygonEditor({
    super.key,
    required this.imagePath,
    this.returnSamplesMode = false,
  });

  @override
  State<VectorPolygonEditor> createState() => _VectorPolygonEditorState();
}

class _VectorPolygonEditorState extends State<VectorPolygonEditor> {
  final GlobalKey _canvasKey = GlobalKey();
  final TransformationController _transformController = TransformationController();

  List<SamplePolygon> _polygons = [];
  final List<_HistoryItem> _history = [];
  final Map<int, SampleStrengthData> _strengthDataMap = {};

  int _activePolygonIndex = -1;
  int _activePointIndex = -1;

  bool _isA4CalibMode = false;
  bool _isLassoMode = false;
  bool _isEraserMode = false;
  double _eraserRadius = 16.0;

  final List<Offset> _lassoPoints = [];
  final List<Offset> _eraserStroke = [];

  List<Offset> _a4Corners = [];

  bool _isDraggingWholeObject = false;
  Offset? _lastLocalTouch;
  Offset? _targetNodeLocal;

  img.Image? _decodedImage;
  bool _isProcessing = false;

  double _pixelsPerCm2 = 520.0;
  static const double _edgeHitThreshold = 18.0;

  int _pointerCount = 0;
  bool _isPanningOrZooming = false;
  Offset? _tapDownPosition;

  @override
  void initState() {
    super.initState();
    _loadImageAndCalibrate();
  }

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  Future<void> _loadImageAndCalibrate() async {
    final bytes = await File(widget.imagePath).readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (mounted && decoded != null) {
      final detectedCorners = A4Detector.detectA4Corners(decoded);
      setState(() {
        _decodedImage = decoded;
        _a4Corners = detectedCorners;
      });
    }
  }

  Future<void> _requestExit() async {
    if (_polygons.isEmpty) {
      Navigator.of(context).pop();
      return;
    }

    final bool? shouldExit = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) {
        return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Color(0xFFF97316), size: 24),
              SizedBox(width: 8),
              Text(
                'Завершить разметку?',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A)),
              ),
            ],
          ),
          content: const Text(
            'Все не сохраненные контуры и площади текущей серии будут утеряны. Вы действительно хотите выйти?',
            style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Остаться', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF64748B))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Выйти', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (shouldExit == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  void _saveToHistory() {
    final snapshot = _polygons.map((poly) {
      return SamplePolygon(id: poly.id, points: List<Offset>.from(poly.points));
    }).toList();

    _history.add(_HistoryItem(polygons: snapshot, activeIndex: _activePolygonIndex));
    if (_history.length > 25) _history.removeAt(0);
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() {
      final item = _history.removeLast();
      _polygons = item.polygons;
      _activePolygonIndex = item.activeIndex.clamp(-1, _polygons.length - 1);
      _activePointIndex = -1;
      _isDraggingWholeObject = false;
    });
  }

  void _recalculateScale(Size canvasSize) {
    if (_a4Corners.length < 4) return;
    final screenCorners = _a4Corners.map((p) => Offset(p.dx * canvasSize.width, p.dy * canvasSize.height)).toList();
    final a4PxArea = PolygonMath.computeShoelaceArea(screenCorners);
    if (a4PxArea > 1000) {
      _pixelsPerCm2 = a4PxArea / A4Detector.a4PhysicalAreaCm2;
    }
  }

  void _toggleA4Calibration() {
    setState(() {
      _isA4CalibMode = !_isA4CalibMode;
      if (_isA4CalibMode) {
        _isLassoMode = false;
        _isEraserMode = false;
        _activePointIndex = -1;
        _activePolygonIndex = -1;
        _isDraggingWholeObject = false;
        _targetNodeLocal = null;
        _lassoPoints.clear();
        _eraserStroke.clear();
        _transformController.value = Matrix4.identity();
      }
    });
  }

  Future<void> _autoDetectA4() async {
    var decoded = _decodedImage;
    if (decoded == null) {
      final bytes = await File(widget.imagePath).readAsBytes();
      decoded = img.decodeImage(bytes);
      if (decoded == null) return;
    }
    final corners = A4Detector.detectA4Corners(decoded);
    if (!mounted) return;
    setState(() {
      _decodedImage = decoded;
      _a4Corners = corners;
    });
  }

  void _resetA4Frame() {
    setState(() {
      _a4Corners = const [
        Offset(0.06, 0.05),
        Offset(0.94, 0.05),
        Offset(0.94, 0.95),
        Offset(0.06, 0.95),
      ];
    });
  }

  Size _getCurrentCanvasSize() {
    final RenderBox? box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size.width > 0 && box.size.height > 0) {
      return box.size;
    }
    return const Size(1.0, 1.0);
  }

  double _computePolygonAreaCm2(List<Offset> polyPoints, [Size? explicitCanvasSize]) {
    final Size canvasSize = explicitCanvasSize ?? _getCurrentCanvasSize();
    final screenA4 = _a4Corners
        .map((p) => Offset(p.dx * canvasSize.width, p.dy * canvasSize.height))
        .toList();

    return PolygonMath.computeCorrectedAreaCm2(
      polygonPoints: polyPoints,
      a4ScreenCorners: screenA4,
      fallbackPixelsPerCm2: _pixelsPerCm2,
    );
  }

  Offset? _screenToCanvas(Offset screenPos) {
    final RenderBox? box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final Offset local = box.globalToLocal(screenPos);
    return Offset(local.dx.clamp(0.0, box.size.width), local.dy.clamp(0.0, box.size.height));
  }

  Offset? _findIntersection(Offset p1, Offset p2, Offset p3, Offset p4) {
    final double d = (p2.dx - p1.dx) * (p4.dy - p3.dy) - (p2.dy - p1.dy) * (p4.dx - p3.dx);
    if (d.abs() < 1e-9) return null;

    final double u = ((p3.dx - p1.dx) * (p4.dy - p3.dy) - (p3.dy - p1.dy) * (p4.dx - p3.dx)) / d;
    final double v = ((p3.dx - p1.dx) * (p2.dy - p1.dy) - (p3.dy - p1.dy) * (p2.dx - p1.dx)) / d;

    if (u >= 0.0 && u <= 1.0 && v >= 0.0 && v <= 1.0) {
      return Offset(p1.dx + u * (p2.dx - p1.dx), p1.dy + u * (p2.dy - p1.dy));
    }
    return null;
  }

  void _applyEraserCut() {
    if (_eraserStroke.length < 2 || _activePolygonIndex == -1) return;
    final poly = _polygons[_activePolygonIndex];
    if (poly.points.length < 4) return;

    final Offset cutStart = _eraserStroke.first;
    final Offset cutEnd = _eraserStroke.last;

    int edge1 = -1;
    Offset? inter1;
    int edge2 = -1;
    Offset? inter2;

    for (int i = 0; i < poly.points.length; i++) {
      final pA = poly.points[i];
      final pB = poly.points[(i + 1) % poly.points.length];
      final inter = _findIntersection(cutStart, cutEnd, pA, pB);

      if (inter != null) {
        if (edge1 == -1) {
          edge1 = i;
          inter1 = inter;
        } else if (edge2 == -1 && i != edge1) {
          edge2 = i;
          inter2 = inter;
          break;
        }
      }
    }

    if (inter1 != null && inter2 != null && edge1 != -1 && edge2 != -1) {
      _saveToHistory();

      final List<Offset> opt1 = [];
      opt1.add(inter1);
      for (int i = (edge1 + 1) % poly.points.length; i != (edge2 + 1) % poly.points.length; i = (i + 1) % poly.points.length) {
        opt1.add(poly.points[i]);
      }
      opt1.add(inter2);

      final List<Offset> opt2 = [];
      opt2.add(inter2);
      for (int i = (edge2 + 1) % poly.points.length; i != (edge1 + 1) % poly.points.length; i = (i + 1) % poly.points.length) {
        opt2.add(poly.points[i]);
      }
      opt2.add(inter1);

      final area1 = PolygonMath.computeShoelaceArea(opt1);
      final area2 = PolygonMath.computeShoelaceArea(opt2);

      setState(() {
        poly.points = (area1 >= area2) ? opt1 : opt2;
      });
      return;
    }

    _saveToHistory();
    final List<Offset> fallback = [];
    for (final pt in poly.points) {
      bool hit = false;
      for (final ePt in _eraserStroke) {
        if ((pt - ePt).distance <= _eraserRadius) {
          hit = true;
          break;
        }
      }
      if (!hit) fallback.add(pt);
    }

    if (fallback.length >= 3) {
      setState(() {
        poly.points = fallback;
      });
    }
  }

  void _editSampleInline(int index) {
    final poly = _polygons[index];
    final area = _computePolygonAreaCm2(poly.points);
    final existing = _strengthDataMap[index] ?? SampleStrengthData(areaCm2: area);
    existing.areaCm2 = area;

    final initialCipher = [existing.part1, existing.part2, existing.part3].where((e) => e.isNotEmpty).join(' ');
    final cipherCtrl = TextEditingController(text: initialCipher);
    final loadCtrl = TextEditingController(text: existing.loadKn > 0 ? existing.loadKn.toString() : '');
    String condition = existing.condition;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Образец #${index + 1}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.of(ctx).size.height * 0.82),
            child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Шифр пробы (через пробел):', style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                TextField(
                  controller: cipherCtrl,
                  decoration: const InputDecoration(
                    hintText: 'БАМ 1 1',
                    hintStyle: TextStyle(color: Color(0xFF94A3B8)),
                    isDense: true,
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                const SizedBox(height: 12),
                Text('Площадь скола S: ${area.toStringAsFixed(2)} см²',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
                const SizedBox(height: 12),
                const Text('Разрушающая нагрузка P (кН):', style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                TextField(
                  controller: loadCtrl,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    hintText: '0.00',
                    hintStyle: TextStyle(color: Color(0xFF94A3B8)),
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Состояние:', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                DropdownButton<String>(
                  value: condition,
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(value: 'n', child: Text('n — естественная влажность')),
                    DropdownMenuItem(value: 'w', child: Text('w — водонасыщенное')),
                    DropdownMenuItem(value: 'h', child: Text('h — воздушно-сухое')),
                  ],
                  onChanged: (val) {
                    if (val != null) setDialogState(() => condition = val);
                  },
                ),
              ],
            ),
          ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
              onPressed: () {
                final raw = cipherCtrl.text.trim().split(RegExp(r'\s+'));
                setState(() {
                  existing.part1 = raw.isNotEmpty ? raw[0] : '';
                  existing.part2 = raw.length > 1 ? raw[1] : '';
                  existing.part3 = raw.length > 2 ? raw[2] : '';
                  existing.areaCm2 = area;
                  existing.loadKn = double.tryParse(loadCtrl.text.replaceAll(',', '.')) ?? 0.0;
                  existing.condition = condition;
                  _strengthDataMap[index] = existing;

                  final cipher = [existing.part1, existing.part2, existing.part3].where((e) => e.isNotEmpty).join(' ');
                  poly.id = cipher.isNotEmpty ? cipher : 'Образец ${index + 1}';
                });
                Navigator.pop(ctx);
              },
              child: const Text('Применить'),
            ),
          ],
        ),
      ),
    );
  }

  void _onPointerDown(PointerDownEvent e) {
    _pointerCount++;
    if (_pointerCount >= 2) {
      _isPanningOrZooming = true;
      _activePointIndex = -1;
      _isDraggingWholeObject = false;
      return;
    }

    _isPanningOrZooming = false;
    _tapDownPosition = e.position;
    final localPos = _screenToCanvas(e.position);
    if (localPos == null) return;

    _lastLocalTouch = localPos;
    if (_isA4CalibMode) return;

    if (_isEraserMode) {
      setState(() {
        _eraserStroke.clear();
        _eraserStroke.add(localPos);
      });
      return;
    }

    if (_isLassoMode) {
      _saveToHistory();
      setState(() {
        _lassoPoints.clear();
        _lassoPoints.add(localPos);
        _targetNodeLocal = localPos;
      });
      return;
    }

    if (_activePolygonIndex != -1 && _activePolygonIndex < _polygons.length) {
      final poly = _polygons[_activePolygonIndex];
      final nodeHit = PolygonMath.findNearestPoint(localPos, poly.points, 24.0);
      if (nodeHit != -1) {
        _saveToHistory();
        setState(() {
          _activePointIndex = nodeHit;
          _targetNodeLocal = poly.points[nodeHit];
          _isDraggingWholeObject = false;
        });
        return;
      }

      final edgeIdx = PolygonMath.findNearestEdgeIndex(localPos, poly.points, _edgeHitThreshold);
      if (edgeIdx != -1) {
        _saveToHistory();
        setState(() {
          poly.points.insert(edgeIdx + 1, localPos);
          _activePointIndex = edgeIdx + 1;
          _targetNodeLocal = localPos;
          _isDraggingWholeObject = false;
        });
        return;
      }

      if (PolygonMath.isPointInside(localPos, poly.points)) {
        _saveToHistory();
        setState(() {
          _isDraggingWholeObject = true;
          _activePointIndex = -1;
        });
        return;
      }
    }

    for (int i = _polygons.length - 1; i >= 0; i--) {
      if (PolygonMath.isPointInside(localPos, _polygons[i].points)) {
        setState(() {
          _activePolygonIndex = i;
          _activePointIndex = -1;
          _isDraggingWholeObject = true;
        });
        return;
      }
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_isPanningOrZooming || _pointerCount > 1) return;
    final localPos = _screenToCanvas(e.position);
    if (localPos == null) return;

    final RenderBox box = _canvasKey.currentContext!.findRenderObject() as RenderBox;
    final Size canvasSize = box.size;

    if (_isEraserMode) {
      setState(() {
        _eraserStroke.add(localPos);
      });
      return;
    }

    if (_isLassoMode) {
      setState(() {
        if (_lassoPoints.isEmpty || (_lassoPoints.last - localPos).distance > 4.0) {
          _lassoPoints.add(localPos);
          _targetNodeLocal = localPos;
        }
      });
      return;
    }

    if (_activePolygonIndex != -1 && _activePolygonIndex < _polygons.length) {
      final poly = _polygons[_activePolygonIndex];
      if (_activePointIndex != -1 && _activePointIndex < poly.points.length) {
        setState(() {
          poly.points[_activePointIndex] = localPos;
          _targetNodeLocal = localPos;
        });
      } else if (_isDraggingWholeObject && _lastLocalTouch != null) {
        final delta = localPos - _lastLocalTouch!;
        setState(() {
          for (int i = 0; i < poly.points.length; i++) {
            poly.points[i] = Offset(
              (poly.points[i].dx + delta.dx).clamp(0.0, canvasSize.width),
              (poly.points[i].dy + delta.dy).clamp(0.0, canvasSize.height),
            );
          }
        });
      }
    }
    _lastLocalTouch = localPos;
  }

  void _onPointerUp(PointerUpEvent e) {
    _pointerCount = (_pointerCount - 1).clamp(0, 5);

    if (_isEraserMode && _eraserStroke.isNotEmpty) {
      _applyEraserCut();
      setState(() {
        _eraserStroke.clear();
      });
      return;
    }

    if (_isLassoMode && _lassoPoints.length > 5) {
      final int nextNum = _polygons.length + 1;
      setState(() {
        _polygons.add(SamplePolygon(id: 'Образец $nextNum', points: List<Offset>.from(_lassoPoints)));
        _activePolygonIndex = _polygons.length - 1;
        _lassoPoints.clear();
        _isLassoMode = false;
        _targetNodeLocal = null;
      });
      return;
    }

    if (!_isPanningOrZooming && _pointerCount == 0 && _tapDownPosition != null && !_isA4CalibMode && !_isLassoMode && !_isEraserMode) {
      final double travel = (e.position - _tapDownPosition!).distance;
      if (travel < 10.0 && _activePointIndex == -1 && !_isDraggingWholeObject) {
        final localPos = _screenToCanvas(e.position);
        if (localPos != null && _decodedImage != null && !_isProcessing) {
          final RenderBox box = _canvasKey.currentContext!.findRenderObject() as RenderBox;
          bool insideExisting = false;
          for (final p in _polygons) {
            if (PolygonMath.isPointInside(localPos, p.points)) {
              insideExisting = true;
              break;
            }
          }
          if (!insideExisting) {
            _autoDetectObjectAt(localPos, box.size);
          }
        }
      }
    }

    if (_pointerCount == 0) {
      setState(() {
        _activePointIndex = -1;
        _isDraggingWholeObject = false;
        _targetNodeLocal = null;
        _lastLocalTouch = null;
        _tapDownPosition = null;
        _isPanningOrZooming = false;
      });
    }
  }

  void _autoDetectObjectAt(Offset touch, Size canvasSize) {
    setState(() => _isProcessing = true);
    _saveToHistory();

    final normX = (touch.dx / canvasSize.width).clamp(0.0, 1.0);
    final normY = (touch.dy / canvasSize.height).clamp(0.0, 1.0);

    final detectedNormPoints = ContourDetector.extractContourAroundPoint(
      image: _decodedImage!,
      normX: normX,
      normY: normY,
    );

    setState(() {
      _isProcessing = false;
      final int nextNum = _polygons.length + 1;
      final points = detectedNormPoints.map((p) => Offset(p.dx * canvasSize.width, p.dy * canvasSize.height)).toList();

      _polygons.add(SamplePolygon(id: 'Образец $nextNum', points: points));
      _activePolygonIndex = _polygons.length - 1;
      _activePointIndex = -1;
    });
  }

  void _openStrengthCalculator() {
    final Size canvasSize = _getCurrentCanvasSize();
    final List<SampleStrengthData> items = [];
    for (int i = 0; i < _polygons.length; i++) {
      final p = _polygons[i];
      final area = _computePolygonAreaCm2(p.points, canvasSize);
      final existing = _strengthDataMap[i];

      items.add(SampleStrengthData(
        part1: existing?.part1 ?? '',
        part2: existing?.part2 ?? '',
        part3: existing?.part3 ?? '',
        areaCm2: area,
        loadKn: existing?.loadKn ?? 0.0,
        condition: existing?.condition ?? 'n',
      ));
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StrengthCalculatorSheet(
          title: 'Результаты испытаний',
          initialSamples: items,
          onSaved: (updated) {
            for (int i = 0; i < updated.length; i++) {
              _strengthDataMap[i] = updated[i];
              final parts = [updated[i].part1, updated[i].part2, updated[i].part3].where((e) => e.isNotEmpty).join(' ');
              _polygons[i].id = parts.isNotEmpty ? parts : 'Образец ${i + 1}';
            }
            setState(() {});
          },
        ),
      ),
    );
  }

  Future<void> _saveToArchive() async {
    if (_polygons.isEmpty) return;

    final Size canvasSize = _getCurrentCanvasSize();
    double totalArea = 0.0;
    final List<SampleItem> samples = [];

    for (int i = 0; i < _polygons.length; i++) {
      final p = _polygons[i];
      final px = PolygonMath.computeShoelaceArea(p.points);
      final cm2 = _computePolygonAreaCm2(p.points, canvasSize);
      totalArea += cm2;

      final str = _strengthDataMap[i];
      if (str != null) {
        str.areaCm2 = cm2;
      }

      samples.add(SampleItem(
        name: p.id,
        areaPx: px,
        areaCm2: cm2,
        loadKn: str?.loadKn ?? 0.0,
        condition: str?.condition ?? 'n',
        tensileMpa: str?.tensileStrengthMpa ?? 0.0,
        compMpa: str?.compStrengthMpa ?? 0.0,
      ));
    }

    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final record = TestRecord(
      id: 'Серия #${now.millisecondsSinceEpoch.toString().substring(8)}',
      date: dateStr,
      imagePath: widget.imagePath,
      totalAreaCm2: totalArea,
      samples: samples,
    );

    await ArchiveService.saveRecord(record);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Color(0xFF2563EB), content: Text('Серия сохранена в журнал!')),
      );
      Navigator.pop(context, widget.returnSamplesMode ? samples : null);
    }
  }

  Widget _buildCanvasStack(Size canvasSize) {
    final List<Offset> a4Screen = _a4Corners
        .map((p) => Offset(p.dx * canvasSize.width, p.dy * canvasSize.height))
        .toList();

    return SizedBox(
      key: _canvasKey,
      width: canvasSize.width,
      height: canvasSize.height,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          Image.file(File(widget.imagePath), fit: BoxFit.fill),

          if (_isA4CalibMode && _a4Corners.length == 4)
            IgnorePointer(child: CustomPaint(painter: _A4FrameOnlyPainter(corners: a4Screen))),

          CustomPaint(
            painter: _CleanPolygonPainter(
              polygons: _polygons,
              activeIndex: _activePolygonIndex,
              activePointIndex: _activePointIndex,
              lassoPoints: _lassoPoints,
              eraserStroke: _eraserStroke,
              eraserRadius: _eraserRadius,
            ),
          ),

          if (_isA4CalibMode && _a4Corners.length == 4)
            for (int i = 0; i < _a4Corners.length; i++)
              Positioned(
                left: _a4Corners[i].dx * canvasSize.width - 32,
                top: _a4Corners[i].dy * canvasSize.height - 32,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (details) {
                    setState(() {
                      final currentX = _a4Corners[i].dx * canvasSize.width + details.delta.dx;
                      final currentY = _a4Corners[i].dy * canvasSize.height + details.delta.dy;
                      _a4Corners[i] = Offset(
                        (currentX / canvasSize.width).clamp(0.0, 1.0),
                        (currentY / canvasSize.height).clamp(0.0, 1.0),
                      );
                      _targetNodeLocal = Offset(currentX, currentY);
                    });
                    _recalculateScale(canvasSize);
                  },
                  onPanEnd: (_) => setState(() => _targetNodeLocal = null),
                  onPanCancel: () => setState(() => _targetNodeLocal = null),
                  child: Container(
                    width: 64,
                    height: 64,
                    alignment: Alignment.center,
                    color: Colors.transparent,
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: const Color(0xFF2563EB),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6, offset: Offset(0, 2))],
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double imgAspect = (_decodedImage != null && _decodedImage!.height > 0)
        ? _decodedImage!.width / _decodedImage!.height
        : 1.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (!didPop) {
          _requestExit();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('Разметка керна', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          backgroundColor: Colors.white,
          elevation: 0.5,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: Color(0xFF0F172A)),
            onPressed: _requestExit,
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.undo, color: Color(0xFF475569)),
              tooltip: 'Отменить действие',
              onPressed: _history.isNotEmpty ? _undo : null,
            ),
            if (_activePolygonIndex != -1)
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
                tooltip: 'Удалить активный образец',
                onPressed: () {
                  _saveToHistory();
                  setState(() {
                    _polygons.removeAt(_activePolygonIndex);
                    _strengthDataMap.remove(_activePolygonIndex);
                    _activePolygonIndex = _polygons.isNotEmpty ? _polygons.length - 1 : -1;
                    _activePointIndex = -1;
                  });
                },
              ),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final double panelHeight = constraints.maxWidth >= 1100 ? 240.0 : 200.0;
            final double availableHeight = constraints.maxHeight > panelHeight + 1 ? constraints.maxHeight - panelHeight : 1.0;
            final double availableWidth = constraints.maxWidth > 1 ? constraints.maxWidth : 1.0;
            final screenAspect = availableWidth / availableHeight;
            final Size canvasSize = (screenAspect > imgAspect)
                ? Size(availableHeight * imgAspect, availableHeight)
                : Size(availableWidth, availableWidth / imgAspect);

            _recalculateScale(canvasSize);
            final bool isManipulating = _activePointIndex != -1 || _isDraggingWholeObject || _isLassoMode || _isEraserMode;

            double totalAreaCm2 = 0.0;
            for (final p in _polygons) {
              totalAreaCm2 += _computePolygonAreaCm2(p.points, canvasSize);
            }

            return Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      if (_isA4CalibMode)
                        Center(child: _buildCanvasStack(canvasSize))
                      else
                        InteractiveViewer(
                          transformationController: _transformController,
                          minScale: 1.0,
                          maxScale: 4.5,
                          panEnabled: !isManipulating,
                          scaleEnabled: !isManipulating,
                          child: Center(child: _buildCanvasStack(canvasSize)),
                        ),

                      if (!_isA4CalibMode)
                        Positioned.fill(
                          child: Listener(
                            behavior: HitTestBehavior.translucent,
                            onPointerDown: _onPointerDown,
                            onPointerMove: _onPointerMove,
                            onPointerUp: _onPointerUp,
                            onPointerCancel: (_) {
                              _pointerCount = 0;
                              setState(() {
                                _activePointIndex = -1;
                                _isDraggingWholeObject = false;
                                _targetNodeLocal = null;
                                _eraserStroke.clear();
                              });
                            },
                          ),
                        ),

                      if (_targetNodeLocal != null && _decodedImage != null)
                        Positioned(
                          top: 14,
                          right: 14,
                          child: Container(
                            width: 140,
                            height: 140,
                            decoration: BoxDecoration(
                              color: Colors.black,
                              shape: BoxShape.circle,
                              border: Border.all(color: const Color(0xFFF97316), width: 3),
                              boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 10, offset: Offset(0, 4))],
                            ),
                            child: ClipOval(
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  _AccurateHUDMagnifier(
                                    imageFile: File(widget.imagePath),
                                    normX: _targetNodeLocal!.dx / canvasSize.width,
                                    normY: _targetNodeLocal!.dy / canvasSize.height,
                                  ),
                                  Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFF97316), shape: BoxShape.circle)),
                                  Container(width: 26, height: 26, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0xFFF97316), width: 1.5))),
                                ],
                              ),
                            ),
                          ),
                        ),

                      if (_isEraserMode)
                        Positioned(
                          bottom: 74,
                          left: 20,
                          right: 20,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.96),
                                borderRadius: BorderRadius.circular(24),
                                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 2))],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.content_cut, size: 14, color: Color(0xFFDC2626)),
                                  const SizedBox(width: 4),
                                  SizedBox(
                                    width: 140,
                                    child: Slider(
                                      value: _eraserRadius,
                                      min: 6.0,
                                      max: 45.0,
                                      activeColor: const Color(0xFFDC2626),
                                      onChanged: (val) => setState(() => _eraserRadius = val),
                                    ),
                                  ),
                                  Text('${_eraserRadius.toStringAsFixed(0)} px', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                                ],
                              ),
                            ),
                          ),
                        ),

                      Positioned(
                        bottom: 12,
                        left: 12,
                        right: 12,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.96),
                              borderRadius: BorderRadius.circular(30),
                              boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 3))],
                            ),
                            child: _isA4CalibMode
                                ? SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.touch_app, size: 16, color: Color(0xFF2563EB)),
                                        const SizedBox(width: 6),
                                        const Text(
                                          'Двигайте синие углы по границам листа А4',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                                        ),
                                        const SizedBox(width: 4),
                                        TextButton.icon(
                                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                                          onPressed: _autoDetectA4,
                                          icon: const Icon(Icons.auto_awesome, size: 16, color: Color(0xFF0F766E)),
                                          label: const Text('Авто', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0F766E))),
                                        ),
                                        TextButton.icon(
                                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                                          onPressed: _resetA4Frame,
                                          icon: const Icon(Icons.restart_alt, size: 16, color: Color(0xFF64748B)),
                                          label: const Text('Сброс', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF64748B))),
                                        ),
                                        const SizedBox(width: 4),
                                        ElevatedButton.icon(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: const Color(0xFF2563EB),
                                            foregroundColor: Colors.white,
                                            elevation: 0,
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                          ),
                                          onPressed: _toggleA4Calibration,
                                          icon: const Icon(Icons.check, size: 15),
                                          label: const Text('Готово', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                                        ),
                                      ],
                                    ),
                                  )
                                : SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        TextButton.icon(
                                          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                                          onPressed: _toggleA4Calibration,
                                          icon: const Icon(Icons.crop_free, size: 16, color: Color(0xFF475569)),
                                          label: const Text('Рамка А4', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
                                        ),
                                        Container(width: 1, height: 16, color: const Color(0xFFE2E8F0)),
                                        IconButton(
                                          icon: Icon(Icons.gesture, size: 18, color: _isLassoMode ? const Color(0xFFF97316) : const Color(0xFF475569)),
                                          tooltip: 'Лассо',
                                          onPressed: () => setState(() {
                                            _isLassoMode = !_isLassoMode;
                                            _isA4CalibMode = false;
                                            _isEraserMode = false;
                                          }),
                                        ),
                                        IconButton(
                                          icon: Icon(Icons.auto_fix_high, size: 18, color: _isEraserMode ? const Color(0xFFDC2626) : const Color(0xFF475569)),
                                          tooltip: 'Ластик среза лучей',
                                          onPressed: () => setState(() {
                                            _isEraserMode = !_isEraserMode;
                                            _isLassoMode = false;
                                            _isA4CalibMode = false;
                                          }),
                                        ),
                                        Container(width: 1, height: 16, color: const Color(0xFFE2E8F0)),
                                        IconButton(
                                          icon: const Icon(Icons.calculate_outlined, size: 20, color: Color(0xFF2563EB)),
                                          tooltip: 'Результаты испытаний',
                                          onPressed: _polygons.isNotEmpty ? _openStrengthCalculator : null,
                                        ),
                                      ],
                                    ),
                                  ),
                          ),
                        ),
                      ),

                      if (_isProcessing)
                        Container(color: Colors.black26, child: const Center(child: CircularProgressIndicator(color: Color(0xFFF97316)))),
                    ],
                  ),
                ),

                Container(
                  height: panelHeight,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                    boxShadow: [BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, -3))],
                  ),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1400),
                      child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Text('ПЛОЩАДЬ СЕРИИ', style: TextStyle(fontSize: 9, color: Color(0xFF64748B), fontWeight: FontWeight.bold)),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                        decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(4)),
                                        child: Text(
                                          _a4Corners.length == 4 ? 'Гомография А4' : '${_pixelsPerCm2.toStringAsFixed(0)} px/см²',
                                          style: const TextStyle(fontSize: 9, color: Color(0xFF2563EB), fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text('${totalAreaCm2.toStringAsFixed(2)} см²', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
                                ],
                              ),
                            ),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFF97316),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: const Icon(Icons.check, size: 16),
                              label: Text(
                                widget.returnSamplesMode ? 'Передать в расчет' : 'В журнал',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                              onPressed: _polygons.isNotEmpty ? _saveToArchive : null,
                            ),
                          ],
                        ),
                      ),
                      const Divider(color: Color(0xFFE2E8F0), height: 1),
                      Expanded(
                        child: _polygons.isEmpty
                            ? const Center(child: Text('Коснитесь объекта для авто-сегментации контура', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)))
                            : ListView.builder(
                                itemCount: _polygons.length,
                                itemBuilder: (context, idx) {
                                  final poly = _polygons[idx];
                                  final cm2Area = _computePolygonAreaCm2(poly.points, canvasSize);
                                  final isSelected = (idx == _activePolygonIndex);

                                  final existingData = _strengthDataMap[idx];
                                  final cipherText = [existingData?.part1, existingData?.part2, existingData?.part3]
                                      .where((e) => e != null && e.isNotEmpty)
                                      .join(' ');
                                  final hasLoad = (existingData != null && existingData.loadKn > 0);

                                  return Container(
                                    decoration: BoxDecoration(
                                      color: isSelected ? const Color(0xFFFFF7ED) : Colors.transparent,
                                      border: Border(left: BorderSide(color: isSelected ? const Color(0xFFF97316) : Colors.transparent, width: 4)),
                                    ),
                                    child: ListTile(
                                      dense: true,
                                      leading: CircleAvatar(
                                        radius: 11,
                                        backgroundColor: isSelected ? const Color(0xFFF97316) : const Color(0xFFE2E8F0),
                                        child: Text('${idx + 1}', style: TextStyle(fontSize: 10, color: isSelected ? Colors.white : const Color(0xFF475569), fontWeight: FontWeight.bold)),
                                      ),
                                      title: Text(
                                        cipherText.isNotEmpty ? cipherText : 'Образец ${idx + 1}',
                                        style: TextStyle(color: const Color(0xFF0F172A), fontWeight: isSelected ? FontWeight.bold : FontWeight.w500),
                                      ),
                                      subtitle: Text(
                                        hasLoad ? 'P = ${existingData.loadKn} кН | Rc = ${existingData.compStrengthMpa.toStringAsFixed(1)} МПа' : 'Тап по образцу для ввода шифра и P',
                                        style: TextStyle(fontSize: 10, color: hasLoad ? const Color(0xFF059669) : const Color(0xFF64748B), fontWeight: hasLoad ? FontWeight.bold : FontWeight.normal),
                                      ),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text('${cm2Area.toStringAsFixed(2)} см²', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
                                          const SizedBox(width: 4),
                                          IconButton(
                                            icon: const Icon(Icons.edit_note, color: Color(0xFF2563EB), size: 20),
                                            tooltip: 'Шифр и нагрузка',
                                            onPressed: () => _editSampleInline(idx),
                                          ),
                                        ],
                                      ),
                                      onTap: () {
                                        setState(() => _activePolygonIndex = idx);
                                        _editSampleInline(idx);
                                      },
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _A4FrameOnlyPainter extends CustomPainter {
  final List<Offset> corners;
  _A4FrameOnlyPainter({required this.corners});

  @override
  void paint(Canvas canvas, Size size) {
    if (corners.length < 4) return;
    final framePaint = Paint()
      ..color = const Color(0xFF2563EB).withOpacity(0.85)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(corners[0].dx, corners[0].dy)
      ..lineTo(corners[1].dx, corners[1].dy)
      ..lineTo(corners[2].dx, corners[2].dy)
      ..lineTo(corners[3].dx, corners[3].dy)
      ..close();

    canvas.drawPath(path, framePaint);
  }

  @override
  bool shouldRepaint(covariant _A4FrameOnlyPainter oldDelegate) => true;
}

class _CleanPolygonPainter extends CustomPainter {
  final List<SamplePolygon> polygons;
  final int activeIndex;
  final int activePointIndex;
  final List<Offset> lassoPoints;
  final List<Offset> eraserStroke;
  final double eraserRadius;

  _CleanPolygonPainter({
    required this.polygons,
    required this.activeIndex,
    required this.activePointIndex,
    required this.lassoPoints,
    required this.eraserStroke,
    required this.eraserRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (eraserStroke.length > 1) {
      final eraserLinePaint = Paint()
        ..color = const Color(0xFFDC2626)
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      final eraserAuraPaint = Paint()
        ..color = const Color(0xFFDC2626).withOpacity(0.2)
        ..strokeWidth = eraserRadius * 2
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      final ePath = Path()..moveTo(eraserStroke.first.dx, eraserStroke.first.dy);
      for (int i = 1; i < eraserStroke.length; i++) {
        ePath.lineTo(eraserStroke[i].dx, eraserStroke[i].dy);
      }
      canvas.drawPath(ePath, eraserAuraPaint);
      canvas.drawPath(ePath, eraserLinePaint);
    }

    if (lassoPoints.length > 1) {
      final lassoPaint = Paint()..color = const Color(0xFFF97316)..strokeWidth = 2.5..style = PaintingStyle.stroke;
      final lPath = Path()..moveTo(lassoPoints.first.dx, lassoPoints.first.dy);
      for (int i = 1; i < lassoPoints.length; i++) {
        lPath.lineTo(lassoPoints[i].dx, lassoPoints[i].dy);
      }
      canvas.drawPath(lPath, lassoPaint);
    }

    for (int p = 0; p < polygons.length; p++) {
      final poly = polygons[p];
      if (poly.points.length < 3) continue;
      final bool isSelected = (p == activeIndex);

      final fillPaint = Paint()..color = (isSelected ? const Color(0xFFF97316) : const Color(0xFF94A3B8)).withOpacity(0.32)..style = PaintingStyle.fill;
      final strokePaint = Paint()..color = isSelected ? const Color(0xFFF97316) : const Color(0xFF64748B)..strokeWidth = isSelected ? 2.5 : 1.5..style = PaintingStyle.stroke;

      final path = Path()..moveTo(poly.points.first.dx, poly.points.first.dy);
      for (int i = 1; i < poly.points.length; i++) {
        path.lineTo(poly.points[i].dx, poly.points[i].dy);
      }
      path.close();

      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, strokePaint);

      if (isSelected && activePointIndex != -1 && activePointIndex < poly.points.length) {
        final nodePaint = Paint()..color = const Color(0xFFF97316);
        final borderPaint = Paint()..color = Colors.white..strokeWidth = 2.0..style = PaintingStyle.stroke;
        canvas.drawCircle(poly.points[activePointIndex], 7.5, nodePaint);
        canvas.drawCircle(poly.points[activePointIndex], 7.5, borderPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CleanPolygonPainter oldDelegate) => true;
}

class _AccurateHUDMagnifier extends StatelessWidget {
  final File imageFile;
  final double normX;
  final double normY;

  const _AccurateHUDMagnifier({required this.imageFile, required this.normX, required this.normY});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const double zoom = 3.5;
        final double mid = constraints.maxWidth / 2;
        return ClipRect(
          child: Transform(
            transform: Matrix4.identity()
              ..translate(mid, mid)
              ..scale(zoom)
              ..translate(-normX * constraints.maxWidth, -normY * constraints.maxHeight),
            child: SizedBox(
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              child: Image.file(imageFile, fit: BoxFit.fill, filterQuality: FilterQuality.none),
            ),
          ),
        );
      },
    );
  }
}
