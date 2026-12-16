import 'package:flutter_test/flutter_test.dart';
import 'package:rockarea/features/deformation/deformation_screen.dart';

void main() {
  test('способ «Пресс» (основной) возвращает 4 показателя и сохраняется в JSON', () {
    final record = DeformationRecord(
      id: 'def-1',
      date: '16.12.2026 10:00',
      cipher: 'N5-1Дw',
    );
    // Для новых записей основной способ — пресс
    expect(record.methodBranch, 2);

    record.pressEGpa = 45.5;
    record.pressE0Gpa = 32.1;
    record.pressNu = 0.24;
    record.pressMu = 0.31;

    final res = record.calculate();
    expect(res['E'], 45.5);
    expect(res['E0'], 32.1);
    expect(res['nu'], closeTo(0.24, 1e-9));
    expect(res['mu'], closeTo(0.31, 1e-9));

    final restored = DeformationRecord.fromJson(record.toJson());
    expect(restored.methodBranch, 2);
    expect(restored.pressEGpa, 45.5);
    expect(restored.pressE0Gpa, 32.1);
    expect(restored.pressNu, 0.24);
    expect(restored.pressMu, 0.31);
  });

  test('пустые показания пресса не дают ложных значений E/E0', () {
    final record = DeformationRecord(id: 'def-2', date: '16.12.2026');
    final res = record.calculate();
    expect(res['E'], 0.0);
    expect(res['E0'], 0.0);
  });
}
