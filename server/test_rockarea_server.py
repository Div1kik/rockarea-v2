#!/usr/bin/env python3
"""Тесты API сервера RockArea (только стандартная библиотека).

Запуск:
    python -m unittest discover -s server -p "test_*.py" -v
"""

import json
import os
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import rockarea_server as srv  # noqa: E402


class ServerTestCase(unittest.TestCase):
    def setUp(self):
        self.tmpdir = tempfile.TemporaryDirectory()
        db_path = os.path.join(self.tmpdir.name, "test.db")
        self.server = srv.make_server("127.0.0.1", 0, db_path)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)
        self.tmpdir.cleanup()

    # --- helpers ---

    def request(self, method, path, body=None, token=None):
        url = f"http://127.0.0.1:{self.port}{path}"
        data = None if body is None else json.dumps(body).encode("utf-8")
        req = urllib.request.Request(url, data=data, method=method)
        if body is not None:
            req.add_header("Content-Type", "application/json")
        if token:
            req.add_header("Authorization", f"Bearer {token}")
        try:
            with urllib.request.urlopen(req, timeout=10) as resp:
                raw = resp.read()
                return resp.status, (json.loads(raw.decode("utf-8")) if raw else None)
        except urllib.error.HTTPError as err:
            raw = err.read()
            try:
                parsed = json.loads(raw.decode("utf-8")) if raw else None
            except ValueError:
                parsed = None
            return err.code, parsed

    def register(self, username, password="secret123", display_name=None):
        body = {"username": username, "password": password}
        if display_name is not None:
            body["displayName"] = display_name
        status, data = self.request("POST", "/api/auth/register", body)
        self.assertEqual(status, 201, data)
        return data["token"], data["user"]

    def create_engineer(self, username):
        token, _ = self.register(username)
        admin_token = self.admin_token
        user_id = self.user_id(username)
        status, data = self.request("PATCH", f"/api/users/{user_id}", {"role": "engineer"}, token=admin_token)
        self.assertEqual(status, 200, data)
        status, data = self.request("POST", "/api/auth/login", {"username": username, "password": "secret123"})
        self.assertEqual(status, 200, data)
        return data["token"], user_id

    def user_id(self, username):
        status, data = self.request("GET", "/api/users", token=self.admin_token)
        self.assertEqual(status, 200, data)
        for u in data["users"]:
            if u["username"] == username:
                return u["id"]
        raise AssertionError(f"user {username} not found")

    def bootstrap(self):
        token, user = self.register("admin1", display_name="Администратор")
        self.admin_token = token
        self.admin_user = user

    # --- tests ---

    def test_health_and_root(self):
        status, data = self.request("GET", "/api/health")
        self.assertEqual(status, 200)
        self.assertEqual(data["status"], "ok")
        self.assertEqual(data["name"], "rockarea-server")

        status, data = self.request("GET", "/")
        self.assertEqual(status, 200)
        self.assertIn("api", data)

    def test_unknown_route_404(self):
        status, data = self.request("GET", "/api/nope")
        self.assertEqual(status, 404)
        self.assertIn("error", data)

    def test_first_user_becomes_admin_second_viewer(self):
        _, first = self.register("first", display_name="Первый")
        self.assertEqual(first["role"], "admin")
        _, second = self.register("second")
        self.assertEqual(second["role"], "viewer")
        self.assertEqual(second["displayName"], "second")

    def test_registration_validation(self):
        status, _ = self.request("POST", "/api/auth/register", {"username": "ab", "password": "secret123"})
        self.assertEqual(status, 400)
        status, _ = self.request("POST", "/api/auth/register", {"username": "bad login!", "password": "secret123"})
        self.assertEqual(status, 400)
        status, _ = self.request("POST", "/api/auth/register", {"username": "gooduser", "password": "123"})
        self.assertEqual(status, 400)
        status, _ = self.request("POST", "/api/auth/register", {"username": "gooduser", "password": "secret123"})
        self.assertEqual(status, 201)
        status, _ = self.request("POST", "/api/auth/register", {"username": "GOODUSER", "password": "secret123"})
        self.assertEqual(status, 409)

    def test_login_me_logout(self):
        token, user = self.register("worker")
        status, data = self.request("GET", "/api/auth/me", token=token)
        self.assertEqual(status, 200)
        self.assertEqual(data["user"]["username"], "worker")

        status, _ = self.request("POST", "/api/auth/login", {"username": "worker", "password": "wrong"})
        self.assertEqual(status, 401)
        status, data = self.request("POST", "/api/auth/login", {"username": "worker", "password": "secret123"})
        self.assertEqual(status, 200)
        self.assertIn("token", data)

        status, _ = self.request("POST", "/api/auth/logout", token=token)
        self.assertEqual(status, 204)
        status, _ = self.request("GET", "/api/auth/me", token=token)
        self.assertEqual(status, 401)

    def test_auth_required(self):
        status, _ = self.request("GET", "/api/collections/batch_projects")
        self.assertEqual(status, 401)
        status, _ = self.request("GET", "/api/auth/me", token="garbage")
        self.assertEqual(status, 401)

    def test_rbac_collections(self):
        self.bootstrap()
        viewer_token, viewer = self.register("viewer1")
        engineer_token, engineer_id = self.create_engineer("eng1")

        payload = {"payload": {"id": "p1", "title": "Партия 1"}, "updatedAtMs": 1000}

        # viewer не может писать
        status, _ = self.request("PUT", "/api/collections/batch_projects/p1", payload, token=viewer_token)
        self.assertEqual(status, 403)

        # engineer может писать
        status, data = self.request("PUT", "/api/collections/batch_projects/p1", payload, token=engineer_token)
        self.assertEqual(status, 200, data)
        self.assertEqual(data["item"]["ownerId"], engineer_id)
        self.assertEqual(data["item"]["payload"]["title"], "Партия 1")

        # viewer может читать
        status, data = self.request("GET", "/api/collections/batch_projects", token=viewer_token)
        self.assertEqual(status, 200)
        self.assertEqual(len(data["items"]), 1)

        # viewer не может удалять
        status, _ = self.request("DELETE", "/api/collections/batch_projects/p1", token=viewer_token)
        self.assertEqual(status, 403)

        # неизвестная коллекция
        status, _ = self.request("GET", "/api/collections/other", token=viewer_token)
        self.assertEqual(status, 404)

    def test_conflict_and_newer_overwrite(self):
        self.bootstrap()
        engineer_token, _ = self.create_engineer("eng2")

        status, _ = self.request(
            "PUT", "/api/collections/test_records/r1",
            {"payload": {"id": "r1", "v": 2}, "updatedAtMs": 2000},
            token=engineer_token,
        )
        self.assertEqual(status, 200)

        # старая версия отклоняется с 409 и телом текущего объекта
        status, data = self.request(
            "PUT", "/api/collections/test_records/r1",
            {"payload": {"id": "r1", "v": 1}, "updatedAtMs": 1000},
            token=engineer_token,
        )
        self.assertEqual(status, 409)
        self.assertEqual(data["item"]["payload"]["v"], 2)

        # более новая версия принимается
        status, data = self.request(
            "PUT", "/api/collections/test_records/r1",
            {"payload": {"id": "r1", "v": 3}, "updatedAtMs": 3000},
            token=engineer_token,
        )
        self.assertEqual(status, 200)
        self.assertEqual(data["item"]["payload"]["v"], 3)

    def test_payload_validation(self):
        self.bootstrap()
        engineer_token, _ = self.create_engineer("eng3")
        status, _ = self.request(
            "PUT", "/api/collections/test_records/r1",
            {"payload": "not-an-object", "updatedAtMs": 1},
            token=engineer_token,
        )
        self.assertEqual(status, 400)

    def test_delete_rules_and_tombstone(self):
        self.bootstrap()
        eng1_token, eng1_id = self.create_engineer("eng_a")
        eng2_token, _ = self.create_engineer("eng_b")

        self.request(
            "PUT", "/api/collections/batch_projects/p_own",
            {"payload": {"id": "p_own"}, "updatedAtMs": 1000}, token=eng1_token,
        )
        self.request(
            "PUT", "/api/collections/batch_projects/p_other",
            {"payload": {"id": "p_other"}, "updatedAtMs": 1000}, token=eng2_token,
        )

        # engineer не может удалить чужое
        status, _ = self.request("DELETE", "/api/collections/batch_projects/p_other", token=eng1_token)
        self.assertEqual(status, 403)

        # своё — можно, остаётся tombstone
        status, data = self.request("DELETE", "/api/collections/batch_projects/p_own", token=eng1_token)
        self.assertEqual(status, 200)
        self.assertTrue(data["item"]["deleted"])
        self.assertGreater(data["item"]["updatedAtMs"], 1000)

        status, data = self.request("GET", "/api/collections/batch_projects", token=eng1_token)
        by_id = {i["id"]: i for i in data["items"]}
        self.assertTrue(by_id["p_own"]["deleted"])
        self.assertFalse(by_id["p_other"]["deleted"])

        # admin может удалить чужое
        status, data = self.request("DELETE", "/api/collections/batch_projects/p_other", token=self.admin_token)
        self.assertEqual(status, 200)
        self.assertTrue(data["item"]["deleted"])

    def test_users_management_admin_only(self):
        self.bootstrap()
        viewer_token, viewer = self.register("viewer2")
        engineer_token, engineer_id = self.create_engineer("eng4")
        viewer_id = self.user_id("viewer2")

        status, _ = self.request("GET", "/api/users", token=viewer_token)
        self.assertEqual(status, 403)
        status, _ = self.request("GET", "/api/users", token=engineer_token)
        self.assertEqual(status, 403)

        status, data = self.request("GET", "/api/users", token=self.admin_token)
        self.assertEqual(status, 200)
        self.assertEqual(len(data["users"]), 3)

        # повышение роли
        status, data = self.request("PATCH", f"/api/users/{viewer_id}", {"role": "engineer"}, token=self.admin_token)
        self.assertEqual(status, 200)
        self.assertEqual(data["user"]["role"], "engineer")

        # нельзя изменить собственную роль
        status, _ = self.request(
            "PATCH", f"/api/users/{self.admin_user['id']}", {"role": "viewer"}, token=self.admin_token
        )
        self.assertEqual(status, 400)

        # назначаем второго администратора и входим под ним
        _, second_admin = self.register("admin2")
        status, data = self.request(
            "PATCH", f"/api/users/{second_admin['id']}", {"role": "admin"}, token=self.admin_token
        )
        self.assertEqual(status, 200, data)
        status, login_data = self.request(
            "POST", "/api/auth/login", {"username": "admin2", "password": "secret123"}
        )
        self.assertEqual(status, 200)
        second_admin_token = login_data["token"]

        # admin2 понижает admin1 — допустимо, остаётся один активный админ (admin2)
        status, data = self.request(
            "PATCH", f"/api/users/{self.admin_user['id']}", {"role": "viewer"}, token=second_admin_token
        )
        self.assertEqual(status, 200, data)
        self.assertEqual(data["user"]["role"], "viewer")

        # теперь admin2 — последний админ, его нельзя понизить/отключить/удалить
        status, _ = self.request(
            "PATCH", f"/api/users/{second_admin['id']}", {"role": "viewer"}, token=second_admin_token
        )
        self.assertEqual(status, 400)
        status, _ = self.request("DELETE", f"/api/users/{second_admin['id']}", token=second_admin_token)
        self.assertEqual(status, 400)

    def test_deactivation_revokes_sessions(self):
        self.bootstrap()
        token, user = self.register("to_disable")
        status, _ = self.request("PATCH", f"/api/users/{user['id']}", {"active": False}, token=self.admin_token)
        self.assertEqual(status, 200)
        status, _ = self.request("GET", "/api/auth/me", token=token)
        self.assertEqual(status, 401)
        status, _ = self.request("POST", "/api/auth/login", {"username": "to_disable", "password": "secret123"})
        self.assertEqual(status, 403)
        # удаление
        status, _ = self.request("DELETE", f"/api/users/{user['id']}", token=self.admin_token)
        self.assertEqual(status, 204)
        status, _ = self.request("GET", "/api/auth/me", token=token)
        self.assertEqual(status, 401)

    def test_create_user_helper(self):
        db_path = os.path.join(self.tmpdir.name, "cli.db")
        db = srv.Database(db_path)
        state = srv.ServerState(db)
        user = state.create_user("cliadmin", "secret123", "CLI Админ", role="admin")
        self.assertEqual(user["role"], "admin")
        with self.assertRaises(srv.ApiError):
            state.create_user("cliadmin", "secret123")

    def request_raw(self, method, path, data=None, token=None, content_type=None):
        url = f"http://127.0.0.1:{self.port}{path}"
        req = urllib.request.Request(url, data=data, method=method)
        if data is not None and content_type:
            req.add_header("Content-Type", content_type)
        if token:
            req.add_header("Authorization", f"Bearer {token}")
        try:
            with urllib.request.urlopen(req, timeout=10) as resp:
                return resp.status, resp.read(), resp.headers.get("Content-Type")
        except urllib.error.HTTPError as err:
            return err.code, err.read(), err.headers.get("Content-Type")

    def test_hub_files_and_caption_validation(self):
        self.bootstrap()
        viewer_token, _ = self.register("hub_viewer")
        eng_token, _ = self.create_engineer("hub_eng")
        photo = b"\xff\xd8\xff\xe0fake-jpeg-bytes\x00\x01\x02"

        # viewer не может загружать файлы
        status, _, _ = self.request_raw("PUT", "/api/files/photo1", photo, viewer_token, "image/jpeg")
        self.assertEqual(status, 403)
        # без авторизации нельзя читать
        status, _, _ = self.request_raw("GET", "/api/files/photo1")
        self.assertEqual(status, 401)

        # engineer загружает файл
        status, raw, _ = self.request_raw("PUT", "/api/files/photo1", photo, eng_token, "image/jpeg")
        self.assertEqual(status, 200, raw)
        # viewer читает файл
        status, data, ctype = self.request_raw("GET", "/api/files/photo1", token=viewer_token)
        self.assertEqual(status, 200)
        self.assertEqual(data, photo)
        self.assertEqual(ctype, "image/jpeg")
        # список файлов
        status, data = self.request("GET", "/api/files", token=eng_token)
        self.assertEqual(status, 200)
        self.assertEqual(data["files"][0]["id"], "photo1")
        self.assertEqual(data["files"][0]["size"], len(photo))

        # коллекции хаба: папка обязана иметь имя
        status, _ = self.request(
            "PUT", "/api/collections/hub_folders/f1", {"payload": {"name": ""}, "updatedAtMs": 1000},
            token=eng_token,
        )
        self.assertEqual(status, 400)
        status, _ = self.request(
            "PUT", "/api/collections/hub_folders/f1", {"payload": {"name": "Лаборатория"}, "updatedAtMs": 1000},
            token=eng_token,
        )
        self.assertEqual(status, 200)
        # партия обязана иметь title и folderId
        status, _ = self.request(
            "PUT", "/api/collections/hub_batches/b1", {"payload": {"title": "Партия", "folderId": "f1"}, "updatedAtMs": 1000},
            token=eng_token,
        )
        self.assertEqual(status, 200)
        status, _ = self.request(
            "PUT", "/api/collections/hub_batches/b2", {"payload": {"title": "Без папки"}, "updatedAtMs": 1000},
            token=eng_token,
        )
        self.assertEqual(status, 400)
        # фото в хабе обязано иметь непустую подпись и fileId
        status, _ = self.request(
            "PUT", "/api/collections/hub_photos/hp1",
            {"payload": {"fileId": "photo1", "batchId": "b1", "caption": "   "}, "updatedAtMs": 1000},
            token=eng_token,
        )
        self.assertEqual(status, 400)
        status, _ = self.request(
            "PUT", "/api/collections/hub_photos/hp1",
            {"payload": {"fileId": "photo1", "batchId": "b1", "caption": "Образец 1, общий вид"}, "updatedAtMs": 1000},
            token=eng_token,
        )
        self.assertEqual(status, 200)
        # viewer не может писать в коллекции хаба
        status, _ = self.request(
            "PUT", "/api/collections/hub_photos/hp2",
            {"payload": {"fileId": "photo1", "batchId": "b1", "caption": "x"}, "updatedAtMs": 1000},
            token=viewer_token,
        )
        self.assertEqual(status, 403)

        # удаление файла: другой engineer — 403, admin — 204
        eng2_token, _ = self.create_engineer("hub_eng2")
        status, _, _ = self.request_raw("DELETE", "/api/files/photo1", token=eng2_token)
        self.assertEqual(status, 403)
        status, _, _ = self.request_raw("DELETE", "/api/files/photo1", token=self.admin_token)
        self.assertEqual(status, 204)
        status, _, _ = self.request_raw("GET", "/api/files/photo1", token=eng_token)
        self.assertEqual(status, 404)

    def test_history_and_author_metadata(self):
        self.bootstrap()
        eng_token, eng_id = self.create_engineer("hist_eng")
        # создать и дважды обновить
        self.request(
            "PUT", "/api/collections/batch_projects/h1",
            {"payload": {"id": "h1", "title": "v1"}, "updatedAtMs": 1000}, token=eng_token,
        )
        self.request(
            "PUT", "/api/collections/batch_projects/h1",
            {"payload": {"id": "h1", "title": "v2"}, "updatedAtMs": 2000}, token=self.admin_token,
        )
        status, data = self.request("GET", "/api/collections/batch_projects/h1", token=eng_token)
        self.assertEqual(status, 200)
        item = data["item"]
        self.assertEqual(item["updatedBy"], self.admin_user["id"])
        self.assertEqual(item["updatedByUsername"], "admin1")
        self.assertEqual(item["updatedByName"], "Администратор")

        status, data = self.request("GET", "/api/collections/batch_projects/h1/history", token=eng_token)
        self.assertEqual(status, 200)
        hist = data["items"]
        self.assertEqual(len(hist), 2)
        self.assertEqual(hist[0]["payload"]["title"], "v2")
        self.assertEqual(hist[0]["updatedByUsername"], "admin1")
        self.assertEqual(hist[1]["payload"]["title"], "v1")
        self.assertEqual(hist[1]["updatedBy"], eng_id)
        self.assertEqual(hist[1]["updatedByUsername"], "hist_eng")

        # удаление добавляет запись в историю
        self.request("DELETE", "/api/collections/batch_projects/h1", token=self.admin_token)
        status, data = self.request("GET", "/api/collections/batch_projects/h1/history", token=eng_token)
        self.assertEqual(status, 200)
        self.assertEqual(len(data["items"]), 3)
        self.assertEqual(data["items"][0]["action"], "delete")
        self.assertTrue(data["items"][0]["deleted"])

    def test_chat_messages(self):
        self.bootstrap()
        viewer_token, viewer = self.register("chat_viewer", display_name="Наблюдатель Чат")
        eng_token, _ = self.create_engineer("chat_eng")

        # пустое сообщение отклоняется
        status, _ = self.request("POST", "/api/chat", {"text": "   "}, token=viewer_token)
        self.assertEqual(status, 400)
        # наблюдатель тоже может писать в чат
        status, data = self.request("POST", "/api/chat", {"text": "Привет, коллеги!"}, token=viewer_token)
        self.assertEqual(status, 201)
        self.assertEqual(data["message"]["displayName"], "Наблюдатель Чат")
        self.assertEqual(data["message"]["username"], "chat_viewer")
        status, data2 = self.request("POST", "/api/chat", {"text": "На связи"}, token=eng_token)
        self.assertEqual(status, 201)

        status, data = self.request("GET", "/api/chat", token=viewer_token)
        self.assertEqual(status, 200)
        self.assertEqual(len(data["messages"]), 2)
        self.assertEqual(data["messages"][0]["text"], "Привет, коллеги!")
        self.assertEqual(data["messages"][1]["text"], "На связи")
        first_id = data["messages"][0]["id"]

        # выборка только новых сообщений
        status, data = self.request("GET", f"/api/chat?after={first_id}", token=viewer_token)
        self.assertEqual(status, 200)
        self.assertEqual(len(data["messages"]), 1)
        self.assertEqual(data["messages"][0]["text"], "На связи")

        # без авторизации нельзя
        status, _ = self.request("GET", "/api/chat")
        self.assertEqual(status, 401)

        # удаление сообщения — только администратор
        msg_id = data["messages"][0]["id"]
        status, _ = self.request("DELETE", f"/api/chat/{msg_id}", token=eng_token)
        self.assertEqual(status, 403)
        status, _ = self.request("DELETE", f"/api/chat/{msg_id}", token=self.admin_token)
        self.assertEqual(status, 204)
        status, data = self.request("GET", "/api/chat", token=viewer_token)
        self.assertEqual(len(data["messages"]), 1)

    def test_photobooth_screen(self):
        self.bootstrap()
        viewer_token, _ = self.register("pb_viewer")
        eng_token, _ = self.create_engineer("pb_eng")

        status, data = self.request("GET", "/api/photobooth/screen", token=viewer_token)
        self.assertEqual(status, 200)
        self.assertEqual(data["screen"]["cipher"], "")

        # пустой шифр отклоняется
        status, _ = self.request("PUT", "/api/photobooth/screen", {"cipher": "  "}, token=eng_token)
        self.assertEqual(status, 400)
        # наблюдатель не может менять шифр
        status, _ = self.request("PUT", "/api/photobooth/screen", {"cipher": "N5-1Сw"}, token=viewer_token)
        self.assertEqual(status, 403)
        # инженер устанавливает шифр
        status, data = self.request("PUT", "/api/photobooth/screen", {"cipher": "N5-1Сw"}, token=eng_token)
        self.assertEqual(status, 200)
        self.assertEqual(data["screen"]["cipher"], "N5-1Сw")
        self.assertEqual(data["screen"]["updatedByUsername"], "pb_eng")
        # любой авторизованный читает текущий шифр
        status, data = self.request("GET", "/api/photobooth/screen", token=viewer_token)
        self.assertEqual(status, 200)
        self.assertEqual(data["screen"]["cipher"], "N5-1Сw")
        self.assertIsNotNone(data["screen"]["updatedByName"])
        # без авторизации нельзя
        status, _ = self.request("GET", "/api/photobooth/screen")
        self.assertEqual(status, 401)

    def test_cors_preflight(self):
        req = urllib.request.Request(
            f"http://127.0.0.1:{self.port}/api/auth/login", method="OPTIONS"
        )
        with urllib.request.urlopen(req, timeout=10) as resp:
            self.assertEqual(resp.status, 204)
            self.assertEqual(resp.headers.get("Access-Control-Allow-Origin"), "*")


if __name__ == "__main__":
    unittest.main()
