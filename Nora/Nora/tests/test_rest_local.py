import os
import unittest
from unittest.mock import patch
from comm import nora_rest as rest


@unittest.skipUnless(rest._FLASK, "requires Flask")
class LocalRest(unittest.TestCase):
    def test_default_host(self):
        import runpy
        from pathlib import Path
        with patch.dict(os.environ, {"Nora_HOST": "0.0.0.0"}):
            self.assertEqual(runpy.run_path(str(Path(__file__).parents[1] / "core/config.py"))["SERVER_HOST"], "127.0.0.1")

    def test_missing_token(self):
        with patch.dict(os.environ, {"DASHBOARD_TOKEN": ""}), patch("threading.Thread.start") as start:
            rest.RestServer().start()
            start.assert_not_called()
            self.assertIsNone(rest.create_rest_blueprint())

    def test_local(self):
        with patch.dict(os.environ, {"DASHBOARD_TOKEN": "fixture"}), patch("flask.Flask.run") as run, patch("threading.Thread.start", lambda t: t.run()):
            server = rest.RestServer()
            server.start()
            self.assertEqual(run.call_args.kwargs["host"], "127.0.0.1")
            self.assertFalse(run.call_args.kwargs["debug"])
            client = server._app.test_client()
            headers = {"Authorization": "Bearer fixture"}
            for path in ["/", "/api/nora/status", "/api/nora/memory", "/api/nora/alerts"]:
                self.assertEqual(client.get(path).status_code, 401)
                self.assertEqual(client.get(path, headers=headers).status_code, 200)
            for name in ("Origin", "Host"):
                self.assertEqual(client.get("/", headers={**headers, name: "example.invalid"}).status_code, 403)
            self.assertEqual(client.post("/api/nora/command", headers=headers, data=b"x"*65537).status_code, 413)
            for payload in (["bad"], {"text": 1}, {"text": "test", "room": []}):
                self.assertEqual(client.post("/api/nora/command", headers=headers, json=payload).status_code, 400)
            for _ in range(125):
                response = client.get("/", headers=headers)
            self.assertEqual(response.status_code, 429)

    def test_access_log(self):
        from unittest.mock import Mock
        with patch.dict(os.environ, {"DASHBOARD_TOKEN": "fixture"}), patch("flask.Flask.run") as run, patch("threading.Thread.start", lambda t: t.run()):
            rest.RestServer().start()
        handler = run.call_args.kwargs["request_handler"]
        request = Mock(command="GET", path="/?text=private-fixture", requestline="GET /?text=private-fixture HTTP/1.1")
        handler.log_request(request, 200, 8)
        self.assertNotIn("private-fixture", repr(request.mock_calls))
