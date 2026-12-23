"""Loopback integration tests. No real model requests or user data needed."""

import base64
import io
import json
import os
import socket
import threading
import time
import unittest
from unittest.mock import patch

import httpx
import uvicorn
from PIL import Image
from websockets.exceptions import InvalidStatus
from websockets.sync.client import connect

from . import jarviz_v1 as api


def model_result(text="Ein Vorschlag", route="", **extra):
    result = {"answer": text, "route": route, **extra}
    return {"status": "completed", "output": [{
        "type": "message",
        "content": [{"type": "output_text", "text": json.dumps(result)}],
    }]}


def upstream(body):
    return httpx.Response(200, json=body, request=httpx.Request("POST", "https://example.invalid"))


class JarvizTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        sock = socket.socket()
        sock.bind(("127.0.0.1", 0))
        cls.addClassCleanup(sock.close)
        cls.addr = f"127.0.0.1:{sock.getsockname()[1]}"
        server = uvicorn.Server(uvicorn.Config(
            api.app, proxy_headers=False, access_log=False, log_level="error",
            ws="websockets-sansio",
        ))
        thread = threading.Thread(target=server.run, kwargs={"sockets": [sock]}, daemon=True)
        thread.start()
        cls.addClassCleanup(thread.join, 5)
        cls.addClassCleanup(setattr, server, "should_exit", True)
        deadline = time.monotonic() + 5
        while not server.started:
            if time.monotonic() > deadline:
                raise RuntimeError("Lokaler Testserver konnte nicht starten.")
            time.sleep(0.01)
        cls.client = httpx.Client(base_url="http://" + cls.addr, trust_env=False)
        cls.addClassCleanup(cls.client.close)

    def setUp(self):
        api.MODEL_STARTS.clear()
        self.addCleanup(api.MODEL_STARTS.clear)
        self.enterContext(patch.dict(os.environ, {"OPENAI_API_KEY": ""}))
        self.model = self.enterContext(patch.object(httpx.AsyncClient, "post"))

    def send(self, message, **context):
        response = self.client.post("/api/chat", json={
            "message": message, "role": "boss", "user_id": "boss", "context": context,
        })
        self.assertEqual(response.status_code, 200)
        reply = response.json()
        self.assertTrue(reply["ok"])
        self.assertEqual(reply["api_version"], "v1")
        self.assertTrue(reply["request_id"])
        self.assertTrue(reply["timestamp"])
        self.assertTrue(reply["response"].strip())
        self.assertEqual(reply["response"], reply["data"]["response"])
        self.assertEqual(reply["data"]["role"], "user")
        return reply["data"]

    def test_status_and_modules(self):
        status = self.client.get("/api/status")
        self.assertEqual(status.headers["Cache-Control"], "no-store")
        self.assertFalse(status.json()["data"]["capabilities"]["model"])
        os.environ["OPENAI_API_KEY"] = "mock"
        self.assertTrue(self.client.get("/api/status").json()["data"]["capabilities"]["model"])
        modules = self.client.get("/api/modules").json()["data"]["modules"]
        self.assertIn("avatar_realtime", {item["id"] for item in modules})
        self.assertEqual({item["route"] for item in modules if "route" in item}, set(api.ROUTES))
        self.assertNotIn("/boss", api.ROUTES)

    def test_local_routes_persona_and_fallback(self):
        self.assertIn("Astra", self.send("Wer bist du?", persona="Astra")["response"])
        self.assertIn("Jarviz", self.send("Wer bist du?")["response"])
        for route, names in api.ROUTES.items():
            reply = self.send(f"Jarviz, öffne bitte {names[0]}!")
            self.assertEqual(reply["actions"], [{"type": "open_route", "payload": {"route": route}}])
        for command in ["Öffne Musik nicht", "Öffne Boss", "Sende Geld", "x" * 4000]:
            data = self.send(command, allow_model=True)
            self.assertEqual(data["mode"], "local")
            self.assertFalse(data["actions"])
        self.model.assert_not_called()

    def test_invalid_input(self):
        for body in [[], {}, {"message": " "}, {"message": 1}, {"message": "x" * 4001},
                     {"message": "Hallo", "context": "bad"}]:
            response = self.client.post("/api/chat", json=body)
            self.assertEqual(response.status_code, 400)
            self.assertEqual(response.json()["error"]["code"], "invalid_request")
        for raw in [b"{", b'{"message":"\\udc00"}', b"X" * (api.BODY_LIMIT + 1)]:
            response = self.client.post("/api/chat", content=raw, headers={"Content-Type": "application/json"})
            self.assertEqual(response.status_code, 400)

    def test_browser_isolation(self):
        for headers in [{"Host": "foreign.example"}, {"Origin": "https://foreign.example"},
                        {"Origin": "null"}, {"Sec-Fetch-Site": "cross-site"}]:
            self.assertEqual(self.client.get("/api/status", headers=headers).status_code, 403)
        local = self.client.get("/api/status", headers={"Origin": "http://" + self.addr})
        self.assertEqual(local.status_code, 200)
        with self.assertRaises(InvalidStatus):
            connect("ws://" + self.addr + "/ws", origin="https://foreign.example", proxy=None)

    def test_no_model_without_opt_in_or_for_local_commands(self):
        os.environ["OPENAI_API_KEY"] = "mock"
        self.send("Erkläre Techno")
        for value in [False, 1, "true", None]:
            self.send("Erkläre Techno", allow_model=value)
        self.send("Sport", allow_model=True)
        self.model.assert_not_called()

    def test_model_history_is_filtered(self):
        os.environ["OPENAI_API_KEY"] = "mock"
        self.model.return_value = upstream(model_result("Eine Idee"))
        reply = self.send("Und jetzt?", persona="Astra", allow_model=True, memory="private",
                          history=[{"role": "system", "content": "private"},
                                   {"role": "user", "content": "Musik", "uid": "private"},
                                   {"role": "assistant", "content": "Welches Genre?"}])
        self.assertEqual(reply["mode"], "model")
        self.assertEqual(reply["response"], "Eine Idee")
        self.assertEqual(reply["actions"], [])
        payload = self.model.call_args.kwargs["json"]
        self.assertFalse(payload["store"])
        self.assertIn("Astra", payload["instructions"])
        self.assertNotIn("private", json.dumps(payload))
        self.assertEqual([x["content"] for x in payload["input"]], ["Musik", "Welches Genre?", "Und jetzt?"])

    def test_model_suggests_only_known_routes(self):
        os.environ["OPENAI_API_KEY"] = "mock"
        self.model.return_value = upstream(model_result("Schon geöffnet", "/sport"))
        reply = self.send("Ab ins Training", allow_model=True)
        self.assertEqual(reply["response"], "Soll ich Sport öffnen?")
        self.assertEqual(reply["actions"], [{"type": "open_route", "payload": {"route": "/sport"}}])
        for body in [model_result(route="/boss"), model_result(route="https://example.com"),
                     model_result(extra="forbidden"), model_result(text=""), {"status": "incomplete"},
                     {"status": "completed", "output": [{"type": "message", "content": [{"type": "refusal"}]}]}]:
            self.model.return_value = upstream(body)
            reply = self.send("Mehr bitte", allow_model=True)
            self.assertEqual(reply["mode"], "local")
            self.assertFalse(reply["actions"])
        self.model.side_effect = httpx.ReadTimeout("private")
        reply = self.send("Mehr bitte", allow_model=True)
        self.assertEqual(reply["mode"], "local")
        self.assertNotIn("private", reply["response"])

    def test_style_requires_consent_key_and_valid_jpeg(self):
        def style(allow, image="not jpeg"):
            return self.client.post("/api/style", json={"allow_model": allow, "jpeg": image})

        self.assertEqual(style(True).status_code, 503)
        os.environ["OPENAI_API_KEY"] = "mock"
        for value in (False, None, 1, "true"):
            self.assertEqual(style(value).status_code, 403)
        for value in ("not jpeg", "dGVzdA==", "/9j/2Q==", "A" * (api.STYLE_LIMIT + 1)):
            self.assertEqual(style(True, value).status_code, 400)
        self.model.assert_not_called()

    def test_style_transmits_only_pixels_and_fails_closed(self):
        os.environ["OPENAI_API_KEY"] = "mock"
        buf = io.BytesIO()
        Image.new("RGB", (4, 4)).save(buf, "JPEG", comment=b"camera metadata")
        self.assertIn(b"camera metadata", buf.getvalue())
        payload = {"allow_model": True, "jpeg": base64.b64encode(buf.getvalue()).decode()}
        self.model.return_value = upstream({"status": "incomplete"})
        response = self.client.post("/api/style", json=payload)
        self.assertEqual(response.status_code, 502)
        self.assertNotIn("response", response.json())
        self.model.return_value = upstream({"status": "completed", "output": [{
            "type": "message", "content": [{"type": "output_text", "text": "Dazu passt Blau."}],
        }]})
        response = self.client.post("/api/style", json=payload)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["data"]["response"], "Dazu passt Blau.")
        sent = self.model.call_args.kwargs["json"]
        self.assertFalse(sent["store"])
        image = sent["input"][0]["content"][1]["image_url"]
        self.assertTrue(image.startswith("data:image/jpeg;base64,"))
        self.assertNotIn(b"camera metadata", base64.b64decode(image.split(",")[1]))

    def test_model_budget_leaves_local_commands_available(self):
        os.environ["OPENAI_API_KEY"] = "mock"
        api.MODEL_STARTS.extend([time.monotonic()] * 20)
        self.assertEqual(self.send("Wie geht es dir?", allow_model=True)["mode"], "local")
        response = self.client.post("/api/style", json={"allow_model": True, "jpeg": "ignored"})
        self.assertEqual(response.status_code, 429)
        self.assertTrue(self.send("Öffne Musik", allow_model=True)["actions"])
        self.model.assert_not_called()

    def test_websocket_alias_and_isolation(self):
        with connect(f"ws://{self.addr}/ws", proxy=None) as first, \
                connect(f"ws://{self.addr}/", proxy=None) as second:
            sessions = []
            for ws in (first, second):
                ws.send(json.dumps({"type": "hello", "role": "boss"}))
                hello = json.loads(ws.recv(timeout=2))
                self.assertEqual(hello["type"], "hello_ack")
                self.assertEqual(hello["role"], "user")
                sessions.append(hello["session_id"])
            self.assertNotEqual(*sessions)
            first.send("{")
            self.assertEqual(json.loads(first.recv(timeout=2))["type"], "error")
            first.send(json.dumps({"type": "chat", "message": "Öffne Sport", "message_id": "abc"}))
            answer = json.loads(first.recv(timeout=2))
            self.assertEqual(answer["type"], "chat_done")
            self.assertEqual(answer["message_id"], "abc")
            self.assertEqual(answer["data"]["actions"][0]["payload"]["route"], "/sport")
            second.send(json.dumps({"type": "chat", "message": "Hallo", "message_id": "xyz"}))
            self.assertEqual(json.loads(second.recv(timeout=2))["message_id"], "xyz")


if __name__ == "__main__":
    unittest.main()
