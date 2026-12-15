import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/auth_service.dart';
import 'role_badge.dart';
import 'sync_screen.dart';
import 'users_screen.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _loginCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _pass2Ctrl = TextEditingController();

  bool _busy = false;
  bool _registerMode = false;
  String? _serverStatus;
  String? _serverError;
  String? _authError;

  AuthService get _auth => AuthService.instance;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = _auth.serverUrl;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _loginCtrl.dispose();
    _nameCtrl.dispose();
    _passCtrl.dispose();
    _pass2Ctrl.dispose();
    super.dispose();
  }

  Future<void> _saveServerUrl({bool silent = false}) async {
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _serverError = 'Укажите адрес сервера, например http://192.168.1.50:8080');
      return;
    }
    await _auth.setServerUrl(raw);
    _urlCtrl.text = _auth.serverUrl;
    if (!mounted) return;
    setState(() {
      _serverError = null;
      _serverStatus = silent ? _serverStatus : 'Адрес сохранён: ${_auth.serverUrl}';
    });
  }

  Future<void> _checkConnection() async {
    if (_busy) return;
    await _saveServerUrl(silent: true);
    if (!mounted) return;
    if (_auth.serverUrl.isEmpty) return;
    setState(() {
      _busy = true;
      _serverError = null;
      _serverStatus = null;
    });
    try {
      final api = ApiClient(baseUrl: _auth.serverUrl);
      final data = await api.get('/api/health', auth: false);
      if (!mounted) return;
      final name = data['name'] ?? 'rockarea-server';
      final version = data['version'] ?? '?';
      final users = data['usersCount'];
      setState(() {
        _serverStatus = 'Сервер доступен: $name $version${users != null ? ' · пользователей: $users' : ''}';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _serverError = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitAuth() async {
    if (_busy) return;
    final username = _loginCtrl.text.trim();
    final password = _passCtrl.text;
    final displayName = _nameCtrl.text.trim();

    if (_auth.serverUrl.isEmpty) {
      setState(() => _authError = 'Сначала укажите и сохраните адрес сервера');
      return;
    }
    if (username.isEmpty || password.isEmpty) {
      setState(() => _authError = 'Заполните логин и пароль');
      return;
    }
    if (_registerMode && password != _pass2Ctrl.text) {
      setState(() => _authError = 'Пароли не совпадают');
      return;
    }
    if (_registerMode && password.length < 6) {
      setState(() => _authError = 'Пароль должен быть не короче 6 символов');
      return;
    }

    setState(() {
      _busy = true;
      _authError = null;
    });
    try {
      if (_registerMode) {
        await _auth.register(username: username, password: password, displayName: displayName);
        if (!mounted) return;
        _passCtrl.clear();
        _pass2Ctrl.clear();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF059669),
            content: Text('Аккаунт создан. Роль: ${_auth.user!.role.label}'),
          ),
        );
      } else {
        await _auth.login(username: username, password: password);
        if (!mounted) return;
        _passCtrl.clear();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF059669),
            content: Text('Вход выполнен: ${_auth.user!.displayName} (${_auth.user!.role.label})'),
          ),
        );
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _authError = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshMe() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final user = await _auth.refreshMe();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Сессия активна: ${user.displayName} · ${user.role.label}')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: const Color(0xFFDC2626), content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _auth.logout();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Вы вышли. Приложение работает в локальном режиме.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openSync() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen()));
  }

  void _openUsers() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const UsersScreen()));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(title: const Text('Аккаунт и сервер')),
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
                  _buildServerCard(),
                  const SizedBox(height: 12),
                  if (_auth.isLoggedIn) _buildProfileCard() else _buildAuthCard(),
                  const SizedBox(height: 12),
                  _buildHelpCard(),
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

  Widget _sectionTitle(IconData icon, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFF2563EB)),
          const SizedBox(width: 8),
          Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
        ],
      ),
    );
  }

  Widget _buildServerCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(Icons.dns_outlined, 'Сервер RockArea'),
          const Text(
            'Адрес сервера в локальной сети или через USB-кабель (adb forward). '
            'Пример: http://192.168.1.50:8080 или http://127.0.0.1:8080.',
            style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), height: 1.35),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _urlCtrl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Адрес сервера',
              hintText: 'http://192.168.1.50:8080',
              border: OutlineInputBorder(),
              isDense: true,
              prefixIcon: Icon(Icons.link, size: 18),
            ),
            onSubmitted: (_) => _saveServerUrl(),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                onPressed: _busy ? null : () => _saveServerUrl(),
                icon: const Icon(Icons.save_outlined, size: 16),
                label: const Text('Сохранить адрес'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _checkConnection,
                icon: _busy
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_tethering_outlined, size: 16),
                label: const Text('Проверить связь'),
              ),
            ],
          ),
          if (_serverStatus != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.check_circle_outline, size: 15, color: Color(0xFF059669)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(_serverStatus!, style: const TextStyle(fontSize: 11.5, color: Color(0xFF047857), fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ],
          if (_serverError != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.error_outline, size: 15, color: Color(0xFFDC2626)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(_serverError!, style: const TextStyle(fontSize: 11.5, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAuthCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(Icons.lock_open_outlined, _registerMode ? 'Регистрация' : 'Вход в аккаунт'),
          Row(
            children: [
              Expanded(
                child: _modeButton('Вход', !_registerMode, () => setState(() {
                      _registerMode = false;
                      _authError = null;
                    })),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _modeButton('Регистрация', _registerMode, () => setState(() {
                      _registerMode = true;
                      _authError = null;
                    })),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _loginCtrl,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Логин',
              hintText: 'ivanov (латиница, 3–32 символа)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          if (_registerMode) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Имя / ФИО (необязательно)',
                hintText: 'Иванов И.И.',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _passCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Пароль',
              hintText: 'Не короче 6 символов',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          if (_registerMode) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _pass2Ctrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Повторите пароль',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (_) => _submitAuth(),
            ),
          ],
          if (_authError != null) ...[
            const SizedBox(height: 10),
            Text(_authError!, style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: _busy ? null : _submitAuth,
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Icon(_registerMode ? Icons.person_add_alt_1_outlined : Icons.login, size: 18),
              label: Text(_registerMode ? 'Зарегистрироваться' : 'Войти', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Первый зарегистрированный пользователь становится администратором. '
            'Следующие пользователи получают роль «Наблюдатель» — администратор может повысить роль в разделе «Пользователи».',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B), height: 1.35),
          ),
        ],
      ),
    );
  }

  Widget _modeButton(String label, bool selected, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.bold,
            color: selected ? const Color(0xFF2563EB) : const Color(0xFF64748B),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileCard() {
    final user = _auth.user!;
    final initials = _initials(user.displayName.isNotEmpty ? user.displayName : user.username);
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(Icons.account_circle_outlined, 'Профиль'),
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: roleTint(user.role),
                child: Text(
                  initials,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: roleColor(user.role)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.displayName.isNotEmpty ? user.displayName : user.username,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0F172A)),
                    ),
                    Text('@${user.username}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                  ],
                ),
              ),
              RoleBadge(role: user.role),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(10)),
            child: Text(
              user.role.description,
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), height: 1.35),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _refreshMe,
                icon: const Icon(Icons.verified_user_outlined, size: 16),
                label: const Text('Проверить сессию'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
                onPressed: _openSync,
                icon: const Icon(Icons.sync, size: 16),
                label: const Text('Синхронизация'),
              ),
              if (_auth.canManageUsers)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF97316), foregroundColor: Colors.white),
                  onPressed: _openUsers,
                  icon: const Icon(Icons.group_outlined, size: 16),
                  label: const Text('Пользователи'),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
                onPressed: _busy ? null : _logout,
                icon: const Icon(Icons.logout, size: 16),
                label: const Text('Выйти'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHelpCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(Icons.info_outline, 'Как это работает'),
          const Text(
            '• Без входа приложение работает в локальном режиме: данные хранятся только на этом устройстве.\n'
            '• После входа данные можно отправлять на сервер и загружать с него (раздел «Синхронизация»).\n'
            '• Роли: Наблюдатель — только чтение и загрузка с сервера; Инженер — редактирование, отправка и загрузка; '
            'Администратор — всё вышеперечисленное плюс удаление данных и управление пользователями.\n'
            '• Права проверяются и в приложении, и на сервере.',
            style: TextStyle(fontSize: 11.5, color: Color(0xFF475569), height: 1.45),
          ),
        ],
      ),
    );
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }
}
