import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/auth_service.dart';
import '../../core/sync_service.dart';
import '../batch_routing/batch_routing_screen.dart';
import '../../core/archive_service.dart';
import 'role_badge.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  bool _busy = false;
  int _localProjects = 0;
  int _localRecords = 0;
  SyncReport? _lastReport;
  final List<String> _log = <String>[];
  bool _logExpanded = true;
  List<ServerChangeEntry> _recentChanges = <ServerChangeEntry>[];

  AuthService get _auth => AuthService.instance;

  @override
  void initState() {
    super.initState();
    _refreshCounts();
  }

  Future<void> _refreshCounts() async {
    final projects = await BatchRoutingStorage.getProjects();
    final records = await ArchiveService.getRecords();
    List<ServerChangeEntry> changes = <ServerChangeEntry>[];
    if (_auth.isLoggedIn) {
      try {
        changes = await SyncService.fetchRecentChanges();
      } on ApiException {
        changes = <ServerChangeEntry>[];
      }
    }
    if (!mounted) return;
    setState(() {
      _localProjects = projects.length;
      _localRecords = records.length;
      _recentChanges = changes;
    });
  }

  /// Разрешение конфликтов: показываем, кто и когда менял серверную версию.
  /// Решение «оставить мою» доступно только руководителю (администратору).
  Future<void> _resolveConflicts(SyncReport report) async {
    if (report.conflictDetails.isEmpty) return;
    bool needPull = false;
    for (final c in report.conflictDetails) {
      if (!mounted) return;
      final serverMs = (c.serverItem['updatedAtMs'] as num?)?.toInt() ?? 0;
      final serverDt = serverMs > 0 ? DateTime.fromMillisecondsSinceEpoch(serverMs) : null;
      String two(int v) => v.toString().padLeft(2, '0');
      final serverVersionLabel = serverDt == null
          ? '—'
          : '${two(serverDt.day)}.${two(serverDt.month)}.${serverDt.year} ${two(serverDt.hour)}:${two(serverDt.minute)}';
      final isAdmin = _auth.canManageUsers;
      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Text('Конфликт версий: ${c.title}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(10)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Версия на сервере (новее)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF1D4ED8))),
                    const SizedBox(height: 3),
                    Text('Кто изменил: ${c.serverAuthor}', style: const TextStyle(fontSize: 12, color: Color(0xFF0F172A))),
                    Text('Время изменения: ${c.serverTimeLabel}', style: const TextStyle(fontSize: 12, color: Color(0xFF0F172A))),
                    Text('Метка версии: $serverVersionLabel', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFFFFF7ED), borderRadius: BorderRadius.circular(10)),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Ваша версия (на этом устройстве)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFB45309))),
                    SizedBox(height: 3),
                    Text('Сохранена локально и ещё не отправлена на сервер.', style: TextStyle(fontSize: 12, color: Color(0xFF0F172A))),
                  ],
                ),
              ),
              if (!isAdmin) ...[
                const SizedBox(height: 8),
                const Text(
                  'Решение «оставить мою версию» принимает руководитель (администратор). Вы можете принять серверную версию или отложить решение.',
                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B), height: 1.3),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, 'skip'), child: const Text('Позже')),
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, 'server'),
              child: const Text('Взять серверную'),
            ),
            if (isAdmin)
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(ctx, 'mine'),
                child: const Text('Оставить мою'),
              ),
          ],
        ),
      );
      if (choice == 'mine') {
        try {
          await SyncService.forcePutItem(c.collection, c.itemId, c.localPayload);
          _addLog('Конфликт «${c.title}»: руководитель оставил локальную версию');
        } on ApiException catch (e) {
          _addLog('Не удалось применить локальную версию «${c.title}»: ${e.message}');
        }
      } else if (choice == 'server') {
        _addLog('Конфликт «${c.title}»: принята серверная версия (${c.serverAuthor}, ${c.serverTimeLabel})');
        needPull = true;
      } else {
        _addLog('Конфликт «${c.title}»: отложен');
      }
    }
    if (needPull) {
      try {
        final pull = await SyncService.pullAll();
        _addLog('Серверные версии загружены: ${pull.summary}');
      } on ApiException catch (e) {
        _addLog('Ошибка загрузки серверных версий: ${e.message}');
      }
    }
    await _refreshCounts();
  }

  void _addLog(String line) {
    final now = DateTime.now();
    final stamp = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    if (!mounted) return;
    setState(() => _log.insert(0, '[$stamp] $line'));
  }

  Future<void> _runPush() async {
    if (_busy) return;
    setState(() => _busy = true);
    _addLog('Отправка локальных данных на сервер...');
    try {
      final report = await SyncService.pushAll();
      if (!mounted) return;
      setState(() => _lastReport = report);
      _addLog('Отправка завершена. ${report.summary}');
      for (final m in report.messages) {
        _addLog('  • $m');
      }
      await _refreshCounts();
      if (report.conflictDetails.isNotEmpty) {
        await _resolveConflicts(report);
      }
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      _addLog('Ошибка отправки: ${e.message}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runPull() async {
    if (_busy) return;
    setState(() => _busy = true);
    _addLog('Загрузка данных с сервера...');
    try {
      final report = await SyncService.pullAll();
      if (!mounted) return;
      setState(() => _lastReport = report);
      _addLog('Загрузка завершена. ${report.summary}');
      for (final m in report.messages) {
        _addLog('  • $m');
      }
      await _refreshCounts();
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      _addLog('Ошибка загрузки: ${e.message}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Синхронизация'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF2563EB)),
            tooltip: 'Обновить счётчики',
            onPressed: _busy ? null : _refreshCounts,
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: _auth,
        builder: (context, _) {
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                children: [
                  _buildStatusCard(),
                  const SizedBox(height: 12),
                  _buildActionsCard(),
                  if (_lastReport != null) ...[
                    const SizedBox(height: 12),
                    _buildReportCard(_lastReport!),
                  ],
                  if (_auth.isLoggedIn) ...[
                    const SizedBox(height: 12),
                    _buildRecentChangesCard(),
                  ],
                  const SizedBox(height: 12),
                  _buildLogCard(),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [BoxShadow(color: Color(0x0A0F172A), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: child,
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)))),
          const SizedBox(width: 10),
          Flexible(
            child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard() {
    final user = _auth.user;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sync, size: 18, color: Color(0xFF059669)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Состояние', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
              ),
              if (user != null) RoleBadge(role: user.role, compact: true),
            ],
          ),
          const SizedBox(height: 10),
          _infoRow('Сервер', _auth.serverUrl.isEmpty ? 'не указан' : _auth.serverUrl),
          _infoRow('Аккаунт', user == null ? 'локальный режим (вход не выполнен)' : '${user.displayName} (@${user.username})'),
          _infoRow('Партий локально', '$_localProjects'),
          _infoRow('Записей журнала локально', '$_localRecords'),
          const SizedBox(height: 8),
          const Text(
            'Коллекции на сервере: batch_projects (партии) и test_records (журнал испытаний). '
            'При загрузке более старые локальные версии заменяются серверными, удалённые на сервере — удаляются локально.',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B), height: 1.35),
          ),
          if (_auth.isLoggedIn && !_auth.canPushToServer) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: const Color(0xFFFFF7ED), borderRadius: BorderRadius.circular(10)),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_outline, size: 15, color: Color(0xFFB45309)),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Роль «Наблюдатель»: доступна только загрузка данных с сервера. Отправка изменений запрещена.',
                      style: TextStyle(fontSize: 11, color: Color(0xFF92400E), fontWeight: FontWeight.w600, height: 1.3),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionsCard() {
    final canPush = _auth.canPushToServer && !_busy;
    final canPull = _auth.canPullFromServer && !_busy;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.cloud_upload_outlined, size: 18, color: Color(0xFF2563EB)),
              SizedBox(width: 8),
              Text('Операции', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
            ],
          ),
          const SizedBox(height: 12),
          if (!_auth.isLoggedIn)
            const Text(
              'Войдите в аккаунт на экране «Аккаунт и сервер», чтобы синхронизировать данные.',
              style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            )
          else ...[
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: canPush ? _runPush : null,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.cloud_upload_outlined, size: 18),
                label: const Text('Отправить локальные данные на сервер', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF2563EB),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: canPull ? _runPull : null,
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: const Text('Загрузить данные с сервера', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReportCard(SyncReport report) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                report.hasProblems ? Icons.warning_amber_outlined : Icons.check_circle_outline,
                size: 18,
                color: report.hasProblems ? const Color(0xFFB45309) : const Color(0xFF059669),
              ),
              const SizedBox(width: 8),
              const Text('Последний отчёт', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
            ],
          ),
          const SizedBox(height: 8),
          Text(report.summary, style: const TextStyle(fontSize: 12, color: Color(0xFF475569), height: 1.35)),
        ],
      ),
    );
  }

  Widget _buildRecentChangesCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.history, size: 18, color: Color(0xFF2563EB)),
              SizedBox(width: 8),
              Text('Последние изменения на сервере', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
            ],
          ),
          const SizedBox(height: 8),
          if (_recentChanges.isEmpty)
            const Text('Нет данных об изменениях', style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)))
          else
            for (final c in _recentChanges)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: c.collection == SyncService.collectionProjects ? const Color(0xFFEFF6FF) : const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        c.collectionLabel,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: c.collection == SyncService.collectionProjects ? const Color(0xFF2563EB) : const Color(0xFF059669),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(c.title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF0F172A))),
                          Text(
                            '${c.author.isNotEmpty ? c.author : (c.username.isNotEmpty ? '@${c.username}' : 'неизвестно')} · ${c.timeLabel}',
                            style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildLogCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _logExpanded = !_logExpanded),
            child: Row(
              children: [
                const Icon(Icons.list_alt_outlined, size: 18, color: Color(0xFF475569)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Журнал операций', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                ),
                Icon(_logExpanded ? Icons.unfold_less : Icons.unfold_more, size: 18, color: const Color(0xFF64748B)),
              ],
            ),
          ),
          if (_logExpanded) ...[
            const SizedBox(height: 8),
            if (_log.isEmpty)
              const Text('Пока нет операций', style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)))
            else
              for (final line in _log.take(60))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(line, style: const TextStyle(fontSize: 11, color: Color(0xFF475569), height: 1.3)),
                ),
          ],
        ],
      ),
    );
  }
}
