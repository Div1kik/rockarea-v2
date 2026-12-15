# rockarea

Flutter-приложение геотехнической лаборатории RockArea (планиметрия и геомеханика, ГОСТ 24941-81).

## Сервер, аккаунты и роли

- Сервер синхронизации: `server/rockarea_server.py` (Python 3, только стандартная библиотека, SQLite).
- Настройка сервера на Android-телефоне по USB: `tools/phone/setup_phone_server.ps1`.
- Подробная инструкция: [docs/PHONE_SERVER.md](docs/PHONE_SERVER.md).
- В приложении: иконка аккаунта в шапке → «Аккаунт и сервер» (адрес сервера, регистрация/вход,
  роли Наблюдатель / Инженер / Администратор, «Пользователи», «Синхронизация»).

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
