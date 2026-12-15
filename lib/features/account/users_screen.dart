import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/auth_service.dart';
import 'role_badge.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  List<AuthUser> _users = [];
  bool _loading = true;
  String? _error;
  final Set<int> _busyIds = <int>{};

  AuthService get _auth => AuthService.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_auth.canManageUsers) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _auth.client.get('/api/users');
      final rawList = data['users'];
      final users = <AuthUser>[];
      if (rawList is List) {
        for (final raw in rawList) {
          if (raw is Map) users.add(AuthUser.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
      if (!mounted) return;
      setState(() {
        _users = users;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  void _showSnack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: error ? const Color(0xFFDC2626) : const Color(0xFF059669),
        content: Text(message),
      ),
    );
  }

  Future<void> _patchUser(AuthUser target, Map<String, dynamic> changes, String successMessage) async {
    if (_busyIds.contains(target.id)) return;
    setState(() => _busyIds.add(target.id));
    try {
      await _auth.client.patch('/api/users/${target.id}', body: changes);
      _showSnack(successMessage);
      await _load();
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      _showSnack(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(target.id));
    }
  }

  Future<void> _deleteUser(AuthUser target) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Удалить пользователя?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Text(
          'Пользователь «${target.displayName}» (@${target.username}) будет удалён, его сессии закрыты. Действие необратимо.',
          style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
        ),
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
    if (confirmed != true) return;
    if (_busyIds.contains(target.id)) return;
    setState(() => _busyIds.add(target.id));
    try {
      await _auth.client.delete('/api/users/${target.id}');
      _showSnack('Пользователь удалён');
      await _load();
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      _showSnack(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(target.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = _auth.canManageUsers;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Пользователи'),
        actions: [
          if (isAdmin)
            IconButton(
              icon: const Icon(Icons.refresh, color: Color(0xFF2563EB)),
              tooltip: 'Обновить список',
              onPressed: _loading ? null : _load,
            ),
        ],
      ),
      body: !isAdmin
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Управление пользователями доступно только администратору',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                ),
              ),
            )
          : _loading
              ? const Center(child: CircularProgressIndicator(color: Color(0xFF2563EB)))
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB91C1C))),
                            const SizedBox(height: 12),
                            OutlinedButton(onPressed: _load, child: const Text('Повторить')),
                          ],
                        ),
                      ),
                    )
                  : Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                          itemCount: _users.length,
                          itemBuilder: (ctx, idx) => _buildUserCard(_users[idx]),
                        ),
                      ),
                    ),
    );
  }

  Widget _buildUserCard(AuthUser u) {
    final me = _auth.user;
    final isSelf = me != null && me.id == u.id;
    final busy = _busyIds.contains(u.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: roleTint(u.role),
                child: Icon(roleIcon(u.role), size: 17, color: roleColor(u.role)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            u.displayName.isNotEmpty ? u.displayName : u.username,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A)),
                          ),
                        ),
                        if (isSelf) ...[
                          const SizedBox(width: 6),
                          const Text('(вы)', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                        ],
                      ],
                    ),
                    Text('@${u.username} · id ${u.id}${u.active ? '' : ' · отключён'}',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                  ],
                ),
              ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626), size: 20),
                  tooltip: isSelf ? 'Нельзя удалить себя' : 'Удалить пользователя',
                  onPressed: isSelf ? null : () => _deleteUser(u),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Text('Роль:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButton<UserRole>(
                  value: u.role,
                  isExpanded: true,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final r in UserRole.values)
                      DropdownMenuItem(
                        value: r,
                        child: Row(
                          children: [
                            Icon(roleIcon(r), size: 15, color: roleColor(r)),
                            const SizedBox(width: 6),
                            Text(r.label, style: TextStyle(fontSize: 12.5, color: roleColor(r), fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (isSelf || busy)
                      ? null
                      : (newRole) {
                          if (newRole == null || newRole == u.role) return;
                          _patchUser(u, {'role': newRole.serverValue}, 'Роль изменена: ${u.username} → ${newRole.label}');
                        },
                ),
              ),
              const SizedBox(width: 8),
              const Text('Активен', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
              Switch(
                value: u.active,
                activeColor: const Color(0xFF059669),
                onChanged: (isSelf || busy)
                    ? null
                    : (value) => _patchUser(
                          u,
                          {'active': value},
                          value ? 'Пользователь включён' : 'Пользователь отключён',
                        ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
