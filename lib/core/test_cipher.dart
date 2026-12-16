import '../features/batch_routing/batch_routing_screen.dart';

/// Единая система шифров испытаний.
///
/// Шифр образца/испытания:
///   [Объект][№ пробы]-[№ образца][Код испытания][Код состояния]
/// Пример: объект «N», проба 5, образец 1, сжатие («С»), влажное состояние («w»)
///   → N5-1Сw
///
/// Коды состояний: n — естественное, w — водонасыщенное, c — сухое (в модели хранится как 'd').
/// Коды испытаний:
///   В  — влажность              Г  — геометрия/обмер
///   П  — плотность              С  — сжатие (Rc)
///   Р  — растяжение             Б  — бразильский (раскалывание)
///   Ш  — сферический индентор   У  — ультразвук (УЗК)
///   К  — копёр Протодьяконова   Сц — срез со сжатием
///   Т  — трёхосное сжатие       Сд — сдвиг по распилу/трещине
///   Д  — деформационные характеристики
class TestCipher {
  static const String moisture = 'В';
  static const String dimensions = 'Г';
  static const String waterDensity = 'П';
  static const String compression = 'С';
  static const String tension = 'Р';
  static const String brazilian = 'Б';
  static const String spheres = 'Ш';
  static const String ultrasonic = 'У';
  static const String protodyakonov = 'К';
  static const String shearCompression = 'Сц';
  static const String triaxial = 'Т';
  static const String shearAlong = 'Сд';
  static const String deformation = 'Д';

  static String conditionCode(String condition) {
    switch (condition.trim().toLowerCase()) {
      case 'd':
      case 'c':
        return 'c';
      case 'w':
        return 'w';
      default:
        return 'n';
    }
  }

  static String pressCode(PressTestKind kind) {
    switch (kind) {
      case PressTestKind.compression:
        return compression;
      case PressTestKind.tension:
        return tension;
      case PressTestKind.brazilian:
        return brazilian;
      case PressTestKind.spheres:
        return spheres;
    }
  }

  static String routeCode(TestRouteType route, {PressTestKind? pressKind}) {
    switch (route) {
      case TestRouteType.moisture:
        return moisture;
      case TestRouteType.dimensions:
        return dimensions;
      case TestRouteType.waterDensity:
        return waterDensity;
      case TestRouteType.press:
        return pressCode(pressKind ?? PressTestKind.compression);
      case TestRouteType.ultrasonic:
        return ultrasonic;
      case TestRouteType.protodyakonov:
        return protodyakonov;
      case TestRouteType.shearCompression:
        return shearCompression;
      case TestRouteType.triaxialCompression:
        return triaxial;
      case TestRouteType.shearAlong:
        return shearAlong;
      case TestRouteType.deformation:
        return deformation;
    }
  }

  /// Номер пробы из кода пробы: «Проба 5» → «5», «5» → «5», «A-12» → «12»,
  /// если цифр нет — очищенный код пробы.
  static String probeNumber(String probeCode) {
    final matches = RegExp(r'\d+').allMatches(probeCode.trim()).toList();
    if (matches.isNotEmpty) return matches.last.group(0)!;
    return _clean(probeCode);
  }

  static String _clean(String raw) =>
      raw.trim().replaceAll(RegExp(r'[\s/\\:*?"<>|]+'), '');

  /// Шифр пробы (без образца и испытания): [Объект][№ пробы].
  static String probeCipher({required String objectName, required String probeCode}) {
    final obj = _clean(objectName);
    final num = probeNumber(probeCode);
    return '$obj$num';
  }

  /// Шифр испытания образца: [Объект][№ пробы]-[№ образца][Код испытания][Состояние].
  static String sampleCipher({
    required String objectName,
    required String probeCode,
    required String sampleNo,
    required String testCode,
    required String condition,
  }) {
    final obj = _clean(objectName);
    final num = probeNumber(probeCode);
    final sample = _clean(sampleNo);
    return '$obj$num-$sample$testCode${conditionCode(condition)}';
  }

  /// Наиболее подходящий код испытания для образца по маршрутам пробы.
  /// Используется для подписи фотографий при миграции в хаб.
  static String testCodeForSample(ProbeGroup probe, RoutedSample sample) {
    final routes = probe.routes;
    if (routes.contains(TestRouteType.press)) {
      return pressCode(sample.pressKind);
    }
    if (routes.contains(TestRouteType.shearCompression)) return shearCompression;
    if (routes.contains(TestRouteType.triaxialCompression)) return triaxial;
    if (routes.contains(TestRouteType.shearAlong)) return shearAlong;
    if (routes.contains(TestRouteType.deformation)) return deformation;
    if (routes.contains(TestRouteType.ultrasonic)) return ultrasonic;
    if (routes.contains(TestRouteType.moisture)) return moisture;
    if (routes.contains(TestRouteType.waterDensity)) return waterDensity;
    if (routes.contains(TestRouteType.dimensions)) return dimensions;
    if (routes.contains(TestRouteType.protodyakonov)) return protodyakonov;
    return 'Ф';
  }
}
