import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import '../../core/auth_service.dart';
import '../../core/pin_service.dart';
import '../../main.dart';

enum _GateStage { loading, firstRun, pinSetup, pinLock, main }

/// Точка входа приложения:
///   1) первый запуск — регистрация/авторизация;
///   2) предложение создать 4-значный PIN (можно пропустить);
///   3) при следующих запусках — ввод PIN (если он задан);
///   4) главный экран.
class StartupGate extends StatefulWidget {
  const StartupGate({super.key});

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> {
  _GateStage _stage = _GateStage.loading;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final onboarding = await PinService.isOnboardingDone();
    final hasPin = await PinService.hasPin();
    if (!mounted) return;
    setState(() {
      if (!onboarding) {
        _stage = _GateStage.firstRun;
      } else if (hasPin) {
        _stage = _GateStage.pinLock;
      } else {
        _stage = _GateStage.main;
      }
    });
  }

  Future<void> _finishOnboarding() async {
    await PinService.markOnboardingDone();
    if (!mounted) return;
    setState(() => _stage = _GateStage.pinSetup);
  }

  @override
  Widget build(BuildContext context) {
    switch (_stage) {
      case _GateStage.loading:
        return const Scaffold(
          backgroundColor: Color(0xFFF8FAFC),
          body: Center(child: CircularProgressIndicator(color: Color(0xFF2563EB))),
        );
      case _GateStage.firstRun:
        return FirstRunScreen(onDone: _finishOnboarding);
      case _GateStage.pinSetup:
        return PinSetupScreen(
          onDone: () {
            if (mounted) setState(() => _stage = _GateStage.main);
          },
        );
      case _GateStage.pinLock:
        return PinLockScreen(
          onUnlocked: () {
            if (mounted) setState(() => _stage = _GateStage.main);
          },
        );
      case _GateStage.main:
        return const MainMenuScreen();
    }
  }
}

/// Первый запуск: вход или регистрация на сервере лаборатории.
class FirstRunScreen extends StatefulWidget {
  final VoidCallback onDone;
  const FirstRunScreen({super.key, required this.onDone});

  @override
  State<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends State<FirstRunScreen> {
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _loginCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  bool _registerMode = false;
  bool _busy = false;
  String? _error;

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
    super.dispose();
  }

  Future<bool> _saveUrl() async {
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'Укажите адрес сервера, например http://192.168.1.50:8080');
      return false;
    }
    await _auth.setServerUrl(raw);
    _urlCtrl.text = _auth.serverUrl;
    return true;
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final okUrl = await _saveUrl();
      if (!okUrl) return;
      final username = _loginCtrl.text.trim();
      final password = _passCtrl.text;
      if (username.isEmpty || password.isEmpty) {
        setState(() => _error = 'Заполните логин и пароль');
        return;
      }
      if (_registerMode) {
        if (password.length < 6) {
          setState(() => _error = 'Пароль должен быть не короче 6 символов');
          return;
        }
        await _auth.register(username: username, password: password, displayName: _nameCtrl.text);
      } else {
        await _auth.login(username: username, password: password);
      }
      if (!mounted) return;
      widget.onDone();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = _auth.isLoggedIn;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 18, offset: Offset(0, 6))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.workspace_premium_outlined, size: 42, color: Color(0xFFF97316)),
                    const SizedBox(height: 6),
                    const Text(
                      'ROCKAREA LAB',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: 3, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Геотехническая лаборатория',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                    const SizedBox(height: 14),
                    if (loggedIn) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: const Color(0xFFECFDF5), borderRadius: BorderRadius.circular(12)),
                        child: Row(
                          children: [
                            const Icon(Icons.verified_user_outlined, color: Color(0xFF059669)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Вход выполнен: ${_auth.user!.displayName} (${_auth.user!.role.label})',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF065F46)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: widget.onDone,
                        child: const Text('Продолжить', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ] else ...[
                      const Text(
                        'Первый запуск. Войдите в аккаунт лаборатории или зарегистрируйтесь. '
                        'Первый зарегистрированный пользователь становится администратором.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.35),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _urlCtrl,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'Адрес сервера',
                          hintText: 'http://192.168.1.50:8080',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _modeButton('Вход', !_registerMode, () => setState(() {
                                  _registerMode = false;
                                  _error = null;
                                })),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _modeButton('Регистрация', _registerMode, () => setState(() {
                                  _registerMode = true;
                                  _error = null;
                                })),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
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
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextField(
                        controller: _passCtrl,
                        obscureText: true,
                        onSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          labelText: 'Пароль',
                          hintText: 'Не короче 6 символов',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        Text(_error!, style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600)),
                      ],
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: _busy ? null : _submit,
                        icon: _busy
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : Icon(_registerMode ? Icons.person_add_alt_1_outlined : Icons.login, size: 18),
                        label: Text(_registerMode ? 'Зарегистрироваться' : 'Войти', style: const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: _busy ? null : widget.onDone,
                        child: const Text(
                          'Продолжить в локальном режиме (без сервера)',
                          style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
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
}

/// Создание 4-значного PIN после первого входа (можно пропустить).
class PinSetupScreen extends StatefulWidget {
  final VoidCallback onDone;
  const PinSetupScreen({super.key, required this.onDone});

  @override
  State<PinSetupScreen> createState() => _PinSetupScreenState();
}

class _PinSetupScreenState extends State<PinSetupScreen> {
  final TextEditingController _pinCtrl = TextEditingController();
  final TextEditingController _pin2Ctrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pinCtrl.dispose();
    _pin2Ctrl.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final pin = _pinCtrl.text.trim();
    final pin2 = _pin2Ctrl.text.trim();
    if (!PinService.isValidPin(pin)) {
      setState(() => _error = 'PIN должен состоять из 4 цифр');
      return;
    }
    if (pin != pin2) {
      setState(() => _error = 'PIN-коды не совпадают');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await PinService.setPin(pin);
      widget.onDone();
    } catch (e) {
      if (mounted) setState(() => _error = 'Не удалось сохранить PIN: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _skip() async {
    await PinService.clearPin();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(title: const Text('Защита входа')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.lock_outline, size: 40, color: Color(0xFF2563EB)),
                  const SizedBox(height: 8),
                  const Text(
                    'Создайте 4-значный PIN',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'PIN будет запрашиваться при каждом запуске приложения на этом устройстве. '
                    'Он защищает от доступа посторонних к открытому приложению.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.35),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _pinCtrl,
                    autofocus: true,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, letterSpacing: 8),
                    decoration: const InputDecoration(labelText: 'PIN', border: OutlineInputBorder(), isDense: true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _pin2Ctrl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, letterSpacing: 8),
                    onSubmitted: (_) => _create(),
                    decoration: const InputDecoration(labelText: 'Повторите PIN', border: OutlineInputBorder(), isDense: true),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!, style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600)),
                  ],
                  const SizedBox(height: 14),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: _busy ? null : _create,
                    child: const Text('Создать PIN', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _skip,
                    child: const Text('Пропустить (без PIN)', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Экран ввода PIN при запуске приложения.
class PinLockScreen extends StatefulWidget {
  final VoidCallback onUnlocked;
  const PinLockScreen({super.key, required this.onUnlocked});

  @override
  State<PinLockScreen> createState() => _PinLockScreenState();
}

class _PinLockScreenState extends State<PinLockScreen> {
  final TextEditingController _pinCtrl = TextEditingController();
  String? _error;
  bool _checking = false;

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _onChanged(String value) async {
    if (_checking) return;
    if (value.length < 4) {
      if (_error != null) setState(() => _error = null);
      return;
    }
    setState(() => _checking = true);
    final ok = await PinService.verifyPin(value);
    if (!mounted) return;
    if (ok) {
      widget.onUnlocked();
      return;
    }
    setState(() {
      _error = 'Неверный PIN. Попробуйте ещё раз.';
      _pinCtrl.clear();
      _checking = false;
    });
  }

  Future<void> _forgotPin() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Забыли PIN?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: const Text(
          'PIN будет сброшен, приложение откроется без него. Данные на сервере и в приложении не пострадают.',
          style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Сбросить PIN'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await PinService.clearPin();
      if (mounted) widget.onUnlocked();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, size: 46, color: Color(0xFF2563EB)),
                  const SizedBox(height: 10),
                  const Text(
                    'Введите PIN',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _pinCtrl,
                    autofocus: true,
                    obscureText: true,
                    enabled: !_checking,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 24, letterSpacing: 10),
                    onChanged: _onChanged,
                    decoration: InputDecoration(
                      hintText: '••••',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      errorText: _error,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _checking ? null : _forgotPin,
                    child: const Text('Забыли PIN?', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
