import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'features/archive/archive_screen.dart';
import 'features/batch_routing/batch_routing_screen.dart';
import 'features/calculator/circle_calculator_screen.dart';
import 'features/deformation/deformation_screen.dart';
import 'features/protodyakonov/protodyakonov_screen.dart';
import 'features/segmentation/vector_polygon_editor.dart';
import 'features/files/rockarea_files_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RockAreaApp());
}

class RockAreaApp extends StatelessWidget {
  const RockAreaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RockArea',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2563EB),
          primary: const Color(0xFF2563EB),
          secondary: const Color(0xFFF97316),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          elevation: 0.5,
          iconTheme: IconThemeData(color: Color(0xFF0F172A)),
          titleTextStyle: TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      home: const MainMenuScreen(),
    );
  }
}

class MainMenuScreen extends StatelessWidget {
  const MainMenuScreen({super.key});

  Future<void> _openImageForSegmentation(BuildContext context, String path) async {
    if (!context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => VectorPolygonEditor(imagePath: path)));
  }

  Future<void> _showImageSourceDialog(BuildContext context) async {
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

    if (isDesktop) {
      final picked = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: false);
      final path = picked?.files.single.path;
      if (path != null && context.mounted) {
        await _openImageForSegmentation(context, path);
      }
      return;
    }

    final ImagePicker picker = ImagePicker();
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Фото для замера на А4', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A))),
            const SizedBox(height: 14),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined, color: Color(0xFF2563EB)),
              title: const Text('Сделать фото камерой', style: TextStyle(fontWeight: FontWeight.w600)),
              onTap: () async {
                Navigator.pop(ctx);
                final XFile? file = await picker.pickImage(source: ImageSource.camera, maxWidth: 2400, maxHeight: 2400, imageQuality: 95);
                if (file != null && context.mounted) {
                  await _openImageForSegmentation(context, file.path);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: Color(0xFFF97316)),
              title: const Text('Выбрать фото из галереи', style: TextStyle(fontWeight: FontWeight.w600)),
              onTap: () async {
                Navigator.pop(ctx);
                final XFile? file = await picker.pickImage(source: ImageSource.gallery, maxWidth: 2400, maxHeight: 2400, imageQuality: 95);
                if (file != null && context.mounted) {
                  await _openImageForSegmentation(context, file.path);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined, color: Color(0xFF475569)),
              title: const Text('Выбрать файл', style: TextStyle(fontWeight: FontWeight.w600)),
              onTap: () async {
                Navigator.pop(ctx);
                final picked = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: false);
                final path = picked?.files.single.path;
                if (path != null && context.mounted) {
                  await _openImageForSegmentation(context, path);
                }
              },
            ),
          ],
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('ROCKAREA LAB'),
        centerTitle: !isDesktop,
        actions: [
          IconButton(
            icon: const Icon(Icons.snippet_folder_outlined, color: Color(0xFF0F766E)),
            tooltip: 'Файлы RockArea (экспорт/фото)',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const RockAreaFilesScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.folder_outlined, color: Color(0xFF2563EB)),
            tooltip: 'Архив испытаний',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ArchiveScreen()),
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          final contentWidth = wide ? 1100.0 : 700.0;
          final horizontal = wide ? 24.0 : 16.0;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: contentWidth),
              child: ListView(
                padding: EdgeInsets.symmetric(horizontal: horizontal, vertical: 20),
                children: [

          // Шапка с теплым логотипом
          const Center(child: OrangeCrystalLogo(size: 90)),
          const SizedBox(height: 24),
          const Text(
            'ИНСТРУМЕНТЫ ЛАБОРАТОРИИ',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF64748B), letterSpacing: 1.2),
          ),
          const SizedBox(height: 12),

          // Карточка 1: Планиметрия и расчет нагрузок ГОСТ 24941-81
          Builder(
            builder: (context) {
              final cards = <Widget>[
                    Card(
                      color: Colors.white,
                      elevation: 1.5,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _showImageSourceDialog(context),
                        child: const Padding(
                          padding: EdgeInsets.all(16),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 22,
                                backgroundColor: Color(0xFFEFF6FF),
                                child: Icon(Icons.camera_alt, color: Color(0xFF2563EB), size: 22),
                              ),
                              SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Планиметрия и нагрузка (ГОСТ)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A))),
                                    SizedBox(height: 3),
                                    Text('Съемка на А4, оконтуривание керна, расчет площадей и σр / Rc', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right, color: Color(0xFF94A3B8)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Карточка 2: Калькулятор круга / калибра керна
                    Card(
                      color: Colors.white,
                      elevation: 1.5,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const CircleCalculatorScreen()),
                          );
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(16),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 22,
                                backgroundColor: Color(0xFFFFF7ED),
                                child: Icon(Icons.circle_outlined, color: Color(0xFFF97316), size: 22),
                              ),
                              SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Геометрия сечения керна', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A))),
                                    SizedBox(height: 3),
                                    Text('Площадь и длина окружности по диаметру d или радиусу r (мм/см/м)', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right, color: Color(0xFF94A3B8)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Карточка 3: Деформационные характеристики (Инденторы / Протодьяконов / Пористость)
                    Card(
                      color: Colors.white,
                      elevation: 1.5,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const DeformationModuleScreen()),
                          );
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(16),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 22,
                                backgroundColor: Color(0xFFECFDF5),
                                child: Icon(Icons.analytics_outlined, color: Color(0xFF059669), size: 22),
                              ),
                              SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Деформации (E, E₀, ν, μ)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A))),
                                    SizedBox(height: 3),
                                    Text('Пошаговый расчет по щебню: инденторы ГОСТ 24941, Протодьяконов, график', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right, color: Color(0xFF94A3B8)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Карточка 4: Метод толчения по М. М. Протодьяконову (ГОСТ 21153.1-75)
                    Card(
                      color: Colors.white,
                      elevation: 1.5,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const ProtodyakonovModuleScreen()),
                          );
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(16),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 22,
                                backgroundColor: Color(0xFFFFF7ED),
                                child: Icon(Icons.hardware, color: Color(0xFFF97316), size: 22),
                              ),
                              SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Копер Протодьяконова (ГОСТ 21153.1)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A))),
                                    SizedBox(height: 3),
                                    Text('Расчет крепости f и Rc по щебню, памятка по массе навесок и ударам', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right, color: Color(0xFF94A3B8)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Карточка 6: Проработка партии (маршрутизация проб и сводная таблица)
                    Card(
                      color: Colors.white,
                      elevation: 1.5,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const BatchRoutingModuleScreen()),
                          );
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(16),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 22,
                                backgroundColor: Color(0xFFECFDF5),
                                child: Icon(Icons.account_tree_outlined, color: Color(0xFF059669), size: 22),
                              ),
                              SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Проработка партии', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A))),
                                    SizedBox(height: 3),
                                    Text('Пробы и число образцов, маршрут по испытаниям, сводная таблица и пакет для ПК', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right, color: Color(0xFF94A3B8)),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Карточка 7: Задел на будущее
                    Card(
                      color: const Color(0xFFF1F5F9),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: const Padding(
                        padding: EdgeInsets.all(16),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 22,
                              backgroundColor: Color(0xFFE2E8F0),
                              child: Icon(Icons.science_outlined, color: Color(0xFF94A3B8), size: 22),
                            ),
                            SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Точечная нагрузка (Франклин / Is)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF64748B))),
                                  SizedBox(height: 3),
                                  Text('Модуль в разработке для следующих обновлений', style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ];
              if (!wide) return Column(children: [for (final c in cards) c]);
              final cardWidth = (contentWidth - (horizontal * 2) - 12) / 2;
              return Wrap(
                spacing: 12,
                runSpacing: 0,
                children: [
                  for (final c in cards)
                    SizedBox(width: cardWidth.clamp(420.0, 620.0), child: c),
                ],
              );
            },
          ),        ],
      ),
            ),
          );
        },
      ),
    );
  }
}

class OrangeCrystalLogo extends StatelessWidget {
  final double size;
  const OrangeCrystalLogo({super.key, this.size = 110});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: Size(size, size),
          painter: _OrangeCrystalPainter(),
        ),
        const SizedBox(height: 8),
        const Text(
          'ROCKAREA',
          style: TextStyle(
            color: Color(0xFF0F172A),
            fontWeight: FontWeight.w900,
            fontSize: 18,
            letterSpacing: 5,
          ),
        ),
      ],
    );
  }
}

class _OrangeCrystalPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.width;

    final bgRRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, s, s),
      Radius.circular(s * 0.24),
    );
    canvas.drawRRect(bgRRect, Paint()..color = const Color(0xFFFFF7ED));
    canvas.drawRRect(
      bgRRect,
      Paint()
        ..color = const Color(0xFFFDBA74).withOpacity(0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final pTop = Offset(s * 0.50, s * 0.20);
    final pLeft = Offset(s * 0.28, s * 0.36);
    final pRight = Offset(s * 0.72, s * 0.36);
    final pCenter = Offset(s * 0.50, s * 0.46);
    final pMidL = Offset(s * 0.36, s * 0.58);
    final pMidR = Offset(s * 0.64, s * 0.58);
    final pBottom = Offset(s * 0.50, s * 0.74);

    void drawFacet(List<Offset> points, Color color) {
      final path = Path()..moveTo(points[0].dx, points[0].dy);
      for (int i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx, points[i].dy);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = color);
    }

    drawFacet([pTop, pLeft, pCenter], const Color(0xFFFB923C));
    drawFacet([pTop, pRight, pCenter], const Color(0xFFFDBA74));
    drawFacet([pLeft, pMidL, pBottom], const Color(0xFFEA580C));
    drawFacet([pMidL, pMidR, pBottom], const Color(0xFFF97316));
    drawFacet([pRight, pMidR, pBottom], const Color(0xFFC2410C));

    void drawNode(Offset o, Color inner) {
      canvas.drawCircle(o, s * 0.024, Paint()..color = inner);
      canvas.drawCircle(o, s * 0.024, Paint()..color = Colors.white..strokeWidth = 1.8..style = PaintingStyle.stroke);
    }

    drawNode(pTop, const Color(0xFFEA580C));
    drawNode(pLeft, const Color(0xFFEA580C));
    drawNode(pRight, const Color(0xFFEA580C));
    drawNode(pMidL, const Color(0xFFF97316));
    drawNode(pMidR, const Color(0xFFF97316));
    drawNode(pBottom, Colors.white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}