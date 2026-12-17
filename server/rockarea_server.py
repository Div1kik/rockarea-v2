#!/usr/bin/env python3
"""
RockArea sync server.

Лёгкий сервер на стандартной библиотеке Python 3.8+ (без pip-зависимостей),
рассчитан на запуск в Termux на Android-телефоне (Galaxy S10) или на ПК.

Возможности:
  * регистрация и вход по логину/паролю (PBKDF2-HMAC-SHA256, сессионные токены);
  * ролевой доступ: viewer (чтение), engineer (чтение + запись), admin (+ пользователи);
  * первый зарегистрированный пользователь автоматически становится admin;
  * синхронизация коллекций batch_projects и test_records (SQLite, soft-delete);
  * CORS и JSON API.

Запуск:
  python rockarea_server.py --host 0.0.0.0 --port 8080 --db ~/.rockarea/rockarea.db
  python rockarea_server.py create-user admin secret123 --role admin --display-name "Админ"
"""

from __future__ import annotations

import argparse
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import sys
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

SERVER_NAME = "rockarea-server"
SERVER_VERSION = "0.1.0"

ROLES = ("viewer", "engineer", "admin")
ROLE_SET = set(ROLES)
COLLECTIONS = ("batch_projects", "test_records", "hub_folders", "hub_batches", "hub_photos")

ROLE_LABELS = {
    "viewer": "наблюдатель",
    "engineer": "инженер",
    "admin": "администратор",
}

USERNAME_RE = re.compile(r"^[A-Za-z0-9_.-]{3,32}$")
PASSWORD_MIN_LEN = 6
PASSWORD_MAX_LEN = 128
DISPLAY_NAME_MAX_LEN = 100
ITEM_ID_MAX_LEN = 200

PBKDF2_ITERATIONS = 210_000
TOKEN_TTL_SECONDS = 30 * 24 * 60 * 60  # 30 дней
MAX_BODY_BYTES = 5 * 1024 * 1024  # 5 МБ
MAX_FILE_BYTES = 25 * 1024 * 1024  # 25 МБ на файл (фото из хаба)
FILE_ID_RE = re.compile(r"^[A-Za-z0-9_.-]{1,80}$")

LOGIN_MAX_FAILS = 8
LOGIN_WINDOW_SECONDS = 120

SCHEMA = """
CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    username TEXT NOT NULL UNIQUE COLLATE NOCASE,
    display_name TEXT NOT NULL,
    password_hash TEXT NOT NULL,
    role TEXT NOT NULL CHECK (role IN ('viewer', 'engineer', 'admin')),
    active INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS items (
    collection TEXT NOT NULL,
    item_id TEXT NOT NULL,
    payload TEXT NOT NULL,
    owner_id INTEGER,
    updated_at_ms INTEGER NOT NULL,
    updated_by INTEGER,
    server_at INTEGER NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (collection, item_id)
);

CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);
CREATE INDEX IF NOT EXISTS idx_items_collection ON items(collection);

CREATE TABLE IF NOT EXISTS files (
    file_id TEXT PRIMARY KEY,
    owner_id INTEGER,
    content_type TEXT NOT NULL,
    size INTEGER NOT NULL,
    created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS item_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    collection TEXT NOT NULL,
    item_id TEXT NOT NULL,
    payload TEXT NOT NULL,
    updated_at_ms INTEGER NOT NULL,
    updated_by INTEGER,
    server_at INTEGER NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    action TEXT NOT NULL DEFAULT 'put'
);

CREATE INDEX IF NOT EXISTS idx_history_item ON item_history(collection, item_id);

CREATE TABLE IF NOT EXISTS chat_messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    username TEXT NOT NULL,
    display_name TEXT NOT NULL,
    text TEXT NOT NULL,
    created_at_ms INTEGER NOT NULL,
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS photobooth_screen (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    cipher TEXT NOT NULL,
    updated_by INTEGER,
    updated_at_ms INTEGER NOT NULL
);
"""


def now_ms() -> int:
    return int(time.time() * 1000)


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def default_db_path() -> str:
    env_path = os.environ.get("ROCKAREA_DB")
    if env_path:
        return env_path
    return os.path.join(os.path.expanduser("~"), ".rockarea", "rockarea.db")


# ---------------------------------------------------------------------------
# Пароли и токены
# ---------------------------------------------------------------------------


def hash_password(password: str, iterations: int = PBKDF2_ITERATIONS) -> str:
    salt = secrets.token_bytes(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
    return f"pbkdf2_sha256${iterations}${salt.hex()}${digest.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        algo, iterations_s, salt_hex, digest_hex = stored.split("$")
        if algo != "pbkdf2_sha256":
            return False
        iterations = int(iterations_s)
        salt = bytes.fromhex(salt_hex)
        expected = bytes.fromhex(digest_hex)
    except (ValueError, AttributeError):
        return False
    actual = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
    return hmac.compare_digest(actual, expected)


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


# ---------------------------------------------------------------------------
# Ошибки API
# ---------------------------------------------------------------------------


class ApiError(Exception):
    def __init__(self, status: int, message: str, **extra):
        super().__init__(message)
        self.status = status
        self.message = message
        self.extra = extra


class RawResponse:
    """Бинарный ответ (файл), отправляется без JSON-обёртки."""

    def __init__(self, status: int, data: bytes, content_type: str):
        self.status = status
        self.data = data
        self.content_type = content_type


# ---------------------------------------------------------------------------
# База данных
# ---------------------------------------------------------------------------


class Database:
    def __init__(self, path: str):
        self.path = path
        parent = os.path.dirname(os.path.abspath(path))
        if parent:
            os.makedirs(parent, exist_ok=True)
        self.files_dir = os.path.join(parent or ".", "files")
        os.makedirs(self.files_dir, exist_ok=True)
        self._lock = threading.RLock()
        with self._connect() as conn:
            conn.executescript(SCHEMA)

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path, timeout=15.0)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")
        conn.execute("PRAGMA journal_mode = WAL")
        return conn

    def execute(self, sql: str, params: tuple = ()):
        with self._lock:
            conn = self._connect()
            try:
                cur = conn.execute(sql, params)
                conn.commit()
                return cur.rowcount
            finally:
                conn.close()

    def query_one(self, sql: str, params: tuple = ()):
        with self._lock:
            conn = self._connect()
            try:
                return conn.execute(sql, params).fetchone()
            finally:
                conn.close()

    def query_all(self, sql: str, params: tuple = ()):
        with self._lock:
            conn = self._connect()
            try:
                return conn.execute(sql, params).fetchall()
            finally:
                conn.close()

    def transaction(self):
        return _Transaction(self)


class _Transaction:
    def __init__(self, db: Database):
        self.db = db
        self.conn = None

    def __enter__(self) -> sqlite3.Connection:
        self.db._lock.acquire()
        self.conn = self.db._connect()
        self.conn.execute("BEGIN IMMEDIATE")
        return self.conn

    def __exit__(self, exc_type, exc, tb):
        try:
            if exc_type is None:
                self.conn.commit()
            else:
                self.conn.rollback()
        finally:
            self.conn.close()
            self.db._lock.release()
        return False


# ---------------------------------------------------------------------------
# Модели
# ---------------------------------------------------------------------------


def public_user(row) -> dict:
    return {
        "id": row["id"],
        "username": row["username"],
        "displayName": row["display_name"],
        "role": row["role"],
        "active": bool(row["active"]),
        "createdAt": row["created_at"],
    }


def public_item(row, users: dict | None = None) -> dict:
    try:
        payload = json.loads(row["payload"]) if row["payload"] else {}
    except (ValueError, TypeError):
        payload = {}
    item = {
        "id": row["item_id"],
        "payload": payload,
        "updatedAtMs": row["updated_at_ms"],
        "deleted": bool(row["deleted"]),
        "ownerId": row["owner_id"],
        "updatedBy": row["updated_by"],
        "serverAt": row["server_at"],
    }
    if users is not None:
        user = users.get(row["updated_by"])
        item["updatedByUsername"] = user["username"] if user else None
        item["updatedByName"] = user["display_name"] if user else None
    return item


def validate_username(username: str) -> str:
    username = (username or "").strip()
    if not USERNAME_RE.match(username):
        raise ApiError(
            400,
            "Логин должен содержать 3–32 символа: латинские буквы, цифры, точка, дефис или подчёркивание",
        )
    return username


def validate_password(password: str) -> str:
    if not isinstance(password, str) or len(password) < PASSWORD_MIN_LEN:
        raise ApiError(400, f"Пароль должен быть не короче {PASSWORD_MIN_LEN} символов")
    if len(password) > PASSWORD_MAX_LEN:
        raise ApiError(400, f"Пароль слишком длинный (максимум {PASSWORD_MAX_LEN} символов)")
    return password


def validate_display_name(display_name: str, fallback: str) -> str:
    name = (display_name or "").strip() or fallback
    if len(name) > DISPLAY_NAME_MAX_LEN:
        raise ApiError(400, f"Имя слишком длинное (максимум {DISPLAY_NAME_MAX_LEN} символов)")
    return name


def validate_collection(collection: str) -> str:
    if collection not in COLLECTIONS:
        raise ApiError(404, f"Неизвестная коллекция: {collection}")
    return collection


def validate_role(role: str) -> str:
    if role not in ROLE_SET:
        raise ApiError(400, f"Неизвестная роль: {role}. Допустимо: {', '.join(ROLES)}")
    return role


# ---------------------------------------------------------------------------
# Серверное состояние и логика
# ---------------------------------------------------------------------------


class ServerState:
    def __init__(self, db: Database, token_ttl_seconds: int = TOKEN_TTL_SECONDS):
        self.db = db
        self.token_ttl_seconds = token_ttl_seconds
        self._login_lock = threading.Lock()
        self._login_fails: dict = {}

    # --- rate limit для входа ---

    def _login_key(self, ip: str, username: str) -> tuple:
        return (ip, username.lower())

    def check_login_allowed(self, ip: str, username: str) -> None:
        key = self._login_key(ip, username)
        now = time.time()
        with self._login_lock:
            entry = self._login_fails.get(key)
            if not entry:
                return
            count, first_ts = entry
            if now - first_ts > LOGIN_WINDOW_SECONDS:
                self._login_fails.pop(key, None)
                return
            if count >= LOGIN_MAX_FAILS:
                wait = int(LOGIN_WINDOW_SECONDS - (now - first_ts)) + 1
                raise ApiError(429, f"Слишком много неудачных попыток входа. Повторите через {wait} с.")

    def register_login_failure(self, ip: str, username: str) -> None:
        key = self._login_key(ip, username)
        now = time.time()
        with self._login_lock:
            entry = self._login_fails.get(key)
            if not entry or now - entry[1] > LOGIN_WINDOW_SECONDS:
                self._login_fails[key] = (1, now)
            else:
                self._login_fails[key] = (entry[0] + 1, entry[1])

    def reset_login_failures(self, ip: str, username: str) -> None:
        with self._login_lock:
            self._login_fails.pop(self._login_key(ip, username), None)

    # --- пользователи и сессии ---

    def create_user(self, username: str, password: str, display_name: str = "", role: str | None = None):
        username = validate_username(username)
        validate_password(password)
        display_name = validate_display_name(display_name, username)
        if role is not None:
            validate_role(role)

        with self.db.transaction() as conn:
            existing = conn.execute("SELECT id FROM users WHERE username = ?", (username,)).fetchone()
            if existing:
                raise ApiError(409, "Пользователь с таким логином уже существует")
            if role is None:
                count = conn.execute("SELECT COUNT(*) AS c FROM users").fetchone()["c"]
                role = "admin" if count == 0 else "viewer"
            cur = conn.execute(
                "INSERT INTO users(username, display_name, password_hash, role, active, created_at)"
                " VALUES (?, ?, ?, ?, 1, ?)",
                (username, display_name, hash_password(password), role, utc_now_iso()),
            )
            user_id = cur.lastrowid
        row = self.db.query_one("SELECT * FROM users WHERE id = ?", (user_id,))
        return public_user(row)

    def update_user(self, actor: dict, user_id: int, body: dict) -> dict:
        with self.db.transaction() as conn:
            row = conn.execute("SELECT * FROM users WHERE id = ?", (user_id,)).fetchone()
            if not row:
                raise ApiError(404, "Пользователь не найден")

            new_role = row["role"]
            new_active = row["active"]
            new_display_name = row["display_name"]

            if "role" in body and body["role"] is not None:
                new_role = validate_role(str(body["role"]))
            if "active" in body and body["active"] is not None:
                new_active = 1 if bool(body["active"]) else 0
            if "displayName" in body and body["displayName"] is not None:
                new_display_name = validate_display_name(str(body["displayName"]), row["username"])

            if user_id == actor["id"]:
                if new_role != row["role"]:
                    raise ApiError(400, "Нельзя изменить роль собственного аккаунта")
                if not new_active:
                    raise ApiError(400, "Нельзя отключить собственный аккаунт")

            was_last_admin = row["role"] == "admin" and bool(row["active"])
            losing_admin = was_last_admin and (new_role != "admin" or not new_active)
            if losing_admin:
                other_admins = conn.execute(
                    "SELECT COUNT(*) AS c FROM users WHERE role = 'admin' AND active = 1 AND id != ?",
                    (user_id,),
                ).fetchone()["c"]
                if other_admins == 0:
                    raise ApiError(400, "Нельзя убрать роль администратора у последнего активного администратора")

            conn.execute(
                "UPDATE users SET role = ?, active = ?, display_name = ? WHERE id = ?",
                (new_role, new_active, new_display_name, user_id),
            )
            if not new_active:
                conn.execute("DELETE FROM sessions WHERE user_id = ?", (user_id,))
            updated = conn.execute("SELECT * FROM users WHERE id = ?", (user_id,)).fetchone()
        return public_user(updated)

    def delete_user(self, actor: dict, user_id: int) -> None:
        if user_id == actor["id"]:
            raise ApiError(400, "Нельзя удалить собственный аккаунт")
        with self.db.transaction() as conn:
            row = conn.execute("SELECT * FROM users WHERE id = ?", (user_id,)).fetchone()
            if not row:
                raise ApiError(404, "Пользователь не найден")
            if row["role"] == "admin" and row["active"]:
                other_admins = conn.execute(
                    "SELECT COUNT(*) AS c FROM users WHERE role = 'admin' AND active = 1 AND id != ?",
                    (user_id,),
                ).fetchone()["c"]
                if other_admins == 0:
                    raise ApiError(400, "Нельзя удалить последнего активного администратора")
            conn.execute("DELETE FROM sessions WHERE user_id = ?", (user_id,))
            conn.execute("UPDATE items SET owner_id = NULL WHERE owner_id = ?", (user_id,))
            conn.execute("DELETE FROM users WHERE id = ?", (user_id,))

    def authenticate(self, token: str | None) -> dict:
        if not token:
            raise ApiError(401, "Требуется авторизация")
        row = self.db.query_one(
            "SELECT s.expires_at, s.token_hash, u.* FROM sessions s JOIN users u ON u.id = s.user_id"
            " WHERE s.token_hash = ?",
            (hash_token(token),),
        )
        if not row:
            raise ApiError(401, "Недействительный или просроченный токен")
        if row["expires_at"] <= int(time.time()):
            self.db.execute("DELETE FROM sessions WHERE token_hash = ?", (row["token_hash"],))
            raise ApiError(401, "Сессия истекла, войдите заново")
        if not row["active"]:
            raise ApiError(403, "Аккаунт отключён администратором")
        return public_user(row)

    def issue_token(self, user_id: int) -> tuple:
        token = secrets.token_urlsafe(32)
        now = int(time.time())
        expires = now + self.token_ttl_seconds
        self.db.execute(
            "INSERT INTO sessions(token_hash, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)",
            (hash_token(token), user_id, now, expires),
        )
        return token, expires

    def revoke_token(self, token: str) -> None:
        self.db.execute("DELETE FROM sessions WHERE token_hash = ?", (hash_token(token),))

    # --- коллекции ---

    def _users_map(self) -> dict:
        rows = self.db.query_all("SELECT id, username, display_name FROM users")
        return {r["id"]: r for r in rows}

    def public_item(self, row) -> dict:
        return public_item(row, users=self._users_map())

    def item_history(self, collection: str, item_id: str) -> list:
        validate_collection(collection)
        rows = self.db.query_all(
            "SELECT * FROM item_history WHERE collection = ? AND item_id = ? ORDER BY id DESC LIMIT 100",
            (collection, item_id),
        )
        users = self._users_map()
        out = []
        for r in rows:
            try:
                payload = json.loads(r["payload"]) if r["payload"] else {}
            except (ValueError, TypeError):
                payload = {}
            user = users.get(r["updated_by"])
            out.append(
                {
                    "id": r["id"],
                    "payload": payload,
                    "updatedAtMs": r["updated_at_ms"],
                    "deleted": bool(r["deleted"]),
                    "updatedBy": r["updated_by"],
                    "updatedByUsername": user["username"] if user else None,
                    "updatedByName": user["display_name"] if user else None,
                    "serverAt": r["server_at"],
                    "action": r["action"],
                }
            )
        return out

    def list_items(self, collection: str, include_deleted: bool = True) -> list:
        validate_collection(collection)
        if include_deleted:
            rows = self.db.query_all(
                "SELECT * FROM items WHERE collection = ? ORDER BY item_id",
                (collection,),
            )
        else:
            rows = self.db.query_all(
                "SELECT * FROM items WHERE collection = ? AND deleted = 0 ORDER BY item_id",
                (collection,),
            )
        users = self._users_map()
        return [public_item(r, users=users) for r in rows]

    def get_item(self, collection: str, item_id: str) -> dict:
        validate_collection(collection)
        row = self.db.query_one(
            "SELECT * FROM items WHERE collection = ? AND item_id = ?",
            (collection, item_id),
        )
        if not row:
            raise ApiError(404, "Объект не найден")
        return self.public_item(row)

    def put_item(self, actor: dict, collection: str, item_id: str, body: dict) -> dict:
        validate_collection(collection)
        if not item_id or len(item_id) > ITEM_ID_MAX_LEN:
            raise ApiError(400, "Некорректный идентификатор объекта")
        payload = body.get("payload")
        if not isinstance(payload, dict):
            raise ApiError(400, "Поле payload должно быть JSON-объектом")
        if collection == "hub_photos":
            caption = payload.get("caption")
            if not isinstance(caption, str) or not caption.strip():
                raise ApiError(400, "Фотография в хабе должна иметь подпись (caption)")
            if not payload.get("fileId"):
                raise ApiError(400, "Не указан fileId фотографии")
        if collection == "hub_folders":
            name = payload.get("name")
            if not isinstance(name, str) or not name.strip():
                raise ApiError(400, "У папки должно быть название (name)")
        if collection == "hub_batches":
            title = payload.get("title")
            if not isinstance(title, str) or not title.strip():
                raise ApiError(400, "У партии должно быть название (title)")
            if not payload.get("folderId"):
                raise ApiError(400, "Не указан folderId партии")
        deleted = 1 if bool(body.get("deleted", False)) else 0
        incoming_ms = body.get("updatedAtMs")
        if incoming_ms is None:
            incoming_ms = now_ms()
        try:
            incoming_ms = int(incoming_ms)
        except (TypeError, ValueError):
            raise ApiError(400, "updatedAtMs должен быть целым числом")
        if incoming_ms <= 0:
            incoming_ms = now_ms()

        with self.db.transaction() as conn:
            existing = conn.execute(
                "SELECT * FROM items WHERE collection = ? AND item_id = ?",
                (collection, item_id),
            ).fetchone()
            if existing and incoming_ms < existing["updated_at_ms"]:
                raise ApiError(
                    409,
                    "Конфликт: на сервере более новая версия объекта",
                    item=self.public_item(existing),
                )
            owner_id = existing["owner_id"] if existing and existing["owner_id"] is not None else actor["id"]
            server_at = now_ms()
            payload_json = json.dumps(payload, ensure_ascii=False)
            conn.execute(
                "INSERT INTO items(collection, item_id, payload, owner_id, updated_at_ms, updated_by, server_at, deleted)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
                " ON CONFLICT(collection, item_id) DO UPDATE SET"
                " payload = excluded.payload, owner_id = excluded.owner_id,"
                " updated_at_ms = excluded.updated_at_ms, updated_by = excluded.updated_by,"
                " server_at = excluded.server_at, deleted = excluded.deleted",
                (
                    collection,
                    item_id,
                    payload_json,
                    owner_id,
                    incoming_ms,
                    actor["id"],
                    server_at,
                    deleted,
                ),
            )
            conn.execute(
                "INSERT INTO item_history(collection, item_id, payload, updated_at_ms, updated_by, server_at, deleted, action)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, 'put')",
                (collection, item_id, payload_json, incoming_ms, actor["id"], server_at, deleted),
            )
            row = conn.execute(
                "SELECT * FROM items WHERE collection = ? AND item_id = ?",
                (collection, item_id),
            ).fetchone()
        return self.public_item(row)

    def delete_item(self, actor: dict, collection: str, item_id: str) -> dict:
        validate_collection(collection)
        with self.db.transaction() as conn:
            row = conn.execute(
                "SELECT * FROM items WHERE collection = ? AND item_id = ?",
                (collection, item_id),
            ).fetchone()
            if not row:
                raise ApiError(404, "Объект не найден")
            if actor["role"] == "engineer" and row["owner_id"] not in (None, actor["id"]):
                raise ApiError(403, "Инженер может удалять только созданные им записи")
            tombstone_ms = max(now_ms(), int(row["updated_at_ms"]) + 1)
            server_at = now_ms()
            conn.execute(
                "UPDATE items SET deleted = 1, updated_at_ms = ?, updated_by = ?, server_at = ?"
                " WHERE collection = ? AND item_id = ?",
                (tombstone_ms, actor["id"], server_at, collection, item_id),
            )
            conn.execute(
                "INSERT INTO item_history(collection, item_id, payload, updated_at_ms, updated_by, server_at, deleted, action)"
                " VALUES (?, ?, ?, ?, ?, ?, 1, 'delete')",
                (collection, item_id, row["payload"], tombstone_ms, actor["id"], server_at),
            )
            updated = conn.execute(
                "SELECT * FROM items WHERE collection = ? AND item_id = ?",
                (collection, item_id),
            ).fetchone()
        return self.public_item(updated)

    # --- чат сотрудников ---

    def public_chat(self, row) -> dict:
        return {
            "id": row["id"],
            "userId": row["user_id"],
            "username": row["username"],
            "displayName": row["display_name"],
            "text": row["text"],
            "createdAtMs": row["created_at_ms"],
            "createdAt": row["created_at"],
        }

    def post_chat_message(self, actor: dict, text: str) -> dict:
        text = (text or "").strip()
        if not text:
            raise ApiError(400, "Сообщение не может быть пустым")
        if len(text) > 2000:
            raise ApiError(400, "Сообщение слишком длинное (максимум 2000 символов)")
        now = now_ms()
        display_name = actor.get("displayName") or actor.get("username") or ""
        with self.db.transaction() as conn:
            cur = conn.execute(
                "INSERT INTO chat_messages(user_id, username, display_name, text, created_at_ms, created_at)"
                " VALUES (?, ?, ?, ?, ?, ?)",
                (actor["id"], actor["username"], display_name, text, now, utc_now_iso()),
            )
            msg_id = cur.lastrowid
            row = conn.execute("SELECT * FROM chat_messages WHERE id = ?", (msg_id,)).fetchone()
        return self.public_chat(row)

    def list_chat_messages(self, after_id: int = 0, limit: int = 100) -> list:
        limit = max(1, min(int(limit), 200))
        rows = self.db.query_all(
            "SELECT * FROM chat_messages WHERE id > ? ORDER BY id ASC LIMIT ?",
            (int(after_id), limit),
        )
        return [self.public_chat(r) for r in rows]

    def delete_chat_message(self, message_id: int) -> None:
        affected = self.db.execute("DELETE FROM chat_messages WHERE id = ?", (message_id,))
        if affected == 0:
            raise ApiError(404, "Сообщение не найдено")


    # --- фотобудка: шифр, отображаемый на экране ПК ---

    def get_photobooth_screen(self) -> dict:
        row = self.db.query_one("SELECT * FROM photobooth_screen WHERE id = 1")
        if not row:
            return {"cipher": "", "updatedAtMs": 0, "updatedBy": None, "updatedByName": None, "updatedByUsername": None}
        user = (
            self.db.query_one("SELECT username, display_name FROM users WHERE id = ?", (row["updated_by"],))
            if row["updated_by"] is not None
            else None
        )
        return {
            "cipher": row["cipher"],
            "updatedAtMs": row["updated_at_ms"],
            "updatedBy": row["updated_by"],
            "updatedByName": user["display_name"] if user else None,
            "updatedByUsername": user["username"] if user else None,
        }

    def set_photobooth_screen(self, actor: dict, cipher: str) -> dict:
        cipher = (cipher or "").strip()
        if not cipher:
            raise ApiError(400, "Шифр не может быть пустым")
        if len(cipher) > 120:
            raise ApiError(400, "Шифр слишком длинный (максимум 120 символов)")
        now = now_ms()
        with self.db.transaction() as conn:
            conn.execute(
                "INSERT INTO photobooth_screen(id, cipher, updated_by, updated_at_ms) VALUES (1, ?, ?, ?)"
                " ON CONFLICT(id) DO UPDATE SET cipher = excluded.cipher,"
                " updated_by = excluded.updated_by, updated_at_ms = excluded.updated_at_ms",
                (cipher, actor["id"], now),
            )
        return self.get_photobooth_screen()

    # --- файлы (фотографии хаба) ---

    def public_file(self, row) -> dict:
        return {
            "id": row["file_id"],
            "ownerId": row["owner_id"],
            "contentType": row["content_type"],
            "size": row["size"],
            "createdAt": row["created_at"],
        }

    def _file_path(self, file_id: str) -> str:
        if not FILE_ID_RE.match(file_id or ""):
            raise ApiError(400, "Некорректный идентификатор файла")
        return os.path.join(self.db.files_dir, file_id)

    def put_file(self, actor: dict, file_id: str, data: bytes, content_type: str) -> dict:
        path = self._file_path(file_id)
        if not data:
            raise ApiError(400, "Пустой файл")
        if len(data) > MAX_FILE_BYTES:
            raise ApiError(413, "Файл слишком большой")
        ctype = (content_type or "application/octet-stream").split(";")[0].strip() or "application/octet-stream"
        tmp_path = path + ".tmp"
        with open(tmp_path, "wb") as fh:
            fh.write(data)
        os.replace(tmp_path, path)
        with self.db.transaction() as conn:
            existing = conn.execute("SELECT * FROM files WHERE file_id = ?", (file_id,)).fetchone()
            owner_id = existing["owner_id"] if existing and existing["owner_id"] is not None else actor["id"]
            conn.execute(
                "INSERT INTO files(file_id, owner_id, content_type, size, created_at)"
                " VALUES (?, ?, ?, ?, ?)"
                " ON CONFLICT(file_id) DO UPDATE SET"
                " content_type = excluded.content_type, size = excluded.size, created_at = excluded.created_at",
                (file_id, owner_id, ctype, len(data), now_ms()),
            )
            row = conn.execute("SELECT * FROM files WHERE file_id = ?", (file_id,)).fetchone()
        return self.public_file(row)

    def read_file(self, file_id: str) -> tuple:
        path = self._file_path(file_id)
        row = self.db.query_one("SELECT * FROM files WHERE file_id = ?", (file_id,))
        if not row or not os.path.exists(path):
            raise ApiError(404, "Файл не найден")
        with open(path, "rb") as fh:
            data = fh.read()
        return self.public_file(row), data

    def delete_file(self, actor: dict, file_id: str) -> None:
        path = self._file_path(file_id)
        row = self.db.query_one("SELECT * FROM files WHERE file_id = ?", (file_id,))
        if not row:
            raise ApiError(404, "Файл не найден")
        if actor["role"] == "engineer" and row["owner_id"] not in (None, actor["id"]):
            raise ApiError(403, "Инженер может удалять только загруженные им файлы")
        self.db.execute("DELETE FROM files WHERE file_id = ?", (file_id,))
        try:
            os.remove(path)
        except OSError:
            pass

    def list_files(self) -> list:
        rows = self.db.query_all("SELECT * FROM files ORDER BY created_at DESC")
        return [self.public_file(r) for r in rows]


def require_role(user: dict, *roles: str) -> None:
    if user["role"] not in roles:
        allowed = ", ".join(ROLE_LABELS.get(r, r) for r in roles)
        raise ApiError(403, f"Недостаточно прав. Требуется роль: {allowed}")


# ---------------------------------------------------------------------------
# HTTP
# ---------------------------------------------------------------------------


class RockAreaHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = f"{SERVER_NAME}/{SERVER_VERSION}"
    sys_version = ""

    # --- инфраструктура ---

    @property
    def state(self) -> ServerState:
        return self.server.state  # type: ignore[attr-defined]

    def log_message(self, fmt, *args):  # noqa: N802
        stamp = time.strftime("%Y-%m-%d %H:%M:%S")
        sys.stderr.write(f"[{stamp}] {self.client_address[0]} {fmt % args}\n")

    def _cors_headers(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")

    def _send_json(self, status: int, obj=None):
        body = b"" if obj is None else json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        if obj is not None:
            self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self._cors_headers()
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _send_raw(self, status: int, data: bytes, content_type: str):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self._cors_headers()
        self.end_headers()
        self.wfile.write(data)

    def _read_raw_body(self) -> bytes:
        length_header = self.headers.get("Content-Length")
        if not length_header:
            return b""
        try:
            length = int(length_header)
        except ValueError:
            raise ApiError(400, "Некорректный Content-Length")
        if length < 0 or length > MAX_FILE_BYTES:
            raise ApiError(413, "Файл слишком большой")
        if length == 0:
            return b""
        return self.rfile.read(length)

    def _read_json(self) -> dict:
        length_header = self.headers.get("Content-Length")
        if not length_header:
            return {}
        try:
            length = int(length_header)
        except ValueError:
            raise ApiError(400, "Некорректный Content-Length")
        if length < 0 or length > MAX_BODY_BYTES:
            raise ApiError(413, "Слишком большое тело запроса")
        if length == 0:
            return {}
        raw = self.rfile.read(length)
        try:
            data = json.loads(raw.decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            raise ApiError(400, "Тело запроса должно быть корректным JSON")
        if not isinstance(data, dict):
            raise ApiError(400, "Ожидается JSON-объект")
        return data

    def _bearer_token(self) -> str | None:
        header = self.headers.get("Authorization", "")
        if header.lower().startswith("bearer "):
            token = header[7:].strip()
            return token or None
        token = self.headers.get("X-Api-Token")
        return token.strip() if token else None

    def _auth(self) -> tuple:
        token = self._bearer_token()
        user = self.state.authenticate(token)
        return user, token

    # --- маршрутизация ---

    def do_OPTIONS(self):  # noqa: N802
        self.send_response(204)
        self.send_header("Content-Length", "0")
        self._cors_headers()
        self.end_headers()

    def do_GET(self):  # noqa: N802
        self._dispatch("GET")

    def do_POST(self):  # noqa: N802
        self._dispatch("POST")

    def do_PUT(self):  # noqa: N802
        self._dispatch("PUT")

    def do_PATCH(self):  # noqa: N802
        self._dispatch("PATCH")

    def do_DELETE(self):  # noqa: N802
        self._dispatch("DELETE")

    def _dispatch(self, method: str):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"
        query = parse_qs(parsed.query)
        try:
            status, payload = self._route(method, path, query)
            if isinstance(payload, RawResponse):
                self._send_raw(payload.status, payload.data, payload.content_type)
            else:
                self._send_json(status, payload)
        except ApiError as exc:
            body = {"error": exc.message}
            body.update(exc.extra)
            self._send_json(exc.status, body)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as exc:  # noqa: BLE001
            sys.stderr.write(f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] internal error: {exc!r}\n")
            try:
                self._send_json(500, {"error": "Внутренняя ошибка сервера"})
            except Exception:  # noqa: BLE001
                pass

    def _route(self, method: str, path: str, query: dict):
        parts = [unquote(p) for p in path.split("/") if p]

        # GET /
        if method == "GET" and path == "/":
            return 200, {
                "name": SERVER_NAME,
                "version": SERVER_VERSION,
                "status": "ok",
                "time": utc_now_iso(),
                "api": [
                    "GET /api/health",
                    "POST /api/auth/register",
                    "POST /api/auth/login",
                    "POST /api/auth/logout",
                    "GET /api/auth/me",
                    "GET /api/users (admin)",
                    "PATCH /api/users/{id} (admin)",
                    "DELETE /api/users/{id} (admin)",
                    "GET /api/collections/{collection}",
                    "GET /api/collections/{collection}/{id}",
                    "PUT /api/collections/{collection}/{id} (engineer/admin)",
                    "DELETE /api/collections/{collection}/{id} (engineer/admin)",
                ],
            }

        if method == "GET" and parts == ["api", "health"]:
            users_count = self.state.db.query_one("SELECT COUNT(*) AS c FROM users")["c"]
            return 200, {
                "status": "ok",
                "name": SERVER_NAME,
                "version": SERVER_VERSION,
                "time": utc_now_iso(),
                "usersCount": users_count,
            }

        # --- auth ---
        if method == "POST" and parts == ["api", "auth", "register"]:
            body = self._read_json()
            user = self.state.create_user(
                username=str(body.get("username", "")),
                password=body.get("password", ""),
                display_name=str(body.get("displayName", "") or ""),
            )
            token, expires = self.state.issue_token(user["id"])
            return 201, {"token": token, "expiresAt": expires, "user": user}

        if method == "POST" and parts == ["api", "auth", "login"]:
            body = self._read_json()
            username = str(body.get("username", "")).strip()
            password = body.get("password", "")
            if not isinstance(password, str):
                password = ""
            ip = self.client_address[0]
            self.state.check_login_allowed(ip, username)
            row = self.state.db.query_one("SELECT * FROM users WHERE username = ?", (username,))
            if not row or not verify_password(password, row["password_hash"]):
                self.state.register_login_failure(ip, username)
                raise ApiError(401, "Неверный логин или пароль")
            if not row["active"]:
                raise ApiError(403, "Аккаунт отключён администратором")
            self.state.reset_login_failures(ip, username)
            token, expires = self.state.issue_token(row["id"])
            return 200, {"token": token, "expiresAt": expires, "user": public_user(row)}

        if method == "POST" and parts == ["api", "auth", "logout"]:
            _, token = self._auth()
            self.state.revoke_token(token)
            return 204, None

        if method == "GET" and parts == ["api", "auth", "me"]:
            user, _ = self._auth()
            return 200, {"user": user}

        # --- users (admin) ---
        if method == "GET" and parts == ["api", "users"]:
            user, _ = self._auth()
            require_role(user, "admin")
            rows = self.state.db.query_all("SELECT * FROM users ORDER BY id")
            return 200, {"users": [public_user(r) for r in rows]}

        if len(parts) == 3 and parts[:2] == ["api", "users"]:
            try:
                user_id = int(parts[2])
            except ValueError:
                raise ApiError(400, "Некорректный id пользователя")
            user, _ = self._auth()
            require_role(user, "admin")
            if method == "PATCH":
                body = self._read_json()
                updated = self.state.update_user(user, user_id, body)
                return 200, {"user": updated}
            if method == "DELETE":
                self.state.delete_user(user, user_id)
                return 204, None

        # --- фотобудка: экран шифра ---
        if parts == ["api", "photobooth", "screen"]:
            user, _ = self._auth()
            if method == "GET":
                return 200, {"screen": self.state.get_photobooth_screen()}
            if method == "PUT":
                require_role(user, "engineer", "admin")
                body = self._read_json()
                screen = self.state.set_photobooth_screen(user, str(body.get("cipher", "")))
                return 200, {"screen": screen}

        # --- чат сотрудников ---
        if parts == ["api", "chat"]:
            user, _ = self._auth()
            if method == "GET":
                try:
                    after_id = int(query.get("after", ["0"])[0])
                except ValueError:
                    after_id = 0
                try:
                    limit = int(query.get("limit", ["100"])[0])
                except ValueError:
                    limit = 100
                return 200, {"messages": self.state.list_chat_messages(after_id=after_id, limit=limit)}
            if method == "POST":
                body = self._read_json()
                msg = self.state.post_chat_message(user, str(body.get("text", "")))
                return 201, {"message": msg}

        if len(parts) == 3 and parts[:2] == ["api", "chat"] and method == "DELETE":
            user, _ = self._auth()
            require_role(user, "admin")
            try:
                msg_id = int(parts[2])
            except ValueError:
                raise ApiError(400, "Некорректный id сообщения")
            self.state.delete_chat_message(msg_id)
            return 204, None

        # --- история изменений объекта ---
        if len(parts) == 5 and parts[:2] == ["api", "collections"] and parts[4] == "history" and method == "GET":
            self._auth()
            items = self.state.item_history(parts[2], parts[3])
            return 200, {"collection": parts[2], "id": parts[3], "items": items}

        # --- files (фотографии хаба) ---
        if method == "GET" and parts == ["api", "files"]:
            self._auth()
            return 200, {"files": self.state.list_files()}

        if len(parts) == 3 and parts[:2] == ["api", "files"]:
            file_id = parts[2]
            if method == "GET":
                self._auth()
                meta, data = self.state.read_file(file_id)
                return 200, RawResponse(200, data, meta["contentType"])
            if method == "PUT":
                user, _ = self._auth()
                require_role(user, "engineer", "admin")
                data = self._read_raw_body()
                meta = self.state.put_file(
                    user, file_id, data, self.headers.get("Content-Type", "application/octet-stream")
                )
                return 200, {"file": meta}
            if method == "DELETE":
                user, _ = self._auth()
                require_role(user, "engineer", "admin")
                self.state.delete_file(user, file_id)
                return 204, None

        # --- collections ---
        if len(parts) == 3 and parts[:2] == ["api", "collections"]:
            collection = parts[2]
            if method == "GET":
                self._auth()
                include_deleted = query.get("includeDeleted", ["1"])[0] not in ("0", "false", "no")
                items = self.state.list_items(collection, include_deleted=include_deleted)
                return 200, {"collection": collection, "items": items, "serverTime": utc_now_iso()}

        if len(parts) == 4 and parts[:2] == ["api", "collections"]:
            collection = parts[2]
            item_id = parts[3]
            user, _ = self._auth()
            if method == "GET":
                return 200, {"item": self.state.get_item(collection, item_id)}
            if method == "PUT":
                require_role(user, "engineer", "admin")
                body = self._read_json()
                item = self.state.put_item(user, collection, item_id, body)
                return 200, {"item": item}
            if method == "DELETE":
                require_role(user, "engineer", "admin")
                item = self.state.delete_item(user, collection, item_id)
                return 200, {"item": item}

        raise ApiError(404, "Маршрут не найден")


class RockAreaHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, server_address, handler_class, state: ServerState):
        self.state = state
        super().__init__(server_address, handler_class)


def make_server(host: str, port: int, db_path: str, token_ttl_seconds: int = TOKEN_TTL_SECONDS):
    db = Database(db_path)
    state = ServerState(db, token_ttl_seconds=token_ttl_seconds)
    return RockAreaHTTPServer((host, port), RockAreaHandler, state)


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def _cmd_create_user(argv: list) -> int:
    parser = argparse.ArgumentParser(prog="rockarea_server.py create-user")
    parser.add_argument("username")
    parser.add_argument("password")
    parser.add_argument("--role", default=None, choices=ROLES, help="по умолчанию: admin, если база пуста, иначе viewer")
    parser.add_argument("--display-name", default="")
    parser.add_argument("--db", default=default_db_path())
    args = parser.parse_args(argv)

    db = Database(args.db)
    state = ServerState(db)
    try:
        user = state.create_user(args.username, args.password, args.display_name, role=args.role)
    except ApiError as exc:
        print(f"Ошибка: {exc.message}", file=sys.stderr)
        return 1
    print(f"Создан пользователь: id={user['id']} login={user['username']} role={user['role']}")
    return 0


def _cmd_serve(argv: list) -> int:
    parser = argparse.ArgumentParser(prog="rockarea_server.py")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--db", default=default_db_path())
    parser.add_argument("--token-ttl-days", type=int, default=30)
    args = parser.parse_args(argv)

    server = make_server(args.host, args.port, args.db, token_ttl_seconds=max(1, args.token_ttl_days) * 86400)
    print(f"{SERVER_NAME} {SERVER_VERSION}")
    print(f"  база данных: {os.path.abspath(args.db)}")
    print(f"  слушаем:     http://{args.host}:{args.port}")
    print("  остановка:   Ctrl+C", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nОстановка сервера...")
    finally:
        server.server_close()
    return 0


def main(argv: list) -> int:
    if argv and argv[0] == "create-user":
        return _cmd_create_user(argv[1:])
    return _cmd_serve(argv)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
