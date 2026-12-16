import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/auth_service.dart';
import '../../core/chat_service.dart';
import '../account/account_screen.dart';

/// Встроенный чат сотрудников лаборатории.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final List<ChatMessage> _messages = [];
  final TextEditingController _textCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  Timer? _pollTimer;
  int _lastId = 0;
  bool _loading = true;
  bool _sending = false;
  String? _error;

  AuthService get _auth => AuthService.instance;

  @override
  void initState() {
    super.initState();
    _loadInitial();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _poll());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _textCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent + 200);
      }
    });
  }

  Future<void> _loadInitial() async {
    if (!_auth.isLoggedIn) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ChatService.fetchMessages(afterId: 0);
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(list);
        if (_messages.isNotEmpty) _lastId = _messages.last.id;
        _loading = false;
      });
      _scrollToBottom();
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _poll() async {
    if (!_auth.isLoggedIn || _loading || _sending) return;
    try {
      final list = await ChatService.fetchMessages(afterId: _lastId);
      if (!mounted || list.isEmpty) return;
      final existing = _messages.map((m) => m.id).toSet();
      final fresh = list.where((m) => !existing.contains(m.id)).toList();
      if (fresh.isEmpty) return;
      setState(() {
        _messages.addAll(fresh);
        _lastId = fresh.last.id;
      });
      _scrollToBottom();
    } on ApiException {
      // тихо игнорируем периодический опрос (ошибки покажем при ручной отправке/обновлении)
    }
  }

  Future<void> _send() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    if (!_auth.isLoggedIn) return;
    setState(() => _sending = true);
    try {
      final msg = await ChatService.sendMessage(text);
      if (!mounted) return;
      _textCtrl.clear();
      final existing = _messages.map((m) => m.id).toSet();
      if (!existing.contains(msg.id)) {
        setState(() {
          _messages.add(msg);
          if (msg.id > _lastId) _lastId = msg.id;
        });
      }
      _scrollToBottom();
    } on ApiException catch (e) {
      if (e.isUnauthorized) await _auth.clearLocalSession();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFFDC2626), content: Text(e.message)),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = _auth.isLoggedIn;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Чат сотрудников'),
        actions: [
          if (loggedIn)
            IconButton(
              icon: const Icon(Icons.refresh, color: Color(0xFF2563EB)),
              tooltip: 'Обновить',
              onPressed: _loadInitial,
            ),
        ],
      ),
      body: !loggedIn
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.forum_outlined, size: 48, color: Color(0xFF94A3B8)),
                    const SizedBox(height: 12),
                    const Text(
                      'Чат работает через сервер RockArea.\nВойдите в аккаунт, чтобы переписываться с коллегами.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.4),
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                      onPressed: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => const AccountScreen()));
                        if (mounted) _loadInitial();
                      },
                      icon: const Icon(Icons.login, size: 18),
                      label: const Text('Войти в аккаунт'),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                Expanded(child: _buildMessages()),
                _buildInput(),
              ],
            ),
    );
  }

  Widget _buildMessages() {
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
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB91C1C))),
              const SizedBox(height: 10),
              OutlinedButton(onPressed: _loadInitial, child: const Text('Повторить')),
            ],
          ),
        ),
      );
    }
    if (_messages.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Сообщений пока нет. Напишите первым — сообщения увидят все сотрудники с доступом к серверу.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8), height: 1.4),
          ),
        ),
      );
    }
    final myId = _auth.user?.id;
    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      itemCount: _messages.length,
      itemBuilder: (ctx, i) {
        final m = _messages[i];
        final mine = myId != null && m.userId == myId;
        return Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 520),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            decoration: BoxDecoration(
              color: mine ? const Color(0xFF2563EB) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: mine ? null : Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      mine ? 'Вы' : (m.displayName.isNotEmpty ? m.displayName : m.username),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: mine ? Colors.white70 : const Color(0xFF475569),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      m.timeLabel,
                      style: TextStyle(
                        fontSize: 10,
                        color: mine ? Colors.white60 : const Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                SelectableText(
                  m.text,
                  style: TextStyle(fontSize: 13, color: mine ? Colors.white : const Color(0xFF0F172A), height: 1.3),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildInput() {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _textCtrl,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(
                  hintText: 'Сообщение коллегам…',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              style: IconButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.send, size: 18),
              tooltip: 'Отправить',
            ),
          ],
        ),
      ),
    );
  }
}
