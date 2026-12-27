import io
import base64
import json
import unittest
from unittest.mock import patch

import gateway


def message(update_id=1, sender=42, date=1000, text="привет"):
    return {"update_id": update_id, "message": {"date": date, "text": text,
            "chat": {"id": sender, "type": "private"}, "from": {"id": sender}}}


def callback(update_id=1, sender=42, date=1000, data="nora:gateway:wake"):
    return {"update_id": update_id, "callback_query": {"id": "callback", "data": data,
            "from": {"id": sender}, "message": {"date": date, "chat": {"id": sender, "type": "private"}}}}


class GatewayTests(unittest.TestCase):
    def setUp(self):
        self.g = gateway.Gateway("123456:" + "a" * 30, 42, "00:11:22:aa:bb:cc", "192.168.1.255", "x" * 40)

    def test_auth_and_bind(self):
        self.assertTrue(self.g.authorized("Bearer " + "x" * 40))
        self.assertFalse(self.g.authorized("Bearer " + "x" * 39))
        for host in ("127.0.0.1", "192.168.1.3", "10.1.1.1", "172.16.1.1"):
            self.assertTrue(gateway.private_address(host))
        for host in ("0.0.0.0", "localhost", "8.8.8.8", "169.254.1.1", "::1"):
            self.assertFalse(gateway.private_address(host))

    def test_owner_and_wake_ttl(self):
        self.assertIsNone(self.g.accept(message(sender=43, text="/wake"), now=1000))
        self.assertEqual(self.g.accept(message(text="/wake", date=939), now=1000)[0], "stale")
        self.assertEqual(self.g.accept(message(text="/wake", date=1000), now=1000)[0], "wake")
        self.assertEqual(self.g.accept(message(text="/wake", date=1010), now=1010)[0], "cooldown")
        self.assertEqual(self.g.accept(message(text="/wake", date=1031), now=1031)[0], "wake")

    def test_callback_owner_and_age(self):
        self.assertIsNone(self.g.accept(callback(sender=43), now=1000))
        self.assertEqual(self.g.accept(callback(date=939), now=1000)[0], "callback_expired")
        self.assertEqual(self.g.accept(callback(date=1000), now=1000)[0], "wake")

    def test_queue_ack_expiry_and_bounded(self):
        self.assertEqual(self.g.accept(message(), now=1000)[0], "offline")
        self.assertEqual(self.g.updates(0, now=1001), [])
        self.assertEqual(self.g.accept(message(date=1001), now=1001)[0], "queued")
        self.assertEqual(len(self.g.updates(0, now=1002)), 1)
        self.assertEqual(len(self.g.updates(0, now=1002)), 1)
        self.assertEqual(self.g.updates(2, now=1003), [])
        for n in range(130):
            self.g.accept(message(update_id=n + 2, date=1004), now=1004)
        self.assertEqual(len(self.g.updates(0, now=1005)), 128)
        self.assertEqual(self.g.updates(0, now=1065), [])

    def test_path_validation(self):
        self.assertEqual(gateway.valid_path("photos/file_1.jpg"), "photos/file_1.jpg")
        for path in ("../secret", "%2e%2e/secret", "/absolute", "a//b", "a/./b", "https://bad", "a?b"):
            self.assertIsNone(gateway.valid_path(path))

    @patch("gateway.telegram")
    def test_poll_discards_backlog_before_receiving(self, call):
        call.side_effect = [{"ok": True, "result": [message(update_id=20, text="/wake")]}, KeyboardInterrupt()]
        with self.assertRaises(KeyboardInterrupt):
            self.g.poll()
        self.assertEqual(call.call_args_list[0].args[2]["offset"], -1)
        self.assertEqual(call.call_args_list[1].args[2]["offset"], 21)
        self.assertEqual(len(self.g.queue), 0)

    @patch("gateway.send_wake")
    @patch("gateway.telegram")
    @patch("gateway.time.time", return_value=1000)
    def test_expired_wake_callback_asks_for_new_confirmation(self, clock, call, wake):
        call.side_effect = [{"ok": True, "result": []},
                            {"ok": True, "result": [callback(date=900)]},
                            {"ok": True}, {"ok": True}, KeyboardInterrupt()]
        with self.assertRaises(KeyboardInterrupt):
            self.g.poll()
        wake.assert_not_called()
        self.assertEqual(call.call_args_list[2].args[1], "answerCallbackQuery")
        payload = call.call_args_list[3].args[2]
        button = payload["reply_markup"]["inline_keyboard"][0][0]
        self.assertEqual(button, {"text": "Подтвердить пробуждение", "callback_data": "nora:gateway:wake"})

    def handler(self, path, payload, auth=True):
        handler = gateway.Handler.__new__(gateway.Handler)
        handler.gateway = self.g
        body = json.dumps(payload).encode()
        handler.path = path
        handler.headers = {"Authorization": "Bearer " + ("x" * 40 if auth else "bad"), "Content-Length": str(len(body))}
        handler.rfile = io.BytesIO(body)
        replies = []
        handler.reply = lambda status, result, content_type="application/json": replies.append((status, result))
        handler.do_POST()
        return replies[0]

    @patch("gateway.telegram")
    def test_api_auth_owner_and_allowlist(self, call):
        self.assertEqual(self.handler("/api/sendMessage", {"chat_id": 42}, auth=False)[0], 401)
        self.assertEqual(self.handler("/api/sendMessage", {"chat_id": 43})[0], 403)
        self.assertEqual(self.handler("/api/deleteWebhook", {})[0], 404)
        call.assert_not_called()
        call.return_value = {"ok": True, "result": {"message_id": 3}}
        self.assertEqual(self.handler("/api/sendMessage", {"chat_id": 42, "text": "hello"})[0], 200)
        self.assertEqual(call.call_args.args[1], "sendMessage")

    @patch("gateway.telegram")
    def test_local_getupdates_does_not_poll_telegram(self, call):
        self.g.updates(0, now=999)
        self.g.accept(message(), now=1000)
        with patch("gateway.time.time", return_value=1001):
            status, result = self.handler("/api/getUpdates", {"offset": 0})
        self.assertEqual(status, 200)
        self.assertEqual(result["result"][0]["update_id"], 1)
        call.assert_not_called()

    @patch("gateway.upload_document")
    def test_document_owner_check(self, upload):
        self.assertEqual(self.handler("/api/sendDocument", {"chat_id": 43, "filename": "x", "data": "eA=="})[0], 403)
        upload.assert_not_called()

    @patch("gateway.OPENER.open")
    def test_document_payload_and_filename(self, opened):
        opened.return_value.__enter__.return_value.read.return_value = b'{"ok":true,"result":{}}'
        token = "123456:" + "a" * 30
        result = gateway.upload_document(token, 42, {"filename": "документ.txt", "data": base64.b64encode(b"abc").decode(), "caption": "test"})
        self.assertTrue(result["ok"])
        request = opened.call_args.args[0]
        self.assertIn("документ.txt".encode(), request.data)
        self.assertIn(b"abc", request.data)
        for name in ("../x", 'x"\r\n', "a/b"):
            with self.assertRaises(ValueError):
                gateway.upload_document(token, 42, {"filename": name, "data": "eA=="})


class MiniAppTests(unittest.TestCase):
    def setUp(self):
        self.g = gateway.Gateway("123456:" + "a" * 30, 42, "00:11:22:aa:bb:cc", "192.168.1.255", "x" * 40)

    def signed(self, user=42, stamp=1000, token=None):
        import hashlib
        import hmac
        import urllib.parse
        values = {"auth_date": str(stamp), "user": json.dumps({"id": user}, separators=(",", ":")), "query_id": "abc"}
        check = "\n".join(k + "=" + values[k] for k in sorted(values))
        secret = hmac.new(b"WebAppData", (token or self.g.token).encode(), hashlib.sha256).digest()
        values["hash"] = hmac.new(secret, check.encode(), hashlib.sha256).hexdigest()
        return "tma " + urllib.parse.urlencode(values)

    def test_hmac_validity_owner_expiry_and_duplicate(self):
        from mini_auth import verify
        header = self.signed()
        self.assertTrue(verify(header, self.g.token, 42, now=1000))
        self.assertFalse(verify(header + "&auth_date=1000", self.g.token, 42, now=1000))
        self.assertFalse(verify(self.signed(user=43), self.g.token, 42, now=1000))
        self.assertFalse(verify(header, self.g.token, 42, now=1301))
        self.assertFalse(verify(header, self.g.token, 42, now=989))
        self.assertFalse(verify(self.signed(token="wrong"), self.g.token, 42, now=1000))
        self.assertFalse(verify("tma " + "x" * 16385, self.g.token, 42, now=1000))

    def test_mini_state_requires_telegram_auth(self):
        handler = gateway.Handler.__new__(gateway.Handler)
        handler.gateway = self.g
        handler.path = "/mini/state"
        handler.rfile = io.BytesIO(b"{}")
        handler.headers = {"Authorization": "Bearer " + "x" * 40, "Content-Length": "2"}
        replies = []
        handler.reply = lambda status, result, content_type="application/json": replies.append((status, result))
        handler.do_POST()
        self.assertEqual(replies[-1][0], 401)
        handler.headers["Authorization"] = self.signed()
        handler.rfile = io.BytesIO(b"{}")
        with patch("mini_auth.time.time", return_value=1000):
            handler.do_POST()
        self.assertEqual(replies[-1][0], 200)
        self.assertTrue(replies[-1][1]["ok"])

    @patch("gateway.telegram")
    def test_mini_action_to_desktop_and_confirmation_round_trip(self, network):
        import uuid
        self.g.updates(0, now=1000, generation="", state={"device": {"name": "Mac"}})

        def mini_post(payload):
            handler = gateway.Handler.__new__(gateway.Handler)
            handler.gateway = self.g
            handler.path = "/mini/action"
            body = json.dumps(payload).encode()
            handler.headers = {"Authorization": self.signed(), "Content-Length": str(len(body))}
            handler.rfile = io.BytesIO(body)
            replies = []
            handler.reply = lambda status, result, content_type="application/json": replies.append((status, result))
            with patch("mini_auth.time.time", return_value=1000), patch("gateway.time.time", return_value=1000):
                handler.do_POST()
            return replies[-1]

        status, accepted = mini_post({"request_id": str(uuid.uuid4()), "command": "/shutdown"})
        self.assertEqual((status, accepted["status"]), (200, "queued"))
        pending = self.g.updates(0, now=1001, generation=self.g.generation)
        self.assertEqual(pending[0]["message"]["text"], "/shutdown")
        network.return_value = {"ok": True, "result": {"message_id": 9}}
        sender = GatewayTests()
        sender.g = self.g
        with patch("gateway.time.time", return_value=1001):
            status, _ = sender.handler("/api/sendMessage", {"chat_id": 42, "text": "Подтвердите", "reply_markup": {
                "inline_keyboard": [[{"text": "Да", "callback_data": "secure-button"}]]}})
        self.assertEqual(status, 200)
        status, accepted = mini_post({"request_id": str(uuid.uuid4()), "callback": "secure-button"})
        self.assertEqual((status, accepted["status"]), (200, "queued"))
        batch = self.g.updates(2, now=1002, generation=self.g.generation)
        self.assertEqual(batch[0]["callback_query"]["data"], "secure-button")
        self.assertTrue(batch[0]["callback_query"]["id"].startswith("mini-"))

    def test_public_url_requires_https_and_app_path(self):
        self.assertEqual(gateway.mini_url("https://nora.example/app/"), "https://nora.example/app/")
        for value in ("http://nora.example/app/", "https://127.0.0.1/app/", "https://nora.local/app/", "https://nora.example/api/", "https://u:p@nora.example/app/"):
            self.assertIsNone(gateway.mini_url(value))

    def test_offline_action_dedup_and_allowlist(self):
        import uuid
        req = str(uuid.uuid4())
        self.assertEqual(self.g.mini_action({"request_id": req, "command": "/status"}, now=1000)["error"], "offline")
        self.g.updates(0, now=1001, generation="")
        self.assertTrue(self.g.mini_action({"request_id": req, "command": "/status"}, now=1002)["ok"])
        self.assertEqual(self.g.mini_action({"request_id": req, "command": "/status"}, now=1002)["error"], "duplicate_request")
        self.assertEqual(self.g.mini_action({"request_id": str(uuid.uuid4()), "command": "/shell rm -rf /"}, now=1002)["error"], "invalid_command")
        self.assertEqual(self.g.mini_action({"request_id": str(uuid.uuid4()), "command": None}, now=1002)["error"], "invalid_command")

    def test_generation_sequence_and_callbacks(self):
        import uuid
        self.g.updates(0, now=1000, generation="")
        self.g.accept(message(update_id=999, date=1000), now=1000)
        self.g.record_reply({"text": "Confirm?", "reply_markup": {"inline_keyboard": [[{"text": "Yes", "callback_data": "issued"}]]}},
                            {"ok": True, "result": {"message_id": 8}}, now=1000)
        self.assertEqual(self.g.mini_action({"request_id": str(uuid.uuid4()), "callback": "unknown"}, now=1000)["error"], "expired_button")
        self.assertTrue(self.g.mini_action({"request_id": str(uuid.uuid4()), "callback": "issued"}, now=1000)["ok"])
        batch = self.g.updates(5000, now=1001, generation="previous-session")
        self.assertEqual([item["update_id"] for item in batch], [1, 2])
        self.assertEqual(batch[1]["callback_query"]["data"], "issued")
        self.assertEqual(self.g.mini_action({"request_id": str(uuid.uuid4()), "callback": "issued"}, now=1001)["error"], "expired_button")
        self.assertEqual(self.g.updates(3, now=1002, generation=self.g.generation), [])
        self.assertNotEqual(self.g.generation, gateway.Gateway("t", 42, "00:11:22:aa:bb:cc", "192.168.1.255", "x" * 40).generation)

    def test_state_hidden_when_offline(self):
        self.g.updates(0, now=1000, generation="", state={"secret": "owner-only"})
        self.assertEqual(self.g.mini_state(now=1001)["state"], {"secret": "owner-only"})
        self.assertIsNone(self.g.mini_state(now=1031)["state"])
        self.assertFalse(self.g.mini_state(now=1031)["online"])

    @patch("gateway.send_wake")
    def test_wake_offline_and_dedup(self, wake):
        import uuid
        rid = str(uuid.uuid4())
        self.assertTrue(self.g.mini_action({"request_id": rid, "command": "/wake"}, now=1000)["ok"])
        self.assertEqual(self.g.mini_action({"request_id": rid, "command": "/wake"}, now=1000)["error"], "duplicate_request")
        wake.assert_called_once()


if __name__ == "__main__":
    unittest.main()
