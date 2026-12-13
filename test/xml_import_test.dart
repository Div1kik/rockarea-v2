import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import 'package:rockarea/features/batch_routing/batch_routing_screen.dart';

void main() {
  test('projectsToXml round-trips through parseInternalXml', () {
    final project = BatchRoutingProject(
      id: 'batch-1',
      date: '2026-12-13 10:00',
      title: 'Партия тест',
      lithotypeId: 'unknown_rock',
      probes: [
        ProbeGroup(
          id: 'p1',
          code: 'Проба 1',
          plannedCount: 1,
          samples: [
            RoutedSample(
              sampleNo: '1',
              massBeforeG: 520.0,
              massAfterG: 500.0,
              diameterMm: 42.0,
              heightMm: 85.0,
              loadKn: 12.5,
            ),
          ],
        ),
      ],
    );

    final xmlText = BatchRoutingStorage.projectsToXml([project], operatorName: 'Иван');
    final doc = XmlDocument.parse(xmlText);

    expect(BatchRoutingStorage.isInternalXml(doc), isTrue);

    final report = DelimitedImportReport();
    final imported = BatchRoutingStorage.parseInternalXml(doc, report: report);

    expect(imported, hasLength(1));
    final parsed = imported.single;
    expect(parsed.title, 'Партия тест');
    final sample = parsed.probes.single.samples.single;
    expect(sample.massBeforeG, 520.0);
    expect(sample.massAfterG, 500.0);
    expect(sample.diameterMm, 42.0);
    expect(sample.heightMm, 85.0);
    expect(sample.loadKn, 12.5);
    expect(report.totalRows, 1);
    expect(report.importedSamples, 1);
    expect(report.skipped, isEmpty);
  });

  test('foreign JSON is converted to a mappable table', () {
    const raw = '{"data": ['
        '{"sample": "1", "load_kn": "12,5", "diameter_mm": "42"},'
        '{"sample": "2", "load_kn": "13", "diameter_mm": "43"}'
        ']}';

    final table = BatchRoutingStorage.foreignJsonToDelimited(raw);
    expect(table, contains('load_kn'));
    expect(table, contains('12,5'));

    final report = DelimitedImportReport();
    final projects = BatchRoutingStorage.parseCsvContent(table, fallbackTitle: 'JSON', report: report);
    expect(projects, hasLength(1));
    expect(projects.single.probes.single.samples, hasLength(2));
    expect(report.totalRows, 2);
    expect(report.importedSamples, 2);
  });

  test('foreign XML is converted to a mappable table', () {
    const raw = '<dataset>'
        '<record><sample>1</sample><diameter_mm>42</diameter_mm><height_mm>85</height_mm></record>'
        '<record><sample>2</sample><diameter_mm>43</diameter_mm><height_mm>86</height_mm></record>'
        '</dataset>';

    final doc = XmlDocument.parse(raw);
    expect(BatchRoutingStorage.isInternalXml(doc), isFalse);

    final table = BatchRoutingStorage.foreignXmlToDelimited(doc);
    expect(table, contains('diameter_mm'));

    final report = DelimitedImportReport();
    final projects = BatchRoutingStorage.parseCsvContent(table, fallbackTitle: 'XML', report: report);
    expect(projects, hasLength(1));
    expect(projects.single.probes.single.samples, hasLength(2));
    expect(report.totalRows, 2);
  });
}
