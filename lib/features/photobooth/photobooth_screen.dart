import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api_client.dart';
import '../../core/auth_service.dart';
import '../../core/photobooth_ocr.dart';
import '../../core/photobooth_processor.dart';
import '../../core/photobooth_service.dart';
import '../../core/test_cipher.dart';
import '../account/account_screen.dart';
import '../batch_routing/batch_routing_screen.dart';

/// Модуль «Фотобудка»: съёмка сцены (монитор с шифром + сине-голубая подложка
/// с пробой и линейкой), автоматическая обрезка кадра до подложки и
/// сохранение файла с именем шифра, показанного на экране ПК.
class PhotoboothScreen extends StatefulWidget {
  const PhotoboothScreen({super.key});

  @override
  State<PhotoboothScreen> createState() => _PhotoboothScreenState();
}

class _PhotoboothScreenState extends State<PhotoboothScreen> {
  final TextEditingController _cipherCtrl = TextEditingController();
  List<PhotoboothPhoto> _photos = <PhotoboothPhoto>[];
  bool _loading = true;
  bool _processing = false;
  bool _uploading = false;
  String _screenCipher = '';
  String? _lastMessage;
  bool _lastMatDetected = true;
  String? _lastFileName;
  Uint8List? _lastPreview;
  Timer? _pollTimer;

  AuthService get _auth => AuthService.instance;
  bool get _isDesktop => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    _loadPhotos();
    _refreshScreenCipher(silent: true);
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _refreshScreenCipher(silent: true));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _cipherCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPhotos() async {
    final list = await PhotoboothService.listLocalPhotos();
    if (!mounted) return;
    setState(() {
      _photos = list;
      _loading = false;
    });
  }

  Future<void> _refreshScreenCipher({bool silent = false}) async {
    if (!_auth.isLoggedIn) return;
    try {
      final cipher = await PhotoboothService.fetchScreenCipher();
      if (!mounted || cipher == _screenCipher) return;
      final prevAuto = _screenCipher;
      setState(() {
        _screenCipher = cipher;
        // Автоподстановка: если поле пустое или содержит прошлый авто-шифр.
        final current = _cipherCtrl.text.trim();
        if (cipher.isNotEmpty && (current.isEmpty || current == prevAuto)) {
          _cipherCtrl.text = cipher;
        }
      });
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
    }
  }

  String _effectiveCipher() {
    final manual = _cipherCtrl.text.trim();
    return manual.isNotEmpty ? manual : _screenCipher;
  }

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: error ? const Color(0xFFDC2626) : const Color(0xFF059669),
        content: Text(message),
      ),
    );
  }

  /// Кандидаты-шифры для снятия неоднозначности латиница/кириллица при OCR:
  /// текущий шифр с экрана ПК + шифры из локальных партий.
  Future<List<String>> _collectCipherCandidates() async {
    final out = <String>[];
    if (_screenCipher.trim().isNotEmpty) out.add(_screenCipher.trim());
    try {
      final projects = await BatchRoutingStorage.getProjects();
      for (final p in projects) {
        for (final probe in p.probes) {
          for (final s in probe.samples) {
            final testCode = TestCipher.testCodeForSample(probe, s);
            final cipher = TestCipher.sampleCipher(
              objectName: probe.objectName,
              probeCode: probe.code,
              sampleNo: s.sampleNo,
              testCode: testCode,
              condition: s.condition,
            );
            final cleaned = cipher.startsWith('-') ? cipher.substring(1) : cipher;
            if (cleaned.isNotEmpty && !out.contains(cleaned)) out.add(cleaned);
          }
        }
      }
    } catch (_) {
      // локальные партии недоступны — не критично
    }
    return out;
  }

  Future<String?> _askCipherDialog({String prefill = ''}) async {
    final ctrl = TextEditingController(text: prefill);
    String? errorText;
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Text('Шифр не распознан', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Не удалось уверенно прочитать шифр с экрана на фото. Проверьте и при необходимости исправьте его вручную:',
                style: TextStyle(fontSize: 12, color: Color(0xFF475569), height: 1.35),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Шифр (имя файла) *',
                  hintText: 'например, N5-1Сw',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  errorText: errorText,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
              onPressed: () {
                final t = ctrl.text.trim();
                if (t.isEmpty) {
                  setLocal(() => errorText = 'Укажите шифр');
                  return;
                }
                Navigator.pop(ctx, t);
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    return result;
  }

  Future<void> _pickAndProcess({required bool fromGallery}) async {
    if (_processing) return;
    Uint8List? bytes;
    try {
      if (_isDesktop) {
        final picked = await FilePicker.platform.pickFiles(
          type: FileType.image,
          allowMultiple: false,
          withData: true,
        );
        if (picked == null || picked.files.isEmpty) return;
        final pf = picked.files.single;
        bytes = pf.bytes;
        if ((bytes == null || bytes.isEmpty) && pf.path != null) {
          bytes = await File(pf.path!).readAsBytes();
        }
      } else {
        final picker = ImagePicker();
        final XFile? file = await picker.pickImage(
          source: fromGallery ? ImageSource.gallery : ImageSource.camera,
          maxWidth: 2600,
          maxHeight: 2600,
          imageQuality: 100,
        );
        if (file == null) return;
        bytes = await file.readAsBytes();
      }
    } catch (e) {
      _snack('Не удалось получить фото: $e', error: true);
      return;
    }
    if (bytes == null || bytes.isEmpty) return;

    setState(() {
      _processing = true;
      _lastMessage = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 40));
    try {
      // 1) Обрезка до подложки и 2) распознавание шифра с экрана на фото.
      final result = PhotoboothProcessor.process(bytes);
      OcrResult ocr = OcrResult.empty;
      try {
        ocr = PhotoboothOcr.recognize(bytes);
      } catch (_) {
        ocr = OcrResult.empty;
      }

      final candidates = await _collectCipherCandidates();
      String cipher = '';
      String ocrNote = '';
      if (ocr.cipher.trim().isNotEmpty) {
        final resolved = PhotoboothOcr.resolveCipher(ocr.cipher, candidates: candidates);
        cipher = resolved;
        ocrNote = ocr.found
            ? 'Шифр распознан с фото: ${ocr.cipher}${resolved != ocr.cipher ? ' → $resolved' : ''}'
            : 'Шифр с фото (низкая уверенность): ${ocr.cipher}';
      }
      // Если OCR не уверен, а на экране ПК шифр известен — берём его.
      if (_screenCipher.trim().isNotEmpty && (!ocr.found || cipher.trim().isEmpty)) {
        if (cipher.trim().isEmpty ||
            PhotoboothOcr.resolveCipher(ocr.cipher, candidates: [_screenCipher]) == _screenCipher.trim()) {
          cipher = _screenCipher.trim();
          ocrNote = 'Шифр взят с экрана ПК: $cipher';
        }
      }
      if (cipher.trim().isEmpty) {
        cipher = _effectiveCipher();
      }
      if (cipher.trim().isEmpty) {
        if (!mounted) return;
        final manual = await _askCipherDialog(prefill: ocr.cipher);
        if (manual == null || manual.trim().isEmpty) {
          _snack('Сохранение отменено: шифр не указан', error: true);
          return;
        }
        cipher = manual.trim();
        ocrNote = 'Шифр указан вручную: $cipher';
      }
      cipher = cipher.trim();
      if (mounted) {
        setState(() {
          _cipherCtrl.text = cipher;
        });
      }

      final saved = await PhotoboothService.saveResult(result.bytes, cipher);
      final name = saved.path.replaceAll('\\', '/').split('/').last;
      if (!mounted) return;
      setState(() {
        _lastPreview = result.bytes;
        _lastFileName = name;
        _lastMessage = '$ocrNote\n${result.message}';
        _lastMatDetected = result.matDetected;
      });
      await _loadPhotos();
      _snack(
        result.matDetected ? 'Готово: $name' : 'Подложка не распознана — фото сохранено целиком: $name',
        error: !result.matDetected,
      );
    } catch (e) {
      _snack('Ошибка обработки: $e', error: true);
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _uploadAll() async {
    if (_uploading) return;
    if (!_auth.isLoggedIn) {
      _snack('Для отправки на сервер войдите в аккаунт', error: true);
      return;
    }
    if (!_auth.canPushToServer) {
      _snack('Отправка на сервер доступна ролям «Инженер» и «Администратор»', error: true);
      return;
    }
    setState(() => _uploading = true);
    try {
      final result = await PhotoboothService.uploadAllToHub();
      _snack(result.message);
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      _snack(e.message, error: true);
    } catch (e) {
      _snack('Ошибка отправки: $e', error: true);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _deletePhoto(PhotoboothPhoto photo) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Удалить фото?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Text('Файл «${photo.name}» будет удалён с устройства.', style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await PhotoboothService.deleteLocal(photo);
    await _loadPhotos();
  }

  Future<void> _openPhoto(PhotoboothPhoto photo) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 760),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Expanded(
                  child: InteractiveViewer(
                    child: Image.file(photo.file, fit: BoxFit.contain),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        photo.name,
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (_auth.canEditData || _auth.isLocalMode)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFFCA5A5)),
                        tooltip: 'Удалить',
                        onPressed: () {
                          Navigator.pop(ctx);
                          _deletePhoto(photo);
                        },
                      ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Закрыть'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openCipherScreen() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CipherDisplayScreen(initialCipher: _effectiveCipher()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = _auth.isLoggedIn;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Фотобудка'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tv_outlined, color: Color(0xFF0284C7)),
            tooltip: 'Экран шифра для ПК',
            onPressed: _openCipherScreen,
          ),
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF2563EB)),
            tooltip: 'Обновить',
            onPressed: () async {
              await _loadPhotos();
              await _refreshScreenCipher();
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
            children: [
              _buildIntroCard(),
              const SizedBox(height: 12),
              _buildCipherCard(loggedIn),
              const SizedBox(height: 12),
              _buildShootCard(),
              if (_lastPreview != null) ...[
                const SizedBox(height: 12),
                _buildLastResultCard(),
              ],
              const SizedBox(height: 12),
              _buildUploadCard(loggedIn),
              const SizedBox(height: 12),
              _buildGalleryCard(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [BoxShadow(color: Color(0x0A0F172A), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: child,
    );
  }

  Widget _sectionTitle(IconData icon, String title, {Color color = const Color(0xFF0284C7)}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
          ),
        ],
      ),
    );
  }

  Widget _buildIntroCard() {
    return _card(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: const Color(0xFFE0F2FE), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.camera_enhance_outlined, color: Color(0xFF0284C7)),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Сфотографируйте сцену: сверху — монитор ПК с шифром пробы, ниже — сине-голубая подложка с пробой и линейкой. '
              'Приложение автоматически распознает шифр с экрана (OCR), обрежет кадр до подложки и сохранит файл с именем-шифром.',
              style: TextStyle(fontSize: 12, color: Color(0xFF475569), height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCipherCard(bool loggedIn) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(Icons.qr_code_2, 'Шифр пробы'),
          if (loggedIn)
            Row(
              children: [
                Icon(
                  Icons.tv_outlined,
                  size: 15,
                  color: _screenCipher.isEmpty ? const Color(0xFF94A3B8) : const Color(0xFF059669),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _screenCipher.isEmpty
                        ? 'На экране ПК шифр не показан'
                        : 'На экране ПК: $_screenCipher',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _screenCipher.isEmpty ? const Color(0xFF64748B) : const Color(0xFF047857),
                    ),
                  ),
                ),
              ],
            )
          else
            const Text(
              'Без входа шифр с экрана ПК не передаётся — введите его вручную или войдите в аккаунт.',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _cipherCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Шифр (имя файла)',
                    hintText: 'например, N5-1Сw',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _openCipherScreen,
                icon: const Icon(Icons.open_in_full, size: 16),
                label: const Text('Экран'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildShootCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(Icons.photo_camera_outlined, 'Съёмка'),
          if (_isDesktop)
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              onPressed: _processing ? null : () => _pickAndProcess(fromGallery: true),
              icon: _processing
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.image_outlined, size: 18),
              label: Text(
                _processing ? 'Обработка кадра…' : 'Выбрать кадр и обработать (на ПК)',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            )
          else ...[
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              onPressed: _processing ? null : () => _pickAndProcess(fromGallery: false),
              icon: _processing
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.camera_alt_outlined, size: 18),
              label: Text(
                _processing ? 'Обработка кадра…' : 'Сфотографировать сцену',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _processing ? null : () => _pickAndProcess(fromGallery: true),
              icon: const Icon(Icons.photo_library_outlined, size: 16),
              label: const Text('Выбрать готовое фото из галереи'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLastResultCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(
            _lastMatDetected ? Icons.check_circle_outline : Icons.warning_amber_outlined,
            'Результат обработки',
            color: _lastMatDetected ? const Color(0xFF059669) : const Color(0xFFB45309),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.memory(_lastPreview!, height: 220, fit: BoxFit.contain),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Файл сохранён:', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    const SizedBox(height: 2),
                    SelectableText(
                      _lastFileName ?? '',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _lastMessage ?? '',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: _lastMatDetected ? const Color(0xFF047857) : const Color(0xFFB45309),
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUploadCard(bool loggedIn) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(Icons.cloud_upload_outlined, 'Отправка на сервер'),
          Text(
            loggedIn
                ? (_auth.canPushToServer
                    ? 'Фото складываются в отдельную папку «Фотобудка» на сервере (подпись = шифр, повторно уже отправленные пропускаются).'
                    : 'Роль «Наблюдатель»: отправка на сервер недоступна.')
                : 'Чтобы отправлять фото на сервер, войдите в аккаунт.',
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), height: 1.35),
          ),
          const SizedBox(height: 10),
          if (!loggedIn)
            OutlinedButton.icon(
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const AccountScreen()));
                if (mounted) _refreshScreenCipher();
              },
              icon: const Icon(Icons.login, size: 16),
              label: const Text('Войти в аккаунт'),
            )
          else
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF7C3AED),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: (_uploading || !_auth.canPushToServer) ? null : _uploadAll,
              icon: _uploading
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.cloud_upload_outlined, size: 18),
              label: Text(
                _uploading ? 'Отправка…' : 'Отправить все фото в «Фотобудка» на сервере',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGalleryCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(Icons.photo_library_outlined, 'Все фото Фотобудки (${_photos.length})'),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator(color: Color(0xFF0284C7))),
            )
          else if (_photos.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'Пока нет снимков. Сделайте первый кадр — он появится здесь с именем по шифру.',
                style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, c) {
                final cols = c.maxWidth >= 760 ? 4 : (c.maxWidth >= 520 ? 3 : 2);
                final gap = 10.0;
                final width = (c.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final p in _photos)
                      SizedBox(width: width, child: _photoTile(p)),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _photoTile(PhotoboothPhoto photo) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _openPhoto(photo),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 0.8,
              child: Image.file(
                photo.file,
                fit: BoxFit.cover,
                errorBuilder: (c, e, s) => const Center(
                  child: Icon(Icons.broken_image_outlined, color: Color(0xFF94A3B8)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      photo.cipher,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A), height: 1.2),
                    ),
                  ),
                  InkWell(
                    onTap: () => _deletePhoto(photo),
                    child: const Padding(
                      padding: EdgeInsets.all(3),
                      child: Icon(Icons.delete_outline, size: 16, color: Color(0xFFDC2626)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Экран ПК: показывает шифр крупно (для съёмки телефоном) и передаёт его
/// на сервер, чтобы Фотобудка на телефоне подхватила его автоматически.
class CipherDisplayScreen extends StatefulWidget {
  final String initialCipher;
  const CipherDisplayScreen({super.key, this.initialCipher = ''});

  @override
  State<CipherDisplayScreen> createState() => _CipherDisplayScreenState();
}

class _CipherDisplayScreenState extends State<CipherDisplayScreen> {
  late final TextEditingController _ctrl;
  bool _busy = false;
  String? _status;

  AuthService get _auth => AuthService.instance;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialCipher);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _showFullscreen() async {
    final cipher = _ctrl.text.trim();
    if (cipher.isEmpty) {
      setState(() => _status = 'Введите шифр');
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
    });
    if (_auth.isLoggedIn && _auth.canPushToServer) {
      try {
        await PhotoboothService.pushScreenCipher(cipher);
        if (mounted) setState(() => _status = 'Шифр передан на телефон (обновится автоматически)');
      } on ApiException catch (e) {
        if (mounted) setState(() => _status = 'Не удалось передать шифр на сервер: ${e.message}');
      }
    } else {
      if (mounted) {
        setState(() => _status = 'Войдите как Инженер/Администратор, чтобы телефон видел шифр автоматически');
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CipherFullscreenPage(cipher: cipher)),
    );
  }

  Future<void> _pickFromProjects() async {
    final projects = await BatchRoutingStorage.getProjects();
    if (!mounted) return;
    final entries = <({String cipher, String subtitle})>[];
    for (final p in projects) {
      for (final probe in p.probes) {
        for (final s in probe.samples) {
          final testCode = TestCipher.testCodeForSample(probe, s);
          final cipher = TestCipher.sampleCipher(
            objectName: probe.objectName,
            probeCode: probe.code,
            sampleNo: s.sampleNo,
            testCode: testCode,
            condition: s.condition,
          );
          final cleaned = cipher.startsWith('-') ? cipher.substring(1) : cipher;
          if (cleaned.isEmpty) continue;
          entries.add((
            cipher: cleaned,
            subtitle: '${p.displayBatchName} · ${probe.code.isNotEmpty ? probe.code : "Проба"} · обр. ${s.sampleNo}',
          ));
        }
      }
    }
    if (!mounted) return;
    if (entries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('В локальных партиях нет образцов для выбора шифра')),
      );
      return;
    }
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Выбрать шифр из партий', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: entries.length,
            itemBuilder: (c, i) {
              final e = entries[i];
              return ListTile(
                dense: true,
                title: Text(e.cipher, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: Text(e.subtitle, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                onTap: () => Navigator.pop(ctx, e.cipher),
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _ctrl.text = chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(title: const Text('Экран шифра (Фотобудка)')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Шифр крупно показывается на этом экране (держите ноутбук над подложкой в кадре камеры). '
                    'Телефон автоматически подхватит шифр и назовёт им файл.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF475569), height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _ctrl,
                    autofocus: true,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, letterSpacing: 1.5),
                    decoration: const InputDecoration(
                      labelText: 'Шифр пробы',
                      hintText: 'например, N5-1Сw',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _pickFromProjects,
                        icon: const Icon(Icons.list_alt, size: 16),
                        label: const Text('Из партий'),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white),
                        onPressed: _busy ? null : _showFullscreen,
                        icon: const Icon(Icons.open_in_full, size: 16),
                        label: const Text('Показать на весь экран', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  if (_status != null) ...[
                    const SizedBox(height: 10),
                    Text(_status!, style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), fontWeight: FontWeight.w600)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Полноэкранный чёрный экран с огромным шифром (для монитора в кадре).
class CipherFullscreenPage extends StatelessWidget {
  final String cipher;
  const CipherFullscreenPage({super.key, required this.cipher});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: Text(
                    cipher,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 200,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 4,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 10,
              child: Center(
                child: TextButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white54, size: 16),
                  label: const Text('Выйти (Esc / Назад)', style: TextStyle(color: Colors.white54, fontSize: 11)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
