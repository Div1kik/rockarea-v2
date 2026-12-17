import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'photobooth_ocr_templates.dart';
import 'photobooth_processor.dart';

class OcrResult {
  /// Распознанный текст (может быть пустым, если ничего не найдено).
  final String cipher;
  final double confidence;
  final int charCount;
  final bool found;

  const OcrResult({
    required this.cipher,
    required this.confidence,
    required this.charCount,
    required this.found,
  });

  static const empty = OcrResult(cipher: '', confidence: 0, charCount: 0, found: false);
}

class _GlyphTemplate {
  final String ch;
  final double aspect;
  final double relHeight;
  final List<int> rows; // 20 строк по 16-битной маске
  const _GlyphTemplate(this.ch, this.aspect, this.relHeight, this.rows);
}

class _CharBox {
  final int x0, y0, x1, y1, area;
  const _CharBox(this.x0, this.y0, this.x1, this.y1, this.area);
  int get w => x1 - x0 + 1;
  int get h => y1 - y0 + 1;
  double get cx => (x0 + x1) / 2.0;
  double get cy => (y0 + y1) / 2.0;
}

class _SheetResult {
  final String text;
  final double avgScore;
  final double minScore;
  final int charCount;
  const _SheetResult(this.text, this.avgScore, this.minScore, this.charCount);
}

/// Офлайн-распознавание шифра с экрана монитора на фото «Фотобудки».
///
/// Алгоритм:
///   1. находит на кадре светлый экран (наибольшая светлая область) и
///      выпрямляет его перспективу; если экрана нет — пробует текст по всему кадру;
///   2. перебирает 4 поворота (0/90/180/270) и выбирает лучший по уверенности;
///   3. бинаризует (Otsu), находит связные компоненты-символы, собирает строку;
///   4. сравнивает каждый символ со встроенными шаблонами глифов (9 шрифтов)
///      по IoU с учётом пропорций и высоты символа.
///
/// Публичный [resolveCipher] снимает неоднозначность латиница/кириллица
/// (C/С, K/К, O/О, P/Р ...) по списку известных шифров (экран ПК, партии).
class PhotoboothOcr {
  static List<_GlyphTemplate>? _templateCache;
  static List<int>? _pop16;

  static List<int> get _popCounts {
    final cached = _pop16;
    if (cached != null) return cached;
    final table = List<int>.filled(65536, 0);
    for (int i = 1; i < 65536; i++) {
      table[i] = table[i >> 1] + (i & 1);
    }
    _pop16 = table;
    return table;
  }

  static List<_GlyphTemplate> get _templates {
    final cached = _templateCache;
    if (cached != null) return cached;
    final list = <_GlyphTemplate>[];
    for (final m in kOcrTemplates) {
      final hex = m['m'] as String;
      final rows = List<int>.generate(hex.length ~/ 4, (i) => int.parse(hex.substring(i * 4, i * 4 + 4), radix: 16));
      list.add(_GlyphTemplate(
        m['c'] as String,
        (m['a'] as num).toDouble(),
        (m['r'] as num).toDouble(),
        rows,
      ));
    }
    _templateCache = list;
    return list;
  }

  /// Основная функция: распознаёт шифр на фото.
  static OcrResult recognize(Uint8List inputBytes) {
    final decoded = img.decodeImage(inputBytes);
    if (decoded == null) return OcrResult.empty;
    img.Image original;
    try {
      original = img.bakeOrientation(decoded);
    } catch (_) {
      original = decoded;
    }
    if (original.width < 40 || original.height < 40) return OcrResult.empty;

    // --- 1. Ищем экран (светлая область) и выпрямляем его ---
    final screen = _findScreenRect(original);
    if (screen != null) {
      final warped = PhotoboothProcessor.warpQuad(original, screen, maxSide: 900);
      if (warped != null) {
        final res = _recognizeBestRotation(warped);
        if (res != null && res.charCount >= 2 && res.avgScore >= 0.45) {
          return OcrResult(
            cipher: res.text,
            confidence: res.avgScore,
            charCount: res.charCount,
            found: res.text.length >= 3 && res.avgScore >= 0.5,
          );
        }
      }
    }

    // --- 2. Запасной путь: текст по всему кадру (например, белый текст на чёрном экране) ---
    final small = _resizeToMax(original, 1000);
    final res = _recognizeBestRotation(small);
    if (res == null) return OcrResult.empty;
    return OcrResult(
      cipher: res.text,
      confidence: res.avgScore,
      charCount: res.charCount,
      found: res.text.length >= 3 && res.avgScore >= 0.5,
    );
  }

  /// Уточняет распознанный шифр по списку известных кандидатов
  /// (снимает неоднозначность латиница/кириллица: C/С, K/К, O/О, P/Р и т.п.).
  static String resolveCipher(String ocrText, {List<String> candidates = const []}) {
    final cleaned = ocrText.trim();
    if (candidates.isEmpty) return cleaned;
    final canonOcr = _canonical(cleaned);
    String? best;
    int bestDist = 1 << 30;
    for (final raw in candidates) {
      final cand = raw.trim();
      if (cand.isEmpty) continue;
      final canonCand = _canonical(cand);
      if (canonCand == canonOcr) return cand;
      final d = _levenshtein(canonCand, canonOcr);
      if (d < bestDist) {
        bestDist = d;
        best = cand;
      }
    }
    if (best != null) {
      final len = math.max(_canonical(best).length, canonOcr.length);
      final allowed = len >= 6 ? 1 : 0;
      if (bestDist <= allowed) return best;
    }
    return cleaned;
  }

  // ---------------------------------------------------------------------
  // Поиск экрана на кадре
  // ---------------------------------------------------------------------

  static List<List<double>>? _findScreenRect(img.Image original) {
    final origW = original.width;
    final origH = original.height;
    final double scale = math.min(1.0, 420 / math.max(origW, origH));
    final int aw = math.max(1, (origW * scale).round());
    final int ah = math.max(1, (origH * scale).round());
    final img.Image small = scale < 1.0 ? img.copyResize(original, width: aw, height: ah) : original;

    final mask = Uint8List(aw * ah);
    int maskCount = 0;
    for (int y = 0; y < ah; y++) {
      for (int x = 0; x < aw; x++) {
        final p = small.getPixel(x, y);
        final r = p.r / 255.0;
        final g = p.g / 255.0;
        final b = p.b / 255.0;
        final mx = math.max(r, math.max(g, b));
        final mn = math.min(r, math.min(g, b));
        final sat = mx <= 0.001 ? 0.0 : (mx - mn) / mx;
        // Светлая поверхность экрана: высокая яркость, низкая насыщенность.
        if (mx >= 0.55 && sat <= 0.32) {
          mask[y * aw + x] = 1;
          maskCount++;
        }
      }
    }
    if (maskCount < aw * ah * 0.02) return null;

    // Наибольшая связная область (4-связность).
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
    if (best.length < aw * ah * 0.03 || best.length < 200) return null;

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
      // Слегка поджимаем внутрь, чтобы не захватить рамку/блики экрана.
      final ox = (x + (x - centerX) * -0.015).clamp(0.0, origW - 1.0);
      final oy = (y + (y - centerY) * -0.015).clamp(0.0, origH - 1.0);
      return [ox, oy];
    }

    return [toFull(tlIdx), toFull(trIdx), toFull(brIdx), toFull(blIdx)];
  }

  // ---------------------------------------------------------------------
  // Распознавание по 4 поворотам
  // ---------------------------------------------------------------------

  static _SheetResult? _recognizeBestRotation(img.Image sheet) {
    _SheetResult? best;
    double bestValue = -1;
    for (int quarter = 0; quarter < 4; quarter++) {
      final rot = quarter == 0 ? sheet : img.copyRotate(sheet, angle: 90 * quarter);
      final res = _recognizeSheet(rot);
      if (res == null) continue;
      // Оценка ориентации: средняя уверенность * вес по числу символов.
      final weight = res.charCount >= 3 ? 1.0 : 0.25;
      final value = res.avgScore * weight + math.min(res.charCount, 16) * 0.003;
      if (value > bestValue) {
        bestValue = value;
        best = res;
      }
    }
    return best;
  }

  // ---------------------------------------------------------------------
  // Распознавание одной ориентации листа
  // ---------------------------------------------------------------------

  static _SheetResult? _recognizeSheet(img.Image sheet) {
    final w = sheet.width;
    final h = sheet.height;
    if (w < 20 || h < 20) return null;

    final gray = Uint8List(w * h);
    double sum = 0;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = sheet.getPixel(x, y);
        final v = (p.r * 0.299 + p.g * 0.587 + p.b * 0.114).round().clamp(0, 255);
        gray[y * w + x] = v;
        sum += v;
      }
    }
    final mean = sum / (w * h);
    final darkBg = mean < 128;
    final th = _otsu(gray);

    final marginX = math.max(2, (w * 0.02).round());
    final marginY = math.max(2, (h * 0.02).round());
    final binary = Uint8List(w * h);
    for (int y = marginY; y < h - marginY; y++) {
      for (int x = marginX; x < w - marginX; x++) {
        final v = gray[y * w + x];
        final isText = darkBg ? (v > th) : (v < th);
        if (isText) binary[y * w + x] = 1;
      }
    }

    final comps = _components(binary, w, h);
    // Крупные компоненты — потенциальные буквы (линии рамки/мусор отсекаем).
    final tall = comps.where((c) {
      final ch = c.h;
      final cw = c.w;
      return ch >= math.max(5, (h * 0.04).round()) &&
          ch <= h * 0.35 &&
          cw <= w * 0.6 &&
          cw >= 2 &&
          c.area >= 8 &&
          ch / cw <= 6.0;
    }).toList();
    if (tall.isEmpty) return null;

    // Группируем в строки по вертикальному перекрытию.
    tall.sort((a, b) => a.cy.compareTo(b.cy));
    final lines = <List<_CharBox>>[];
    for (final c in tall) {
      bool placed = false;
      for (final line in lines) {
        int ly0 = line.first.y0, ly1 = line.first.y1;
        for (final l in line) {
          if (l.y0 < ly0) ly0 = l.y0;
          if (l.y1 > ly1) ly1 = l.y1;
        }
        final lineH = ly1 - ly0 + 1;
        if ((c.cy - (ly0 + ly1) / 2.0).abs() < math.max(lineH, c.h) * 0.7) {
          line.add(c);
          placed = true;
          break;
        }
      }
      if (!placed) lines.add([c]);
    }
    if (lines.isEmpty) return null;

    // Выбираем строку с наибольшим числом символов (затем по площади).
    List<_CharBox> bestLine = lines.first;
    int bestCount = bestLine.length;
    int bestArea = bestLine.fold<int>(0, (s, c) => s + c.area);
    for (final line in lines.skip(1)) {
      final cnt = line.length;
      final area = line.fold<int>(0, (s, c) => s + c.area);
      if (cnt > bestCount || (cnt == bestCount && area > bestArea)) {
        bestLine = line;
        bestCount = cnt;
        bestArea = area;
      }
    }

    int cap = 1;
    int ly0 = bestLine.first.y0, ly1 = bestLine.first.y1;
    int lx0 = bestLine.first.x0, lx1 = bestLine.first.x1;
    for (final c in bestLine) {
      if (c.h > cap) cap = c.h;
      if (c.y0 < ly0) ly0 = c.y0;
      if (c.y1 > ly1) ly1 = c.y1;
      if (c.x0 < lx0) lx0 = c.x0;
      if (c.x1 > lx1) lx1 = c.x1;
    }

    // Добавляем мелкие компоненты внутри полосы строки (дефисы, точки).
    final all = List<_CharBox>.from(bestLine);
    for (final c in comps) {
      if (bestLine.contains(c)) continue;
      if (c.area < 3) continue;
      if (c.x0 >= lx0 - 4 && c.x1 <= lx1 + 4 && c.cy >= ly0 - 2 && c.cy <= ly1 + 2) {
        all.add(c);
      }
    }
    all.sort((a, b) => a.x0.compareTo(b.x0));

    final templates = _templates;
    final pop = _popCounts;
    final sb = StringBuffer();
    double scoreSum = 0;
    double minScore = 1.0;
    int recognized = 0;

    for (final c in all) {
      final cw = c.w;
      final ch = c.h;
      if (ch < cap * 0.45) {
        // Дефис или точка.
        if (cw > ch * 1.4) {
          sb.write('-');
        } else {
          sb.write('.');
        }
        scoreSum += 0.9;
        minScore = math.min(minScore, 0.9);
        recognized++;
        continue;
      }

      final ar = cw / ch;
      final rows = _glyphRows(gray, w, h, c, darkBg);
      final relh = ch / cap;
      double bestScore = -9;
      String bestCh = '?';
      for (final t in templates) {
        final arPen = (math.log(math.max(1e-3, ar / t.aspect))).abs();
        if (arPen > 0.55) continue;
        final iou = _iouShift(rows, t.rows, pop);
        final score = iou - 0.05 * math.min(arPen, 1.2) - 0.25 * (relh - t.relHeight).abs();
        if (score > bestScore) {
          bestScore = score;
          bestCh = t.ch;
        }
      }
      sb.write(bestCh);
      scoreSum += bestScore;
      minScore = math.min(minScore, bestScore);
      recognized++;
    }

    if (recognized == 0) return null;
    final text = sb.toString().trim();
    if (text.isEmpty) return null;
    return _SheetResult(text, scoreSum / recognized, minScore, recognized);
  }

  /// Нормализует глиф в сетку 16×20 (с сохранением пропорций) и возвращает
  /// 20 строк по 16-битной маске.
  static List<int> _glyphRows(Uint8List gray, int w, int h, _CharBox box, bool darkBg) {
    const int gw = 16, gh = 20;
    final cw = box.w;
    final ch = box.h;
    final scale = math.min(gw / cw, gh / ch);
    final nw = math.max(1, (cw * scale).round());
    final nh = math.max(1, (ch * scale).round());
    final ox = (gw - nw) ~/ 2;
    final oy = (gh - nh) ~/ 2;

    final rows = List<int>.filled(gh, 0);
    for (int y = 0; y < gh; y++) {
      final sy = y - oy;
      if (sy < 0 || sy >= nh) continue;
      final srcY = box.y0 + (sy + 0.5) * ch / nh - 0.5;
      int mask = 0;
      for (int x = 0; x < gw; x++) {
        final sx = x - ox;
        if (sx < 0 || sx >= nw) continue;
        final srcX = box.x0 + (sx + 0.5) * cw / nw - 0.5;
        final val = _sampleTextness(gray, w, h, srcX, srcY, darkBg);
        if (val > 0.35) {
          mask |= 1 << (gw - 1 - x);
        }
      }
      rows[y] = mask;
    }
    return rows;
  }

  static double _sampleTextness(Uint8List gray, int w, int h, double x, double y, bool darkBg) {
    final cx = x.clamp(0.0, (w - 1).toDouble());
    final cy = y.clamp(0.0, (h - 1).toDouble());
    final x0 = cx.floor();
    final y0 = cy.floor();
    final x1 = math.min(x0 + 1, w - 1);
    final y1 = math.min(y0 + 1, h - 1);
    final fx = cx - x0;
    final fy = cy - y0;
    double val(int px, int py) {
      final v = gray[py * w + px] / 255.0;
      // Текст тёмный на светлом фоне (darkBg=false) или светлый на тёмном (darkBg=true).
      return darkBg ? v : (1.0 - v);
    }

    final top = val(x0, y0) * (1 - fx) + val(x1, y0) * fx;
    final bottom = val(x0, y1) * (1 - fx) + val(x1, y1) * fx;
    return top * (1 - fy) + bottom * fy;
  }

  static double _iouShift(List<int> a, List<int> b, List<int> pop) {
    double best = 0;
    const rows = 20;
    for (int dy = -1; dy <= 1; dy++) {
      for (int dx = -1; dx <= 1; dx++) {
        int inter = 0;
        int uni = 0;
        for (int y = 0; y < rows; y++) {
          final sy = y - dy;
          final ra = a[y];
          int rb = 0;
          if (sy >= 0 && sy < rows) {
            rb = b[sy];
            if (dx > 0) {
              rb = (rb << dx) & 0xFFFF;
            } else if (dx < 0) {
              rb = rb >> (-dx);
            }
          }
          inter += pop[ra & rb];
          uni += pop[(ra | rb) & 0xFFFF];
        }
        if (uni > 0) {
          final v = inter / uni;
          if (v > best) best = v;
        }
      }
    }
    return best;
  }

  static List<_CharBox> _components(Uint8List binary, int w, int h) {
    final visited = Uint8List(w * h);
    final out = <_CharBox>[];
    final stack = <int>[];
    for (int i = 0; i < w * h; i++) {
      if (binary[i] == 0 || visited[i] == 1) continue;
      stack.clear();
      stack.add(i);
      visited[i] = 1;
      int x0 = i % w, x1 = x0, y0 = i ~/ w, y1 = y0, area = 0;
      while (stack.isNotEmpty) {
        final cur = stack.removeLast();
        area++;
        final cx = cur % w;
        final cy = cur ~/ w;
        if (cx < x0) x0 = cx;
        if (cx > x1) x1 = cx;
        if (cy < y0) y0 = cy;
        if (cy > y1) y1 = cy;
        for (int dy = -1; dy <= 1; dy++) {
          for (int dx = -1; dx <= 1; dx++) {
            if (dx == 0 && dy == 0) continue;
            final nx = cx + dx;
            final ny = cy + dy;
            if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
            final ni = ny * w + nx;
            if (binary[ni] == 1 && visited[ni] == 0) {
              visited[ni] = 1;
              stack.add(ni);
            }
          }
        }
      }
      out.add(_CharBox(x0, y0, x1, y1, area));
    }
    return out;
  }

  static int _otsu(Uint8List gray) {
    final hist = List<int>.filled(256, 0);
    for (final v in gray) {
      hist[v]++;
    }
    final total = gray.length;
    double sumAll = 0;
    for (int i = 0; i < 256; i++) {
      sumAll += i * hist[i];
    }
    double sumB = 0;
    int wB = 0;
    double maxVar = 0;
    int threshold = 128;
    for (int i = 0; i < 256; i++) {
      wB += hist[i];
      if (wB == 0) continue;
      final wF = total - wB;
      if (wF == 0) break;
      sumB += i * hist[i];
      final mB = sumB / wB;
      final mF = (sumAll - sumB) / wF;
      final v = wB * wF * (mB - mF) * (mB - mF);
      if (v > maxVar) {
        maxVar = v;
        threshold = i;
      }
    }
    return threshold;
  }

  static img.Image _resizeToMax(img.Image src, int maxSide) {
    final m = math.max(src.width, src.height);
    if (m <= maxSide) return src;
    final k = maxSide / m;
    return img.copyResize(src, width: math.max(1, (src.width * k).round()), height: math.max(1, (src.height * k).round()));
  }

  // ---------------------------------------------------------------------
  // Снятие омоглифов латиница/кириллица
  // ---------------------------------------------------------------------

  static const Map<String, String> _homoglyphs = {
    'А': 'A', 'В': 'B', 'С': 'C', 'Е': 'E', 'Н': 'H', 'К': 'K', 'М': 'M', 'О': 'O',
    'Р': 'P', 'Т': 'T', 'Х': 'X', 'У': 'Y', 'а': 'a', 'в': 'b', 'с': 'c', 'е': 'e',
    'н': 'h', 'к': 'k', 'м': 'm', 'о': 'o', 'р': 'p', 'т': 't', 'х': 'x', 'у': 'y',
  };

  static String _canonical(String s) {
    final sb = StringBuffer();
    for (final ch in s.split('')) {
      sb.write(_homoglyphs[ch] ?? ch);
    }
    return sb.toString();
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    var cur = List<int>.filled(b.length + 1, 0);
    for (int i = 1; i <= a.length; i++) {
      cur[0] = i;
      for (int j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
      }
      final tmp = prev;
      prev = cur;
      cur = tmp;
    }
    return prev[b.length];
  }
}
