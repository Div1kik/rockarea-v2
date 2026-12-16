import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/auth_service.dart';
import '../../core/hub_service.dart';
import '../account/account_screen.dart';

/// Хаб лаборатории: папки → партии → фотографии с обязательными подписями.
/// Данные хранятся на сервере RockArea (роли: viewer — просмотр,
/// engineer/admin — загрузка и правка, admin — удаление).
class HubScreen extends StatefulWidget {
  const HubScreen({super.key});

  @override
  State<HubScreen> createState() => _HubScreenState();
}

class _HubScreenState extends State<HubScreen> {
  List<HubFolder> _folders = [];
  List<HubBatch> _batches = [];
  List<HubPhoto> _photos = [];
  HubFolder? _folder;
  HubBatch? _batch;

  bool _loading = true;
  bool _busy = false;
  String? _error;
  final Map<String, Future<Uint8List>> _imageCache = {};

  AuthService get _auth => AuthService.instance;
  bool get _loggedIn => _auth.isLoggedIn;
  bool get _canEdit => _auth.isLoggedIn && _auth.canEditData;
  bool get _canDelete => _auth.isLoggedIn && _auth.canDeleteData;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (!_loggedIn) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_batch != null) {
        final photos = await HubService.listPhotos(_batch!.id);
        if (!mounted) return;
        setState(() {
          _photos = photos;
          _loading = false;
        });
      } else if (_folder != null) {
        final batches = await HubService.listBatches(_folder!.id);
        if (!mounted) return;
        setState(() {
          _batches = batches;
          _loading = false;
        });
      } else {
        final folders = await HubService.listFolders();
        if (!mounted) return;
        setState(() {
          _folders = folders;
          _loading = false;
        });
      }
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _handleBack() async {
    if (_batch != null) {
      setState(() {
        _batch = null;
        _photos = [];
      });
      await _reload();
    } else if (_folder != null) {
      setState(() {
        _folder = null;
        _batches = [];
      });
      await _reload();
    } else if (mounted) {
      Navigator.of(context).maybePop();
    }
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

  void _showApiError(ApiException e) {
    if (e.isUnauthorized) {
      _auth.clearLocalSession();
    }
    _snack(e.message, error: true);
  }

  Uint8List _bytesFromFile(PlatformFile f) {
    return f.bytes ?? Uint8List(0);
  }

  Future<Uint8List?> _readPickedFile(PlatformFile f) async {
    final direct = _bytesFromFile(f);
    if (direct.isNotEmpty) return direct;
    final path = f.path;
    if (path == null || path.isEmpty) return null;
    if (kIsWeb) return null;
    try {
      return await File(path).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------
  // Диалоги создания папок и партий
  // ---------------------------------------------------------------------

  Future<void> _createFolderDialog() async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Новая папка', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Название папки',
                hintText: 'Например: Объект ГИ13 / Партия ТС-16',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: descCtrl,
              decoration: const InputDecoration(
                labelText: 'Описание (необязательно)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Укажите название папки')));
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Создать'),
          ),
        ],
      ),
    );
    if (created != true) return;
    setState(() => _busy = true);
    try {
      await HubService.createFolder(name: nameCtrl.text, description: descCtrl.text);
      await _reload();
    } on ApiException catch (e) {
      _showApiError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
      nameCtrl.dispose();
      descCtrl.dispose();
    }
  }

  Future<void> _createBatchDialog() async {
    final titleCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Новая партия', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Название партии',
                hintText: 'Например: ТС-16',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(
                labelText: 'Примечание (необязательно)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
            onPressed: () {
              if (titleCtrl.text.trim().isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Укажите название партии')));
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Создать'),
          ),
        ],
      ),
    );
    if (created != true) return;
    setState(() => _busy = true);
    try {
      await HubService.createBatch(
        folderId: _folder!.id,
        title: titleCtrl.text,
        note: noteCtrl.text,
      );
      await _reload();
    } on ApiException catch (e) {
      _showApiError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
      titleCtrl.dispose();
      noteCtrl.dispose();
    }
  }

  /// Диалог подписи к фото. Подпись обязательна — пустую не пропускает.
  Future<String?> _askCaptionDialog({
    required String title,
    String initial = '',
    String hint = 'Например: Проба 1, образец 2, общий вид',
  }) async {
    final ctrl = TextEditingController(text: initial);
    String? errorText;
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Подпись обязательна: к чему относится фото (проба, образец, вид испытания).',
                style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                autofocus: true,
                maxLines: 3,
                minLines: 1,
                decoration: InputDecoration(
                  labelText: 'Подпись к фотографии *',
                  hintText: hint,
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
                final text = ctrl.text.trim();
                if (text.isEmpty) {
                  setLocal(() => errorText = 'Без подписи фото сохранить нельзя');
                  return;
                }
                Navigator.pop(ctx, text);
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

  // ---------------------------------------------------------------------
  // Удаление (каскадное)
  // ---------------------------------------------------------------------

  Future<bool> _confirm(String title, String text) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Text(text, style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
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
    return res == true;
  }

  Future<void> _deleteFolder(HubFolder folder) async {
    if (!_canDelete) {
      _snack('Удаление папок доступно только администратору', error: true);
      return;
    }
    final ok = await _confirm(
      'Удалить папку?',
      'Папка «${folder.name}» вместе со всеми партиями и фотографиями внутри будет удалена.',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final batches = await HubService.listBatches(folder.id);
      for (final b in batches) {
        final photos = await HubService.listPhotos(b.id);
        for (final p in photos) {
          await HubService.deletePhoto(p);
        }
        await HubService.deleteBatch(b);
      }
      await HubService.deleteFolder(folder);
      await _reload();
      _snack('Папка удалена');
    } on ApiException catch (e) {
      _showApiError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteBatch(HubBatch batch) async {
    if (!_canDelete) {
      _snack('Удаление партий доступно только администратору', error: true);
      return;
    }
    final ok = await _confirm(
      'Удалить партию?',
      'Партия «${batch.title}» и все её фотографии будут удалены.',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final photos = await HubService.listPhotos(batch.id);
      for (final p in photos) {
        await HubService.deletePhoto(p);
      }
      await HubService.deleteBatch(batch);
      await _reload();
      _snack('Партия удалена');
    } on ApiException catch (e) {
      _showApiError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------------
  // Фотографии
  // ---------------------------------------------------------------------

  Future<void> _addPhotos() async {
    if (!_canEdit) {
      _snack('Загрузка фото доступна ролям «Инженер» и «Администратор»', error: true);
      return;
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: true,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    int uploaded = 0;
    for (final f in result.files) {
      if (!mounted) return;
      final bytes = await _readPickedFile(f);
      if (bytes == null || bytes.isEmpty) {
        _snack('Не удалось прочитать файл ${f.name}', error: true);
        continue;
      }
      if (!mounted) return;
      final caption = await _askCaptionDialog(
        title: 'Подпись к фото ${f.name}',
      );
      if (caption == null) continue; // пропускаем это фото
      setState(() => _busy = true);
      try {
        await HubService.uploadPhoto(
          batch: _batch!,
          bytes: bytes,
          fileName: f.name,
          caption: caption,
        );
        uploaded++;
      } on ApiException catch (e) {
        _showApiError(e);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    if (uploaded > 0) {
      _imageCache.clear();
      await _reload();
      _snack('Загружено фото: $uploaded');
    }
  }

  Future<void> _editPhotoCaption(HubPhoto photo) async {
    final caption = await _askCaptionDialog(
      title: 'Изменить подпись',
      initial: photo.caption,
    );
    if (caption == null) return;
    setState(() => _busy = true);
    try {
      await HubService.updateCaption(photo, caption);
      await _reload();
      _snack('Подпись обновлена');
    } on ApiException catch (e) {
      _showApiError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deletePhoto(HubPhoto photo) async {
    final ok = await _confirm('Удалить фотографию?', 'Фото «${photo.caption}» будет удалено с сервера.');
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await HubService.deletePhoto(photo);
      _imageCache.remove(photo.fileId);
      await _reload();
      _snack('Фото удалено');
    } on ApiException catch (e) {
      _showApiError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List> _imageBytes(String fileId) {
    return _imageCache.putIfAbsent(
      fileId,
      () => HubService.downloadPhoto(fileId).then(Uint8List.fromList).catchError((Object e) {
        _imageCache.remove(fileId);
        throw e;
      }),
    );
  }

  Future<void> _openPhotoViewer(HubPhoto photo) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Expanded(
                  child: FutureBuilder<Uint8List>(
                    future: _imageBytes(photo.fileId),
                    builder: (c, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator(color: Colors.white));
                      }
                      if (snap.hasError) {
                        return const Center(
                          child: Text('Не удалось загрузить фото', style: TextStyle(color: Colors.white70)),
                        );
                      }
                      return InteractiveViewer(
                        child: Image.memory(snap.data!, fit: BoxFit.contain),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    photo.caption,
                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ),
                if (photo.author.isNotEmpty || photo.createdAt.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      [photo.author, photo.createdAt].where((e) => e.isNotEmpty).join(' · '),
                      style: const TextStyle(color: Colors.white60, fontSize: 11),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  children: [
                    if (_canEdit)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white38)),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _editPhotoCaption(photo);
                        },
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Подпись'),
                      ),
                    if (_canEdit)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFFCA5A5), side: const BorderSide(color: Color(0xFF7F1D1D))),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _deletePhoto(photo);
                        },
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: const Text('Удалить'),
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

  // ---------------------------------------------------------------------
  // Сборка интерфейса
  // ---------------------------------------------------------------------

  String get _title {
    if (_batch != null) return _batch!.title;
    if (_folder != null) return _folder!.name;
    return 'Хаб лаборатории';
  }

  Widget? _buildFab() {
    if (!_loggedIn || !_canEdit) return null;
    if (_batch != null) {
      return FloatingActionButton.extended(
        backgroundColor: const Color(0xFF7C3AED),
        foregroundColor: Colors.white,
        onPressed: _busy ? null : _addPhotos,
        icon: const Icon(Icons.add_a_photo_outlined),
        label: const Text('Добавить фото', style: TextStyle(fontWeight: FontWeight.bold)),
      );
    }
    if (_folder != null) {
      return FloatingActionButton.extended(
        backgroundColor: const Color(0xFF2563EB),
        foregroundColor: Colors.white,
        onPressed: _busy ? null : _createBatchDialog,
        icon: const Icon(Icons.add),
        label: const Text('Новая партия', style: TextStyle(fontWeight: FontWeight.bold)),
      );
    }
    return FloatingActionButton.extended(
      backgroundColor: const Color(0xFF2563EB),
      foregroundColor: Colors.white,
      onPressed: _busy ? null : _createFolderDialog,
      icon: const Icon(Icons.create_new_folder_outlined),
      label: const Text('Новая папка', style: TextStyle(fontWeight: FontWeight.bold)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isRoot = _batch == null && _folder == null;
    return PopScope(
      canPop: isRoot,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _handleBack();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: isRoot ? 'Назад' : 'На уровень выше',
            onPressed: _handleBack,
          ),
          title: Text(_title),
          actions: [
            if (_loggedIn)
              IconButton(
                icon: const Icon(Icons.refresh, color: Color(0xFF2563EB)),
                tooltip: 'Обновить',
                onPressed: _loading || _busy ? null : _reload,
              ),
            const SizedBox(width: 4),
          ],
        ),
        floatingActionButton: _buildFab(),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (!_loggedIn) return _buildLoginPrompt();
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF2563EB)));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_outlined, size: 40, color: const Color(0xFF94A3B8)),
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _reload,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Повторить'),
              ),
            ],
          ),
        ),
      );
    }
    if (_batch != null) return _buildPhotosLevel();
    if (_folder != null) return _buildBatchesLevel();
    return _buildFoldersLevel();
  }

  Widget _buildLoginPrompt() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.folder_shared_outlined, size: 48, color: Color(0xFF94A3B8)),
            const SizedBox(height: 12),
            const Text(
              'Хаб работает через сервер RockArea.\nВойдите в аккаунт, чтобы видеть папки, партии и фотографии.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.4),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const AccountScreen()));
                if (mounted) _reload();
              },
              icon: const Icon(Icons.login, size: 18),
              label: const Text('Войти в аккаунт'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: child,
    );
  }

  Widget _emptyState({required IconData icon, required String title, required String subtitle}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 46, color: const Color(0xFF94A3B8)),
            const SizedBox(height: 10),
            Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
            const SizedBox(height: 6),
            Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8), height: 1.35)),
          ],
        ),
      ),
    );
  }

  // --- уровень 1: папки ---

  Widget _buildFoldersLevel() {
    if (_folders.isEmpty) {
      return _emptyState(
        icon: Icons.folder_open_outlined,
        title: 'Папок пока нет',
        subtitle: _canEdit
            ? 'Нажмите «Новая папка», чтобы создать папку объекта или партии, затем добавьте в неё партии и фото.'
            : 'Папки создают пользователи с ролью «Инженер» или «Администратор».',
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
          itemCount: _folders.length,
          itemBuilder: (ctx, i) {
            final f = _folders[i];
            return _card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: const Color(0xFFFFF7ED), borderRadius: BorderRadius.circular(11)),
                  child: const Icon(Icons.folder_outlined, color: Color(0xFFF97316)),
                ),
                title: Text(f.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A))),
                subtitle: f.description.isNotEmpty
                    ? Text(f.description, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)))
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_canDelete)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20, color: Color(0xFFDC2626)),
                        tooltip: 'Удалить папку',
                        onPressed: _busy ? null : () => _deleteFolder(f),
                      ),
                    const Icon(Icons.chevron_right, color: Color(0xFF94A3B8)),
                  ],
                ),
                onTap: () async {
                  setState(() {
                    _folder = f;
                    _batches = [];
                  });
                  await _reload();
                },
              ),
            );
          },
        ),
      ),
    );
  }

  // --- уровень 2: партии ---

  Widget _buildBatchesLevel() {
    if (_batches.isEmpty) {
      return _emptyState(
        icon: Icons.inventory_2_outlined,
        title: 'В папке пока нет партий',
        subtitle: _canEdit
            ? 'Нажмите «Новая партия», затем откройте её и добавьте фотографии с подписями.'
            : 'Партии создают пользователи с ролью «Инженер» или «Администратор».',
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
          itemCount: _batches.length,
          itemBuilder: (ctx, i) {
            final b = _batches[i];
            return _card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(11)),
                  child: const Icon(Icons.inventory_2_outlined, color: Color(0xFF2563EB)),
                ),
                title: Text(b.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A))),
                subtitle: b.note.isNotEmpty
                    ? Text(b.note, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)))
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_canDelete)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20, color: Color(0xFFDC2626)),
                        tooltip: 'Удалить партию',
                        onPressed: _busy ? null : () => _deleteBatch(b),
                      ),
                    const Icon(Icons.chevron_right, color: Color(0xFF94A3B8)),
                  ],
                ),
                onTap: () async {
                  setState(() {
                    _batch = b;
                    _photos = [];
                  });
                  await _reload();
                },
              ),
            );
          },
        ),
      ),
    );
  }

  // --- уровень 3: фотографии с подписями ---

  Widget _buildPhotosLevel() {
    if (_photos.isEmpty) {
      return _emptyState(
        icon: Icons.photo_library_outlined,
        title: 'В партии пока нет фотографий',
        subtitle: _canEdit
            ? 'Нажмите «Добавить фото». Для каждого фото обязательна подпись (проба, образец, вид испытания).'
            : 'Фотографии загружают пользователи с ролью «Инженер» или «Администратор».',
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1160),
        child: GridView.builder(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 290,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 0.74,
          ),
          itemCount: _photos.length,
          itemBuilder: (ctx, i) => _photoCard(_photos[i]),
        ),
      ),
    );
  }

  Widget _photoCard(HubPhoto photo) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openPhotoViewer(photo),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SizedBox(
                width: double.infinity,
                child: FutureBuilder<Uint8List>(
                  future: _imageBytes(photo.fileId),
                  builder: (c, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const Center(
                        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      );
                    }
                    if (snap.hasError) {
                      return const Center(
                        child: Icon(Icons.broken_image_outlined, color: Color(0xFF94A3B8), size: 32),
                      );
                    }
                    return Image.memory(snap.data!, fit: BoxFit.cover);
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          photo.caption,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A), height: 1.2),
                        ),
                        if (photo.author.isNotEmpty || photo.createdAt.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            [photo.author, photo.createdAt].where((e) => e.isNotEmpty).join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (_canEdit)
                    PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.more_vert, size: 18, color: Color(0xFF64748B)),
                      onSelected: (v) {
                        if (v == 'caption') _editPhotoCaption(photo);
                        if (v == 'delete') _deletePhoto(photo);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'caption', child: Text('Изменить подпись')),
                        PopupMenuItem(value: 'delete', child: Text('Удалить', style: TextStyle(color: Color(0xFFDC2626)))),
                      ],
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
