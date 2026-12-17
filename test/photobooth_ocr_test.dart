import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/core/photobooth_ocr.dart';

void main() {
  test('OCR белого экрана: шифр с монитора распознаётся и уточняется по кандидату', () {
    final bytes = File('test/fixtures/photobooth_ocr_scene_white.png').readAsBytesSync();
    final res = PhotoboothOcr.recognize(bytes);
    expect(res.found, isTrue, reason: 'conf=${res.confidence} raw=${res.cipher}');
    expect(res.confidence, greaterThan(0.5));
    expect(
      PhotoboothOcr.resolveCipher(res.cipher, candidates: ['CK9-130-UCSN-П']),
      'CK9-130-UCSN-П',
    );
  });

  test('OCR тёмного экрана с белым текстом (стиль полноэкранного экрана приложения)', () {
    final bytes = File('test/fixtures/photobooth_ocr_scene_black.png').readAsBytesSync();
    final res = PhotoboothOcr.recognize(bytes);
    expect(res.found, isTrue, reason: 'conf=${res.confidence} raw=${res.cipher}');
    expect(
      PhotoboothOcr.resolveCipher(res.cipher, candidates: ['N5-1Сw']),
      'N5-1Сw',
    );
  });

  test('resolveCipher снимает омоглифы латиница/кириллица и мелкие ошибки OCR', () {
    expect(PhotoboothOcr.resolveCipher('N5-1Cw', candidates: ['N5-1Сw']), 'N5-1Сw');
    expect(PhotoboothOcr.resolveCipher('CК9-130-UCSN-П', candidates: ['CK9-130-UCSN-П']), 'CK9-130-UCSN-П');
    expect(PhotoboothOcr.resolveCipher(' N5-1Сw ', candidates: []), 'N5-1Сw');
    expect(PhotoboothOcr.resolveCipher('XXXX', candidates: ['YYYYY']), 'XXXX');
  });
}
