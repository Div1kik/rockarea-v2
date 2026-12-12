import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class RockAreaFilesScreen extends StatefulWidget {
  const RockAreaFilesScreen({super.key});

  @override
  State<RockAreaFilesScreen> createState() => _RockAreaFilesScreenState();
}

class _RockAreaFilesScreenState extends State<RockAreaFilesScreen> {
  bool _loading = true;
  List<_FileEntry> _files = [];
  String? _error;

  bool get _isDesktop => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<List<Directory>> _candidateDirs() async {
    final dirs = <Directory>[];
    if (!kIsWeb && Platform.isAndroid) {
      dirs.add(Directory('/storage/emulated/0/Documents/RockArea'));
      dirs.add(Directory('/storage/emulated/0/Download/RockArea'));
      dirs.add(Directory('/storage/emulated/0/Documents/RockArea/Photos'));
    }
    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) dirs.add(Directory('${ext.path}/RockArea'));
    } catch (_) {}
    try {
      final app = await getApplicationDocumentsDirectory();
      dirs.add(Directory('${app.path}/RockArea'));
      dirs.add(Directory('${app.path}/rockarea_photos'));
    } catch (_) {}
    // unique existing or creatable parents
    final seen = <String>{};
    final out = <Directory>[];
    for (final d in dirs) {
      final p = d.path;
      if (seen.add(p)) out.add(d);
    }
    return out;
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final dirs = await _candidateDirs();
      final found = <_FileEntry>[];
      final seenPaths = <String>{};
      for (final dir in dirs) {
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final path = entity.path;
          if (!seenPaths.add(path)) continue;
          final name = path.split((kIsWeb ? '/' : Platform.pathSeparator)).last;
          if (name.startsWith('.')) continue;
          final stat = await entity.stat();
          found.add(_FileEntry(path: path, name: name, size: stat.size, modified: stat.modified));
        }
      }
      found.sort((a, b) => b.modified.compareTo(a.modified));
      if (!mounted) return;
      setState(() { _files = found; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = '$e'; _loading = false; });
    }
  }

  IconData _iconFor(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png') || lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return Icons.image_outlined;
    if (lower.endsWith('.csv')) return Icons.table_chart_outlined;
    if (lower.endsWith('.json')) return Icons.data_object;
    if (lower.endsWith('.xlsx')) return Icons.grid_on;
    return Icons.insert_drive_file_outlined;
  }

  String _sizeLabel(int bytes) {
    if (bytes < 1024) return '$bytes Б';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} КБ';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
  }

  Future<void> _openOrShare(_FileEntry f) async {
    final lower = f.name.toLowerCase();
    final isImage = lower.endsWith('.png') || lower.endsWith('.jpg') || lower.endsWith('.jpeg');
    if (isImage) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
                child: Row(children: [Expanded(child: Text(f.name, style: const TextStyle(fontWeight: FontWeight.bold))), IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close))]),
              ),
              Flexible(child: InteractiveViewer(child: Image.file(File(f.path)))),
              Padding(padding: const EdgeInsets.all(8), child: SelectableText(f.path, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)))),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                child: SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: () => Share.shareXFiles([XFile(f.path)], text: f.name), icon: const Icon(Icons.share_outlined, size: 16), label: const Text('Открыть/поделиться'))),
              ),
            ],
          ),
        ),
      );
      return;
    }

    if (_isDesktop) {
      try {
        if (!kIsWeb && Platform.isWindows) {
          await Process.run('explorer.exe', ['/select,', f.path]);
        } else if (!kIsWeb && Platform.isMacOS) {
          await Process.run('open', ['-R', f.path]);
        } else if (!kIsWeb && Platform.isLinux) {
          await Process.run('xdg-open', [File(f.path).parent.path]);
        }
      } catch (_) {}
      return;
    }

    await Share.shareXFiles([XFile(f.path)], text: f.name);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Файлы RockArea'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: 'Обновить'),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text('Ошибка: $_error')))
              : _files.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.folder_open, size: 48, color: Color(0xFF94A3B8)),
                            const SizedBox(height: 12),
                            const Text('Файлы RockArea не найдены', style: TextStyle(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 6),
                            const Text(
                              'Здесь появятся экспортированные таблицы (CSV/JSON/XLSX) и фото, сохранённые в папке Documents/RockArea или Download/RockArea.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Обновить')),
                          ],
                        ),
                      ),
                    )
                  : Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1100),
                        child: ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _files.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, i) {
                            final f = _files[i];
                            return Card(
                              color: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              child: ListTile(
                                leading: CircleAvatar(backgroundColor: const Color(0xFFEFF6FF), child: Icon(_iconFor(f.name), color: const Color(0xFF2563EB))),
                                title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text('${_sizeLabel(f.size)} • ${f.modified.toString().substring(0, 16)}\n${f.path}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                                isThreeLine: true,
                                trailing: Icon(_isDesktop ? Icons.folder_open : Icons.share_outlined, color: const Color(0xFF64748B)),
                                onTap: () => _openOrShare(f),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
    );
  }
}

class _FileEntry {
  final String path;
  final String name;
  final int size;
  final DateTime modified;
  _FileEntry({required this.path, required this.name, required this.size, required this.modified});
}
