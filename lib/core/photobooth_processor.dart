import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Цветовой диапазон подложки (HSV, hue в градусах 0..360).
/// По умолчанию — широкий сине-голубой диапазон с запасом на изменение цвета.
class MatColorRange {
  final double hueMin;
  final double hueMax;
  final double minSaturation;
  final double minValue;

  const MatColorRange({
    this.hueMin = 140,
    this.hueMax = 250,
    this.minSaturation = 0.16,
    this.minValue = 0.12,
  });
}

class PhotoboothProcessResult {
  /// Готовое изображение (JPEG): обрезанная подложка или исходное фото,
  /// если подложка не распознана.
  final Uint8List bytes;
  final bool matDetected;
  final int width;
  final int height;
  final String message;

  /// Углы подложки в координатах исходного фото (TL, TR, BR, BL), если найдена.
  final List<List<double>>? corners;

  const PhotoboothProcessResult({
    required this.bytes,
    required this.matDetected,
    required this.width,
    required this.height,
    required this.message,
    this.corners,
  });
}

/// Обработка кадра «Фотобудки»:
///   * учитывает EXIF-ориентацию снимка;
///   * находит сине-голубую подложку по цвету (наибольшая связная область),
///     не привязываясь к её размеру и точному оттенку (два прохода:
///     основной и расширенный диапазон);
///   * определяет её четыре угла;
///   * выпрямляет перспективу и обрезает кадр ровно до подложки;
///   * возвращает JPEG.
class PhotoboothProcessor {
  static const int _analysisMaxSide = 420;
  static const int _maxOutputSide = 1600;

  /// Запасной, ещё более широкий диапазон (на случай другого оттенка подложки).
  static const MatColorRange tolerantRange = MatColorRange(
    hueMin: 115,
    hueMax: 275,
    minSaturation: 0.08,
    minValue: 0.08,
  );

  static PhotoboothProcessResult process(
    Uint8List input, {
    MatColorRange range = const MatColorRange(),
    int jpegQuality = 92,
  }) {
    final decoded = img.decodeImage(input);
    if (decoded == null) {
      return PhotoboothProcessResult(
        bytes: input,
        matDetected: false,
        width: 0,
        height: 0,
        message: 'Не удалось декодировать изображение',
      );
    }

    // Учитываем EXIF-ориентацию (телефон может сохранить кадр повёрнутым).
    img.Image original;
    try {
      original = img.bakeOrientation(decoded);
    } catch (_) {
      original = decoded;
    }

    final origW = original.width;
    final origH = original.height;
    if (origW < 32 || origH < 32) {
      return PhotoboothProcessResult(
        bytes: input,
        matDetected: false,
        width: origW,
        height: origH,
        message: 'Слишком маленькое изображение',
      );
    }

    // Уменьшенная копия для быстрого анализа.
    final double scale = math.min(1.0, _analysisMaxSide / math.max(origW, origH));
    final int aw = math.max(1, (origW * scale).round());
    final int ah = math.max(1, (origH * scale).round());
    final img.Image small = scale < 1.0 ? img.copyResize(original, width: aw, height: ah) : original;

    // Подбираем диапазон: сначала основной, если не нашли — расширенный.
    List<List<double>>? corners = _findMatCorners(small, aw, ah, origW, origH, range);
    String rangeNote = '';
    if (corners == null) {
      corners = _findMatCorners(small, aw, ah, origW, origH, tolerantRange);
      if (corners != null) rangeNote = ' (расширенный цветовой диапазон)';
    }
    if (corners == null) {
      return _fallback(original, origW, origH, input, jpegQuality,
          'Подложка не распознана — фото сохранено целиком');
    }

    final tl = corners[0];
    final tr = corners[1];
    final br = corners[2];
    final bl = corners[3];

    // --- Перспективное выпрямление и обрезка ---
    double dist(List<double> a, List<double> b) {
      final dx = a[0] - b[0];
      final dy = a[1] - b[1];
      return math.sqrt(dx * dx + dy * dy);
    }

    double outW = math.max(dist(tl, tr), dist(bl, br));
    double outH = math.max(dist(tl, bl), dist(tr, br));
    if (outW < 16 || outH < 16) {
      return _fallback(original, origW, origH, input, jpegQuality,
          'Подложка слишком мала — фото сохранено целиком');
    }
    final double maxSide = math.max(outW, outH);
    if (maxSide > _maxOutputSide) {
      final double k = _maxOutputSide / maxSide;
      outW *= k;
      outH *= k;
    }
    final int dw = math.max(1, outW.round());
    final int dh = math.max(1, outH.round());

    final hMatrix = _solveHomography(
      dst: [
        [0, 0],
        [dw.toDouble(), 0],
        [dw.toDouble(), dh.toDouble()],
        [0, dh.toDouble()],
      ],
      src: [tl, tr, br, bl],
    );
    if (hMatrix == null) {
      return _fallback(original, origW, origH, input, jpegQuality,
          'Не удалось выпрямить перспективу — фото сохранено целиком');
    }

    final out = img.Image(width: dw, height: dh);
    for (int v = 0; v < dh; v++) {
      final double dv = v.toDouble();
      for (int u = 0; u < dw; u++) {
        final double du = u.toDouble();
        final double den = hMatrix[6] * du + hMatrix[7] * dv + 1.0;
        final double sx = (hMatrix[0] * du + hMatrix[1] * dv + hMatrix[2]) / den;
        final double sy = (hMatrix[3] * du + hMatrix[4] * dv + hMatrix[5]) / den;
        final rgb = _sampleBilinear(original, sx, sy);
        out.setPixelRgb(u, v, rgb[0], rgb[1], rgb[2]);
      }
    }

    final encoded = img.encodeJpg(out, quality: jpegQuality);
    return PhotoboothProcessResult(
      bytes: Uint8List.fromList(encoded),
      matDetected: true,
      width: dw,
      height: dh,
      message: 'Подложка распознана и обрезана ($dw×$dh)$rangeNote',
      corners: [tl, tr, br, bl],
    );
  }

  /// Поиск четырёх углов подложки: наибольшая связная область подходящего цвета.
  /// Возвращает [TL, TR, BR, BL] в координатах исходного изображения или null.
  static List<List<double>>? _findMatCorners(
    img.Image small,
    int aw,
    int ah,
    int origW,
    int origH,
    MatColorRange range,
  ) {
    final mask = Uint8List(aw * ah);
    int maskCount = 0;
    for (int y = 0; y < ah; y++) {
      for (int x = 0; x < aw; x++) {
        final p = small.getPixel(x, y);
        if (_isMatColor(p.r.toDouble(), p.g.toDouble(), p.b.toDouble(), range)) {
          mask[y * aw + x] = 1;
          maskCount++;
        }
      }
    }
    // Порог низкий: подложка может быть небольшой в кадре.
    if (maskCount < (aw * ah * 0.012)) return null;

    final visited = Uint8List(aw * ah);
    final queue = <int>[];
    List<int> best = const [];
    for (int i = 0; i < mask.length; i++) {
      if (mask[i] == 0 || visited[i] == 1) continue;
      queue.clear();
      queue.add(i);
      visited[i] = 1;
      final comp = <int>[];
      int head = 0;
      while (head < queue.length) {
        final cur = queue[head++];
        comp.add(cur);
        final cx = cur % aw;
        final cy = cur ~/ aw;
        void visit(int nx, int ny) {
          if (nx < 0 || ny < 0 || nx >= aw || ny >= ah) return;
          final ni = ny * aw + nx;
          if (mask[ni] == 1 && visited[ni] == 0) {
            visited[ni] = 1;
            queue.add(ni);
          }
        }

        visit(cx - 1, cy);
        visit(cx + 1, cy);
        visit(cx, cy - 1);
        visit(cx, cy + 1);
      }
      if (comp.length > best.length) best = comp;
    }

    if (best.length < aw * ah * 0.015 || best.length < 120) return null;

    // Четыре угла по экстремумам координат области.
    int? tlIdx, trIdx, brIdx, blIdx;
    int minSum = 1 << 30, maxSum = -1 << 30, minDiff = 1 << 30, maxDiff = -1 << 30;
    double sumX = 0, sumY = 0;
    for (final idx in best) {
      final x = idx % aw;
      final y = idx ~/ aw;
      sumX += x;
      sumY += y;
      final sum = x + y;
      final diff = x - y;
      if (sum < minSum) {
        minSum = sum;
        tlIdx = idx;
      }
      if (sum > maxSum) {
        maxSum = sum;
        brIdx = idx;
      }
      if (diff > maxDiff) {
        maxDiff = diff;
        trIdx = idx;
      }
      if (diff < minDiff) {
        minDiff = diff;
        blIdx = idx;
      }
    }
    if (tlIdx == null || trIdx == null || brIdx == null || blIdx == null) return null;

    final double fx = origW / aw;
    final double fy = origH / ah;
    final double centerX = sumX / best.length * fx;
    final double centerY = sumY / best.length * fy;

    List<double> toFull(int idx) {
      final x = (idx % aw + 0.5) * fx;
      final y = (idx ~/ aw + 0.5) * fy;
      // Минимальный запас наружу от центра, чтобы не срезать кромку подложки,
      // но и не захватывать фон за её пределами.
      var ox = x + (x - centerX) * 0.008;
      var oy = y + (y - centerY) * 0.008;
      ox = ox.clamp(0.0, origW - 1.0);
      oy = oy.clamp(0.0, origH - 1.0);
      return [ox, oy];
    }

    final tl = toFull(tlIdx);
    final tr = toFull(trIdx);
    final br = toFull(brIdx);
    final bl = toFull(blIdx);

    final poly = [tl, tr, br, bl];
    double quadArea = 0;
    for (int i = 0; i < 4; i++) {
      final a = poly[i];
      final b = poly[(i + 1) % 4];
      quadArea += a[0] * b[1] - b[0] * a[1];
    }
    if (quadArea.abs() < origW * origH * 0.006) return null;

    return [tl, tr, br, bl];
  }

  /// Выпрямляет четырёхугольную область [quad: TL, TR, BR, BL] в прямоугольник.
  static img.Image? warpQuad(img.Image src, List<List<double>> quad, {int maxSide = 1200}) {
    double dist(List<double> a, List<double> b) {
      final dx = a[0] - b[0];
      final dy = a[1] - b[1];
      return math.sqrt(dx * dx + dy * dy);
    }

    final tl = quad[0];
    final tr = quad[1];
    final br = quad[2];
    final bl = quad[3];
    double outW = math.max(dist(tl, tr), dist(bl, br));
    double outH = math.max(dist(tl, bl), dist(tr, br));
    if (outW < 8 || outH < 8) return null;
    final double maxDim = math.max(outW, outH);
    if (maxDim > maxSide) {
      final double k = maxSide / maxDim;
      outW *= k;
      outH *= k;
    }
    final int dw = math.max(1, outW.round());
    final int dh = math.max(1, outH.round());
    final hMatrix = _solveHomography(
      dst: [
        [0, 0],
        [dw.toDouble(), 0],
        [dw.toDouble(), dh.toDouble()],
        [0, dh.toDouble()],
      ],
      src: [tl, tr, br, bl],
    );
    if (hMatrix == null) return null;
    final out = img.Image(width: dw, height: dh);
    for (int v = 0; v < dh; v++) {
      final double dv = v.toDouble();
      for (int u = 0; u < dw; u++) {
        final double du = u.toDouble();
        final double den = hMatrix[6] * du + hMatrix[7] * dv + 1.0;
        final double sx = (hMatrix[0] * du + hMatrix[1] * dv + hMatrix[2]) / den;
        final double sy = (hMatrix[3] * du + hMatrix[4] * dv + hMatrix[5]) / den;
        final rgb = _sampleBilinear(src, sx, sy);
        out.setPixelRgb(u, v, rgb[0], rgb[1], rgb[2]);
      }
    }
    return out;
  }

  static PhotoboothProcessResult _fallback(
    img.Image original,
    int w,
    int h,
    Uint8List input,
    int quality,
    String message,
  ) {
    List<int> bytes;
    try {
      bytes = img.encodeJpg(original, quality: quality);
    } catch (_) {
      bytes = input;
    }
    return PhotoboothProcessResult(
      bytes: Uint8List.fromList(bytes),
      matDetected: false,
      width: w,
      height: h,
      message: message,
    );
  }

  static bool _isMatColor(double r, double g, double b, MatColorRange range) {
    final rn = r / 255.0;
    final gn = g / 255.0;
    final bn = b / 255.0;
    final maxC = math.max(rn, math.max(gn, bn));
    final minC = math.min(rn, math.min(gn, bn));
    if (maxC <= 0.001) return false;
    final delta = maxC - minC;
    final saturation = delta / maxC;
    if (saturation < range.minSaturation || maxC < range.minValue) return false;

    double hue = 0;
    if (delta > 1e-6) {
      if (maxC == rn) {
        hue = 60 * (((gn - bn) / delta) % 6);
      } else if (maxC == gn) {
        hue = 60 * (((bn - rn) / delta) + 2);
      } else {
        hue = 60 * (((rn - gn) / delta) + 4);
      }
      if (hue < 0) hue += 360;
    }
    if (range.hueMin <= range.hueMax) {
      return hue >= range.hueMin && hue <= range.hueMax;
    }
    return hue >= range.hueMin || hue <= range.hueMax;
  }

  /// Решение СЛАУ 8×8 для гомографии: (u,v) -> (x,y).
  static List<double>? _solveHomography({
    required List<List<double>> dst,
    required List<List<double>> src,
  }) {
    final size = 8;
    final m = List.generate(size, (_) => List<double>.filled(size + 1, 0.0));
    for (int i = 0; i < 4; i++) {
      final u = dst[i][0];
      final v = dst[i][1];
      final x = src[i][0];
      final y = src[i][1];
      m[i * 2] = [u, v, 1, 0, 0, 0, -u * x, -v * x, x];
      m[i * 2 + 1] = [0, 0, 0, u, v, 1, -u * y, -v * y, y];
    }
    for (int col = 0; col < size; col++) {
      int pivot = col;
      for (int r = col + 1; r < size; r++) {
        if (m[r][col].abs() > m[pivot][col].abs()) pivot = r;
      }
      if (m[pivot][col].abs() < 1e-9) return null;
      if (pivot != col) {
        final tmp = m[col];
        m[col] = m[pivot];
        m[pivot] = tmp;
      }
      final div = m[col][col];
      for (int c = col; c <= size; c++) {
        m[col][c] /= div;
      }
      for (int r = 0; r < size; r++) {
        if (r == col) continue;
        final factor = m[r][col];
        if (factor == 0) continue;
        for (int c = col; c <= size; c++) {
          m[r][c] -= factor * m[col][c];
        }
      }
    }
    return List<double>.generate(size, (i) => m[i][size]);
  }

  static List<int> _sampleBilinear(img.Image image, double x, double y) {
    final w = image.width;
    final h = image.height;
    final cx = x.clamp(0.0, (w - 1).toDouble());
    final cy = y.clamp(0.0, (h - 1).toDouble());
    final x0 = cx.floor();
    final y0 = cy.floor();
    final x1 = math.min(x0 + 1, w - 1);
    final y1 = math.min(y0 + 1, h - 1);
    final fx = cx - x0;
    final fy = cy - y0;
    final p00 = image.getPixel(x0, y0);
    final p10 = image.getPixel(x1, y0);
    final p01 = image.getPixel(x0, y1);
    final p11 = image.getPixel(x1, y1);
    int mix(num a, num b, num c, num d) {
      final top = a * (1 - fx) + b * fx;
      final bottom = c * (1 - fx) + d * fx;
      final val = top * (1 - fy) + bottom * fy;
      return val.round().clamp(0, 255);
    }

    return [
      mix(p00.r, p10.r, p01.r, p11.r),
      mix(p00.g, p10.g, p01.g, p11.g),
      mix(p00.b, p10.b, p01.b, p11.b),
    ];
  }
}
