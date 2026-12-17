import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rockarea/core/photobooth_processor.dart';

bool _pointInPoly(double x, double y, List<List<double>> poly) {
  // Выпуклый четырёхугольник: точка внутри, если знаки векторных произведений одинаковы.
  int sign = 0;
  for (int i = 0; i < poly.length; i++) {
    final a = poly[i];
    final b = poly[(i + 1) % poly.length];
    final cross = (b[0] - a[0]) * (y - a[1]) - (b[1] - a[1]) * (x - a[0]);
    final s = cross > 0 ? 1 : (cross < 0 ? -1 : 0);
    if (s == 0) continue;
    if (sign == 0) {
      sign = s;
    } else if (s != sign) {
      return false;
    }
  }
  return true;
}

Uint8List _makeScene({
  required int width,
  required int height,
  required List<List<double>> matQuad,
  required List<int> matRgb,
  bool drawObjects = true,
  int jpegQuality = 95,
}) {
  final image = img.Image(width: width, height: height);
  // Тёмный фон (корпус).
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      image.setPixelRgb(x, y, 35, 35, 38);
    }
  }
  // Подложка.
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      if (_pointInPoly(x.toDouble(), y.toDouble(), matQuad)) {
        image.setPixelRgb(x, y, matRgb[0], matRgb[1], matRgb[2]);
      }
    }
  }
  if (drawObjects) {
    // «Линейка» — серая полоса, «образец» — серое пятно внутри подложки.
    final cx = matQuad.fold<double>(0, (s, p) => s + p[0]) / 4;
    final cy = matQuad.fold<double>(0, (s, p) => s + p[1]) / 4;
    for (int y = (cy - height * 0.15).round(); y < (cy + height * 0.15).round(); y++) {
      for (int x = (cx - width * 0.02).round(); x < (cx + width * 0.02).round(); x++) {
        if (x >= 0 && y >= 0 && x < width && y < height) image.setPixelRgb(x, y, 170, 170, 165);
      }
    }
    for (int y = (cy - height * 0.1).round(); y < (cy + height * 0.1).round(); y++) {
      for (int x = (cx + width * 0.04).round(); x < (cx + width * 0.18).round(); x++) {
        if (x >= 0 && y >= 0 && x < width && y < height) image.setPixelRgb(x, y, 150, 140, 125);
      }
    }
  }
  return Uint8List.fromList(img.encodeJpg(image, quality: jpegQuality));
}

void main() {
  test('кадр с синей подложкой: обрезается до подложки, фон и монитор отсечены', () {
    final quad = [
      [150.0, 200.0],
      [520.0, 180.0],
      [540.0, 650.0],
      [130.0, 670.0],
    ];
    final bytes = _makeScene(width: 600, height: 800, matQuad: quad, matRgb: [60, 140, 220]);
    final res = PhotoboothProcessor.process(bytes);
    expect(res.matDetected, isTrue, reason: res.message);
    expect(res.bytes, isNotEmpty);
    // Пропорции близки к подложке (≈410×470), а не ко всему кадру 600×800.
    final ratio = res.width / res.height;
    expect(ratio, inInclusiveRange(0.65, 1.05));
    expect(res.width, lessThan(600));
    expect(res.height, lessThan(700));

    // Углы результата — цвет подложки (синий), а не тёмный фон.
    final out = img.decodeImage(res.bytes)!;
    final corner = out.getPixel(12, 12);
    expect(corner.b, greaterThan(corner.r));
    expect(corner.b, greaterThan(120));
    // Центр результата — тоже подложка (серый образец/линейка или синий цвет).
    final center = out.getPixel(out.width ~/ 2, out.height ~/ 2);
    expect(center.r + center.g + center.b, greaterThan(150));
  });

  test('подложка другого размера (крупная, почти весь кадр) тоже распознаётся', () {
    final quad = [
      [40.0, 60.0],
      [760.0, 50.0],
      [780.0, 980.0],
      [30.0, 990.0],
    ];
    final bytes = _makeScene(width: 800, height: 1000, matQuad: quad, matRgb: [70, 150, 235], drawObjects: false);
    final res = PhotoboothProcessor.process(bytes);
    expect(res.matDetected, isTrue, reason: res.message);
    expect(res.width / res.height, inInclusiveRange(0.6, 1.1));
  });

  test('подложка с другим оттенком (зелёно-бирюзовый) ловится расширенным диапазоном', () {
    final quad = [
      [120.0, 150.0],
      [480.0, 150.0],
      [480.0, 620.0],
      [120.0, 620.0],
    ];
    final bytes = _makeScene(width: 600, height: 800, matQuad: quad, matRgb: [60, 200, 80], drawObjects: false);
    final res = PhotoboothProcessor.process(bytes);
    expect(res.matDetected, isTrue, reason: res.message);
    expect(res.width / res.height, closeTo(360.0 / 470.0, 0.15));
  });

  test('кадр без подложки: не падает, возвращает исходное фото и предупреждение', () {
    final grey = img.Image(width: 300, height: 400);
    for (int y = 0; y < 400; y++) {
      for (int x = 0; x < 300; x++) {
        grey.setPixelRgb(x, y, 120, 120, 120);
      }
    }
    final bytes = Uint8List.fromList(img.encodeJpg(grey, quality: 90));
    final res = PhotoboothProcessor.process(bytes);
    expect(res.matDetected, isFalse);
    expect(res.message, contains('не распознана'));
    final decoded = img.decodeImage(res.bytes);
    expect(decoded, isNotNull);
    expect(decoded!.width, 300);
    expect(decoded.height, 400);
  });

  test('повёрнутый кадр (подложка вертикальная) обрезается корректно', () {
    final quad = [
      [220.0, 60.0],
      [420.0, 60.0],
      [430.0, 600.0],
      [210.0, 610.0],
    ];
    final bytes = _makeScene(width: 640, height: 660, matQuad: quad, matRgb: [75, 160, 230], drawObjects: false);
    final res = PhotoboothProcessor.process(bytes);
    expect(res.matDetected, isTrue, reason: res.message);
    expect(res.height, greaterThan(res.width));
    // Углы не должны уходить за исходный кадр.
    for (final c in res.corners!) {
      expect(c[0], inInclusiveRange(0, 640));
      expect(c[1], inInclusiveRange(0, 660));
    }
    expect(math.max(res.width, res.height), lessThanOrEqualTo(1600));
  });
}
