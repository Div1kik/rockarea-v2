import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// Локальный 4-значный PIN для защиты входа в приложение на устройстве.
/// PIN хранится не открытым текстом, а в виде солёного хеша (FNV-1a с
/// многократными раундами). Это локальная защита от постороннего доступа
/// к открытому приложению, а не криптографический секрет.
class PinService {
  static const String pinHashKey = 'rockarea_pin_hash';
  static const String pinSaltKey = 'rockarea_pin_salt';
  static const String onboardingDoneKey = 'rockarea_onboarding_done';

  static bool isValidPin(String pin) => RegExp(r'^\d{4}$').hasMatch(pin);

  static String _hashPin(String pin, String salt) {
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    final data = utf8.encode('$salt:$pin');
    for (int round = 0; round < 4000; round++) {
      for (final b in data) {
        h1 = ((h1 ^ (b + round)) * 0x01000193) & 0xFFFFFFFF;
        h2 = ((h2 ^ (b + (round & 0xFF))) * 0x01000193) & 0x7FFFFFFF;
      }
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static String _newSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  static Future<bool> hasPin() async {
    final prefs = await SharedPreferences.getInstance();
    final hash = prefs.getString(pinHashKey) ?? '';
    return hash.isNotEmpty;
  }

  static Future<void> setPin(String pin) async {
    if (!isValidPin(pin)) {
      throw ArgumentError('PIN должен состоять из 4 цифр');
    }
    final prefs = await SharedPreferences.getInstance();
    final salt = _newSalt();
    await prefs.setString(pinSaltKey, salt);
    await prefs.setString(pinHashKey, _hashPin(pin, salt));
  }

  static Future<bool> verifyPin(String pin) async {
    if (!isValidPin(pin)) return false;
    final prefs = await SharedPreferences.getInstance();
    final salt = prefs.getString(pinSaltKey) ?? '';
    final stored = prefs.getString(pinHashKey) ?? '';
    if (stored.isEmpty || salt.isEmpty) return false;
    return _hashPin(pin, salt) == stored;
  }

  static Future<void> clearPin() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(pinHashKey);
    await prefs.remove(pinSaltKey);
  }

  static Future<bool> isOnboardingDone() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(onboardingDoneKey) ?? false;
  }

  static Future<void> markOnboardingDone() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(onboardingDoneKey, true);
  }
}
