"""Loopback tests for the in-memory laptop display, without external services."""

import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

from . import companion
from .jarviz_v1 import app

ORIGIN = "http://127.0.0.1:5000"
API = "/api/companion/"


async def from_laptop(scope, receive, send):
    # Older Starlette versions don't provide a TestClient(client=...) option.
    await app({**scope, "client": ("127.0.0.1", 34567)}, receive, send)


class CompanionTests(unittest.TestCase):
    def setUp(self):
        self.client = self.enterContext(TestClient(from_laptop, base_url=ORIGIN))
        self.clock = self.enterContext(patch.object(companion, "monotonic", return_value=1000))
        self.enterContext(patch.object(companion, "_session", None))

    def desktop(self, action, token=None):
        headers = {"Origin": ORIGIN, "X-Mukke": "laptop"}
        if token:
            headers["Authorization"] = "Bearer " + token
        return self.client.post(API + "desktop/" + action, headers=headers)

    def start(self):
        result = self.desktop("start")
        self.assertEqual(result.status_code, 200)
        return result.json()

    def pair(self, code):
        return self.client.post(API + "pair", json={"code": code})

    def connect(self):
        data = self.start()
        phone = self.pair(data["code"]).json()["token"]
        self.assertNotEqual(data["token"], phone)
        return data["token"], phone

    def send(self, token, cmd="show", persona="Jarviz", **extra):
        return self.client.post(
            API + "command", headers={"Authorization": "Bearer " + token},
            json={"command": cmd, "persona": persona, **extra},
        )

    def test_browser_isolation_and_local_only(self):
        page = self.client.get("/laptop")
        self.assertEqual(page.status_code, 200)
        self.assertIsNone(companion._session)
        self.assertIn("frame-ancestors 'none'", page.headers["Content-Security-Policy"])
        self.assertNotIn("__NONCE__", page.text)
        self.assertEqual(page.headers["Cache-Control"], "no-store")
        self.assertIn('hidden href="https://web.whatsapp.com/"', page.text)
        self.assertIn('hidden href="https://meet.google.com/"', page.text)
        self.assertNotIn("window.open", page.text)
        with TestClient(app, base_url=ORIGIN) as other:
            self.assertEqual(other.get("/laptop").status_code, 403)
        for headers in [{}, {"Origin": ORIGIN}, {"X-Mukke": "laptop"},
                        {"Origin": "https://example.org", "X-Mukke": "laptop"},
                        {"Origin": ORIGIN, "X-Mukke": "laptop", "Host": "example.org"}]:
            response = self.client.post(API + "desktop/start", headers=headers)
            self.assertEqual(response.status_code, 403)
        self.assertIsNone(companion._session)

    def test_single_use_and_separate_tokens(self):
        with patch.object(companion.secrets, "randbelow", return_value=92):
            start = self.start()
        self.assertEqual(start["code"], "00000092")
        self.assertEqual(self.desktop("start").status_code, 409)
        self.assertEqual(self.send(start["token"]).status_code, 401)
        phone = self.pair(start["code"]).json()["token"]
        self.assertEqual(self.pair(start["code"]).status_code, 401)
        self.assertEqual(self.send(start["token"]).status_code, 401)
        self.assertEqual(self.desktop("end", phone).status_code, 401)
        self.assertEqual(self.desktop("poll", phone).status_code, 401)
        state = self.desktop("poll", start["token"]).json()
        self.assertTrue(state["paired"])
        self.assertNotIn("token", state)
        self.assertNotIn("code", state)

    def test_persona_size_links_and_home(self):
        desktop, phone = self.connect()
        for cmd, persona, size, link in [
            ("show", "Jarviz", "normal", ""),
            ("small", "Astra", "small", ""),
            ("whatsapp", "Astra", "small", "whatsapp"),
            ("large", "Astra", "large", "whatsapp"),
            ("meet", "Jarviz", "large", "meet"),
            ("show", "Jarviz", "normal", ""),
        ]:
            self.assertEqual(self.send(phone, cmd, persona).json(), {"ok": True})
            data = self.desktop("poll", desktop).json()
            self.assertEqual((data["persona"], data["size"], data["link"]), (persona, size, link))
        self.assertEqual(self.send(phone, "home").json(), {"ok": True})
        self.assertEqual(self.desktop("poll", desktop).status_code, 401)
        self.assertEqual(self.send(phone).status_code, 401)

    def test_reject_arbitrary_data(self):
        desktop, phone = self.connect()
        for response in [
            self.send(phone, "open_url"), self.send(phone, "meet", "Fremder"),
            self.send(phone, url="https://example.org"),
            self.send(phone, message="test"), self.send(phone, ["meet"]),
            self.client.post(API + "command", json={}),
        ]:
            self.assertEqual(response.status_code, 400)
        self.assertEqual(self.send(phone, "x" * 512).status_code, 413)
        self.assertEqual(self.client.post(API + "pair", content=b"{}").status_code, 415)
        self.assertEqual(self.desktop("poll", desktop).json()["persona"], "")

    def test_desktop_cancellation_and_unpair(self):
        start = self.start()
        self.assertTrue(self.desktop("end", start["token"]).json()["ok"])
        self.assertEqual(self.pair(start["code"]).status_code, 401)
        desktop, phone = self.connect()
        self.assertTrue(self.desktop("end", desktop).json()["ok"])
        self.assertEqual(self.send(phone).status_code, 401)
        self.connect()
        self.assertEqual(self.send(phone).status_code, 401)

    def test_code_limit(self):
        data = self.start()
        wrong = "22222222" if data["code"] == "11111111" else "11111111"
        for _ in range(5):
            self.assertEqual(self.pair(wrong).status_code, 401)
        self.assertEqual(self.pair(data["code"]).status_code, 401)

    def test_code_and_idle_timeout_despite_polling(self):
        data = self.start()
        for _ in range(11):
            self.clock.return_value += 10
            self.assertEqual(self.desktop("poll", data["token"]).status_code, 200)
        self.clock.return_value += 10
        self.assertEqual(self.pair(data["code"]).status_code, 401)
        desktop, phone = self.connect()
        for _ in range(89):
            self.clock.return_value += 10
            self.assertEqual(self.desktop("poll", desktop).status_code, 200)
        self.clock.return_value += 10
        self.assertEqual(self.send(phone).status_code, 401)

    def test_disconnected_laptop(self):
        _, phone = self.connect()
        self.clock.return_value += 20
        self.assertEqual(self.send(phone).status_code, 410)
        self.assertEqual(self.send(phone).status_code, 401)
        self.connect()
