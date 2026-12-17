import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'core/auth_service.dart';
import 'features/account/account_screen.dart';
import 'features/archive/archive_screen.dart';
import 'features/auth/startup_gate.dart';
import 'features/batch_routing/batch_routing_screen.dart';
import 'features/calculator/circle_calculator_screen.dart';
import 'features/chat/chat_screen.dart';
import 'features/deformation/deformation_screen.dart';
import 'features/protodyakonov/protodyakonov_screen.dart';
import 'features/segmentation/vector_polygon_editor.dart';
import 'features/files/rockarea_files_screen.dart';
import 'features/hub/hub_screen.dart';
import 'features/photobooth/photobooth_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AuthService.instance.init();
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
      builder: (context, child) {
        return Shortcuts(
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              DismissIntent: CallbackAction<DismissIntent>(onInvoke: (_) {
                final nav = Navigator.maybeOf(context);
                if (nav != null && nav.canPop()) {
                  nav.maybePop();
                }
                return null;
              }),
            },
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: const StartupGate(),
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
    final bool compact = MediaQuery.sizeOf(context).width < 600;

    final List<Widget> primaryModules = [
      _ModuleCard(
        title: 'Проработка партии',
        subtitle: 'Пробы и число образцов, маршрут по испытаниям, сводная таблица и выгрузка по шаблонам',
        icon: Icons.account_tree_outlined,
        accent: const Color(0xFF059669),
        tint: const Color(0xFFECFDF5),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BatchRoutingModuleScreen()),
          );
        },
      ),
      _ModuleCard(
        title: 'Хаб лаборатории',
        subtitle: 'Папки, партии и фотографии с подписями; импорт локальных партий',
        icon: Icons.photo_library_outlined,
        accent: const Color(0xFF7C3AED),
        tint: const Color(0xFFF5F3FF),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const HubScreen()),
          );
        },
      ),
      _ModuleCard(
        title: 'Фотобудка',
        subtitle: 'Съёмка пробы на подложке: авто-обрезка кадра и имя файла по шифру с экрана',
        icon: Icons.camera_enhance_outlined,
        accent: const Color(0xFF0284C7),
        tint: const Color(0xFFE0F2FE),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const PhotoboothScreen()),
          );
        },
      ),
    ];

    final List<Widget> testModules = [
      _ModuleCard(
        title: 'Планиметрия и нагрузка (ГОСТ)',
        subtitle: 'Съёмка на А4, оконтуривание керна, площади и σр / Rc',
        icon: Icons.camera_alt_outlined,
        accent: const Color(0xFF2563EB),
        tint: const Color(0xFFEFF6FF),
        onTap: () => _showImageSourceDialog(context),
      ),
      _ModuleCard(
        title: 'Геометрия сечения керна',
        subtitle: 'Площадь и длина окружности по диаметру d или радиусу r (мм/см/м)',
        icon: Icons.circle_outlined,
        accent: const Color(0xFFF97316),
        tint: const Color(0xFFFFF7ED),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CircleCalculatorScreen()),
          );
        },
      ),
      _ModuleCard(
        title: 'Деформации (E, E₀, ν, μ)',
        subtitle: 'Пошаговый расчёт по щебню: инденторы ГОСТ 24941, Протодьяконов, график',
        icon: Icons.analytics_outlined,
        accent: const Color(0xFF059669),
        tint: const Color(0xFFECFDF5),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DeformationModuleScreen()),
          );
        },
      ),
      _ModuleCard(
        title: 'Копер Протодьяконова (ГОСТ 21153.1)',
        subtitle: 'Расчёт крепости f и Rc по щебню, памятка по массе навесок и ударам',
        icon: Icons.hardware_outlined,
        accent: const Color(0xFFF97316),
        tint: const Color(0xFFFFF7ED),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ProtodyakonovModuleScreen()),
          );
        },
      ),
      const _ModuleCard(
        title: 'Закладочные смеси',
        subtitle: 'Модуль в разработке — появится в следующих обновлениях',
        icon: Icons.science_outlined,
        accent: Color(0xFF94A3B8),
        tint: Color(0xFFE2E8F0),
      ),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('ROCKAREA LAB'),
        centerTitle: !isDesktop,
        actions: [
          IconButton(
            icon: const Icon(Icons.forum_outlined, color: Color(0xFF7C3AED)),
            tooltip: 'Чат сотрудников',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ChatScreen()),
              );
            },
          ),
          AnimatedBuilder(
            animation: AuthService.instance,
            builder: (context, _) {
              final auth = AuthService.instance;
              return IconButton(
                icon: Icon(
                  auth.isLoggedIn ? Icons.verified_user_outlined : Icons.account_circle_outlined,
                  color: auth.isLoggedIn ? const Color(0xFF059669) : const Color(0xFF475569),
                ),
                tooltip: auth.isLoggedIn
                    ? '${auth.user!.displayName} · ${auth.user!.role.label}'
                    : 'Аккаунт и сервер (локальный режим)',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AccountScreen()),
                  );
                },
              );
            },
          ),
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
          final double sidePadding = constraints.maxWidth >= 900 ? 28 : 16;
          final double maxWidth = constraints.maxWidth >= 900 ? 1160 : 720;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: ListView(
                padding: EdgeInsets.fromLTRB(sidePadding, 18, sidePadding, 28),
                children: [
                  _HomeHero(compact: compact),
                  const SizedBox(height: 22),
                  const Row(
                    children: [
                      Expanded(child: Divider(color: Color(0xFFE2E8F0), height: 1)),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'ИНСТРУМЕНТЫ ЛАБОРАТОРИИ',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF64748B), letterSpacing: 1.4),
                        ),
                      ),
                      Expanded(child: Divider(color: Color(0xFFE2E8F0), height: 1)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _ResponsiveModuleGrid(modules: primaryModules),
                  const SizedBox(height: 18),
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ExpansionTile(
                      key: const PageStorageKey<String>('test_modules_section'),
                      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      leading: const Icon(Icons.science_outlined, color: Color(0xFF2563EB)),
                      title: const Text(
                        'Модули испытаний',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                      ),
                      subtitle: Text(
                        'Планиметрия, деформации, прочность и др. (${testModules.length})',
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                      ),
                      children: [
                        _ResponsiveModuleGrid(modules: testModules),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ResponsiveModuleGrid extends StatelessWidget {
  final List<Widget> modules;
  const _ResponsiveModuleGrid({required this.modules});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, grid) {
        const double gap = 14.0;
        final int columns = grid.maxWidth >= 1000 ? 3 : (grid.maxWidth >= 620 ? 2 : 1);
        final double cardWidth = (grid.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          alignment: WrapAlignment.center,
          children: [
            for (final card in modules) SizedBox(width: cardWidth, child: card),
          ],
        );
      },
    );
  }
}

class _HomeHero extends StatelessWidget {
  final bool compact;
  const _HomeHero({required this.compact});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: compact ? 18 : 28, vertical: compact ? 20 : 26),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFEFF6FF), Color(0xFFFFFFFF)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: Column(
        children: [
          OrangeCrystalLogo(size: compact ? 72 : 84),
          const SizedBox(height: 10),
          Text(
            'Геотехническая лаборатория',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: compact ? 16 : 19, color: const Color(0xFF0F172A)),
          ),
          const SizedBox(height: 6),
          const Text(
            'Планиметрия керна, прочность, деформации и паспортизация партий в одном приложении.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, height: 1.35, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const _HeroChip(icon: Icons.devices_outlined, label: 'ПК и смартфон'),
              const _HeroChip(icon: Icons.verified_outlined, label: 'ГОСТ 24941 · 21153'),
              const _HeroChip(icon: Icons.inventory_2_outlined, label: 'Партии и архив'),
              AnimatedBuilder(
                animation: AuthService.instance,
                builder: (context, _) {
                  final auth = AuthService.instance;
                  if (auth.isLoggedIn) {
                    return _HeroChip(
                      icon: Icons.person_outline,
                      label: '${auth.user!.displayName} · ${auth.user!.role.label}',
                    );
                  }
                  return const _HeroChip(icon: Icons.cloud_off_outlined, label: 'Локальный режим');
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroChip extends StatelessWidget {
  final IconData icon;
  final String label;
  const _HeroChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: const Color(0xFF2563EB)),
          const SizedBox(width: 5),
          Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
        ],
      ),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final Color tint;
  final VoidCallback? onTap;

  const _ModuleCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.tint,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bool enabled = onTap != null;
    final Color effectiveAccent = enabled ? accent : const Color(0xFF94A3B8);
    final Color effectiveTint = enabled ? tint : const Color(0xFFE2E8F0);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 104),
      child: Card(
        margin: EdgeInsets.zero,
        color: enabled ? Colors.white : const Color(0xFFF1F5F9),
        elevation: enabled ? 1.2 : 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(color: effectiveTint, borderRadius: BorderRadius.circular(13)),
                  child: Icon(icon, color: effectiveAccent, size: 23),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              height: 1.2,
                              color: enabled ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                            ),
                          ),

                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.3,
                          color: enabled ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
                if (enabled) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right, color: Color(0xFF94A3B8)),
                ],
              ],
            ),
          ),
        ),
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