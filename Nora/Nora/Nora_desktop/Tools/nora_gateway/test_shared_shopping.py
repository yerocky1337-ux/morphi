import hashlib
import hmac
import io
import json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import tempfile
import time
import unittest
from urllib.parse import urlencode
import uuid

import gateway
from shared_shopping import SharedShopping


def identifier():
    return str(uuid.uuid4())


class SharedShoppingTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.bot_token = "123456:" + "a" * 32
        self.secret = "test-secret" * 4
        self.path = Path(self.directory.name) / "shopping.sqlite"
        self.gateway = gateway.Gateway(self.bot_token, 1, "00:11:22:aa:bb:cc", "192.168.1.255", self.secret)
        self.gateway.shopping = SharedShopping(self.path, self.bot_token, self.secret)

    def handle(self, path, payload=None, auth="", method="POST"):
        handler = gateway.Handler.__new__(gateway.Handler)
        handler.gateway = self.gateway
        body = json.dumps(payload or {}).encode()
        handler.path = path
        handler.headers = {"Authorization": auth, "Content-Length": str(len(body))}
        handler.rfile = io.BytesIO(body)
        replies = []
        handler.reply = lambda status, result, content_type="application/json": replies.append((status, result))
        getattr(handler, "do_" + method)()
        return replies[0]

    def tma(self, account, age=0):
        fields = {"auth_date": str(int(time.time()) - age), "user": json.dumps({"id": account})}
        data = "\n".join(key + "=" + value for key, value in sorted(fields.items()))
        secret = hmac.new(b"WebAppData", self.bot_token.encode(), hashlib.sha256).digest()
        fields["hash"] = hmac.new(secret, data.encode(), hashlib.sha256).hexdigest()
        return "tma " + urlencode(fields)

    def account(self, account):
        status, response = self.handle("/shopping/api/session", auth=self.tma(account))
        self.assertEqual(status, 200)
        self.assertEqual(response["account"], str(account))
        return "Shopping " + response["session"]

    def mutate(self, auth, action, **payload):
        payload = {"op": identifier(), "action": action, **payload}
        return self.handle("/shopping/api/mutate", payload, auth)

    def state(self, auth):
        status, payload = self.handle("/shopping/api/state", auth=auth)
        self.assertEqual(status, 200)
        return payload["lists"]

    def test_two_accounts_replay_and_revoke(self):
        mac = self.account(1)
        phone = self.account(2)
        stranger = self.account(3)
        list_id, item_id = identifier(), identifier()
        self.assertEqual(self.mutate(mac, "create", list=list_id, title="На неделю")[0], 200)
        self.assertEqual(self.mutate(mac, "create", list=identifier(), title="В дорогу")[0], 200)
        self.assertEqual(len(self.state(mac)), 2)
        self.assertEqual(self.state(stranger), [])
        self.assertEqual(self.mutate(phone, "add", list=list_id, item=item_id, name="Молоко")[0], 404)

        operation = identifier()
        status, response = self.mutate(mac, "invite", list=list_id, op=operation)
        self.assertEqual(status, 200)
        invite = response["invite"]
        self.assertEqual(self.mutate(mac, "invite", list=list_id, op=operation), (status, response))
        self.assertNotIn(invite.encode(), self.path.read_bytes())
        join = identifier()
        self.assertEqual(self.mutate(phone, "join", invite=invite, op=join)[0], 200)
        self.assertEqual(self.mutate(phone, "join", invite=invite, op=join)[0], 200)
        self.assertEqual(self.mutate(stranger, "join", invite=invite)[0], 404)
        self.assertEqual(self.mutate(phone, "revoke", list=list_id, member="1")[0], 403)

        offline = identifier()
        add = {"list": list_id, "item": item_id, "name": "Молоко", "category": "Молочное", "quantity": "2 л", "op": offline}
        self.assertEqual(self.mutate(phone, "add", **add)[0], 200)
        self.assertEqual(self.mutate(phone, "add", **add)[0], 200)
        self.assertEqual(self.mutate(phone, "add", **{**add, "name": "Чай"})[0], 409)
        self.assertEqual(len(self.state(mac)[0]["items"]), 1)
        self.assertEqual(self.mutate(mac, "check", list=list_id, item=item_id, done=True)[0], 200)
        self.assertTrue(self.state(phone)[0]["items"][0]["done"])

        self.gateway.shopping = SharedShopping(self.path, self.bot_token, self.secret)
        self.assertEqual(self.state(phone)[0]["items"][0]["quantity"], "2 л")
        self.assertEqual(self.mutate(mac, "revoke", list=list_id, member="2")[0], 200)
        self.assertEqual(self.state(phone), [])
        self.assertEqual(self.mutate(phone, "check", list=list_id, item=item_id, done=False)[0], 404)

    def test_concurrent_changes_do_not_replace_other_fields(self):
        auth = self.account(9)
        list_id, item_id = identifier(), identifier()
        self.mutate(auth, "create", list=list_id, title="Дом")
        self.mutate(auth, "add", list=list_id, item=item_id, name="Чай")
        with ThreadPoolExecutor(max_workers=2) as workers:
            first = workers.submit(self.mutate, auth, "edit", list=list_id, item=item_id, quantity="2 уп.")
            second = workers.submit(self.mutate, auth, "check", list=list_id, item=item_id, done=True)
            self.assertEqual(first.result()[0], 200)
            self.assertEqual(second.result()[0], 200)
        item = self.state(auth)[0]["items"][0]
        self.assertTrue(item["done"])
        self.assertEqual(item["quantity"], "2 уп.")

    def test_offline_queue_reconnect_and_conflict(self):
        mac = self.account(10)
        phone = self.account(11)
        list_id = identifier()
        existing_id, new_id = identifier(), identifier()

        self.assertEqual(self.mutate(mac, "create", list=list_id, title="Покупки")[0], 200)
        invite = self.mutate(mac, "invite", list=list_id)[1]["invite"]
        self.assertEqual(self.mutate(phone, "join", invite=invite)[0], 200)
        self.assertEqual(self.mutate(mac, "add", list=list_id, item=existing_id, name="Хлеб")[0], 200)

        # Phone queues offline mutations while Mac deletes the existing item before reconnect.
        queued_check = {"op": identifier(), "action": "check", "list": list_id, "item": existing_id, "done": True}
        queued_edit = {"op": identifier(), "action": "edit", "list": list_id, "item": existing_id, "quantity": "2 шт."}
        queued_add_conflict = {"op": identifier(), "action": "add", "list": list_id, "item": new_id, "name": "Сыр"}
        queued_add_ok = {"op": identifier(), "action": "add", "list": list_id, "item": new_id, "name": "Яблоки"}

        self.assertEqual(self.mutate(mac, "remove", list=list_id, item=existing_id)[0], 200)

        # Reconnect replay: mutations targeting the removed item fail cleanly with 404.
        self.assertEqual(self.handle("/shopping/api/mutate", queued_check, phone), (404, {"ok": False, "error": "item_unavailable"}))
        self.assertEqual(self.handle("/shopping/api/mutate", queued_edit, phone), (404, {"ok": False, "error": "item_unavailable"}))

        # Valid queued addition succeeds and a conflicting add with a different op returns 409.
        self.assertEqual(self.handle("/shopping/api/mutate", queued_add_ok, phone)[0], 200)
        self.assertEqual(self.handle("/shopping/api/mutate", queued_add_conflict, phone), (409, {"ok": False, "error": "item_exists"}))

        # Replaying the accepted op after a gateway restart remains idempotent.
        self.gateway.shopping = SharedShopping(self.path, self.bot_token, self.secret)
        self.assertEqual(self.handle("/shopping/api/mutate", queued_add_ok, phone)[0], 200)
        items = self.state(mac)[0]["items"]
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0]["id"], new_id)
        self.assertEqual(items[0]["name"], "Яблоки")

    def test_shopping_cannot_access_mac_api(self):
        phone = self.account(2)
        self.assertEqual(self.handle("/api/getUpdates", auth=phone)[0], 401)
        self.assertEqual(self.handle("/mini/state", auth=self.tma(2))[0], 401)
        self.assertEqual(self.handle("/shopping/api/state", auth="Bearer " + self.secret)[0], 401)
        self.assertEqual(self.handle("/shopping/api/session", auth=self.tma(2, age=400))[0], 401)
        self.assertEqual(self.handle("/shopping/api/state", auth=phone[:-1] + ("1" if phone[-1] != "1" else "0"))[0], 401)

    def test_static_assets_and_private_chat_command(self):
        for asset in ("/shopping/", "/shopping/app.js", "/shopping/state.js", "/shopping/sw.js"):
            self.assertEqual(self.handle(asset, method="GET")[0], 200)
        update = {"message": {"date": 1000, "text": "/shared_shopping", "chat": {"id": 2, "type": "private"}, "from": {"id": 2}}}
        self.assertEqual(self.gateway.shopping_request(update, now=1000), 2)
        self.assertIsNone(self.gateway.accept(update, now=1000))
        self.assertIsNone(self.gateway.shopping_request(update, now=1061))
        update["message"]["chat"]["id"] = 1
        update["message"]["from"]["id"] = 1
        update["message"]["text"] = "/shopping"
        self.assertIsNone(self.gateway.shopping_request(update, now=1000))
        self.assertEqual(self.gateway.accept(update, now=1000)[0], "offline")
        update["message"]["text"] = "/shared_shopping"
        update["message"]["chat"]["type"] = "group"
        self.assertIsNone(self.gateway.shopping_request(update, now=1000))
