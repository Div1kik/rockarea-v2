import 'package:flutter_test/flutter_test.dart';

import 'package:rockarea/features/batch_routing/batch_routing_screen.dart';

void main() {
  test('parseCsvContent builds report with skipped rows and unmapped columns', () {
    const csv = 'Партия;Проба;Образец;d, мм;h, мм;Комментарий\n'
        'П-1;1;1;30;60;ok\n'
        ';;;\n'
        'П-1;2;2;31;61;ok\n';

    final report = DelimitedImportReport();
    final projects = BatchRoutingStorage.parseCsvContent(
      csv,
      fallbackTitle: 'T',
      report: report,
    );

    expect(projects.length, 1);
    expect(report.totalRows, 2);
    expect(report.importedSamples, 2);
    expect(report.skipped, hasLength(1));
    expect(report.skipped.single, contains('строка 3'));
    expect(report.ignoredColumns, contains('6. Комментарий'));
  });

  test('parseCsvContent works without a report object', () {
    const csv = 'Партия;Проба;d, мм;h, мм\nП-1;1;30;60\n';
    final projects = BatchRoutingStorage.parseCsvContent(csv, fallbackTitle: 'T');
    expect(projects, hasLength(1));
    expect(projects.single.probes.single.samples, hasLength(1));
  });
}
