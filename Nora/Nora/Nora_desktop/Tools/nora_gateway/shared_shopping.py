"""Account-scoped shopping lists and replay-safe edits."""
from contextlib import closing
import hashlib
import hmac
import json
import re
import sqlite3
import time
import uuid

from mini_auth import user_id


class ShoppingError(Exception):
    def __init__(self, status, code):
        super().__init__(code)
        self.status = status
        self.code = code


def identifier(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9a-f-]{36}", value):
        raise ShoppingError(400, "invalid_id")
    try:
        return str(uuid.UUID(value))
    except ValueError:
        raise ShoppingError(400, "invalid_id") from None


def text(value, limit, blank=False):
    if not isinstance(value, str):
        raise ShoppingError(400, "invalid_text")
    value = " ".join(value.split())
    if len(value) > limit or (not value and not blank):
        raise ShoppingError(400, "invalid_text")
    return value


class SharedShopping:
    def __init__(self, database, bot_token, secret):
        self.database = database
        self.bot_token = bot_token
        self.secret = secret.encode()
        with closing(self.connect()) as db:
            db.executescript("""
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS lists (
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, owner INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS members (
                    list_id TEXT REFERENCES lists(id) ON DELETE CASCADE,
                    user_id INTEGER NOT NULL, PRIMARY KEY (list_id, user_id)
                );
                CREATE TABLE IF NOT EXISTS items (
                    list_id TEXT REFERENCES lists(id) ON DELETE CASCADE,
                    id TEXT NOT NULL, name TEXT NOT NULL, quantity TEXT NOT NULL,
                    category TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0,
                    PRIMARY KEY (list_id, id)
                );
                CREATE TABLE IF NOT EXISTS invites (
                    digest TEXT PRIMARY KEY, list_id TEXT REFERENCES lists(id) ON DELETE CASCADE,
                    expires INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS receipts (
                    user_id INTEGER, id TEXT, fingerprint TEXT NOT NULL, result TEXT NOT NULL,
                    PRIMARY KEY (user_id, id)
                );
            """)

    def connect(self):
        db = sqlite3.connect(self.database, timeout=10)
        db.execute("PRAGMA foreign_keys=ON")
        db.row_factory = sqlite3.Row
        return db

    def sign(self, value):
        return hmac.new(self.secret, value.encode(), hashlib.sha256).hexdigest()

    def session(self, header):
        identity = user_id(header, self.bot_token)
        if identity is None:
            raise ShoppingError(401, "sign_in_required")
        expires = int(time.time()) + 7 * 86400
        payload = f"{identity}.{expires}"
        return {"account": str(identity), "session": payload + "." + self.sign("shopping-session:" + payload)}

    def authenticate(self, header):
        match = re.fullmatch(r"Shopping ([1-9][0-9]{0,18})\.([0-9]{1,12})\.([0-9a-f]{64})", header or "")
        if match:
            identity, expires, signature = match.groups()
            expected = self.sign(f"shopping-session:{identity}.{expires}")
            if int(expires) > time.time() and hmac.compare_digest(signature, expected):
                return int(identity)
        raise ShoppingError(401, "sign_in_required")

    def snapshot(self, identity):
        with closing(self.connect()) as db, db:
            db.execute("BEGIN")
            lists = []
            for row in db.execute("""
                SELECT lists.* FROM lists JOIN members ON members.list_id = lists.id
                WHERE members.user_id = ? ORDER BY lists.rowid
            """, (identity,)):
                list_id = row["id"]
                owner = row["owner"] == identity
                items = [dict(item, done=bool(item["done"])) for item in db.execute("""
                    SELECT id, name, quantity, category, done FROM items WHERE list_id=? ORDER BY rowid
                """, (list_id,))]
                members = [str(member[0]) for member in db.execute(
                    "SELECT user_id FROM members WHERE list_id=? AND user_id<>? ORDER BY user_id",
                    (list_id, identity)
                )] if owner else []
                lists.append({"id": list_id, "title": row["title"], "owner": owner, "members": members, "items": items})
            return {"lists": lists}

    def apply(self, identity, payload):
        operation = identifier(payload.get("op"))
        action = payload.get("action")
        fingerprint = hashlib.sha256(json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            receipt = db.execute("SELECT fingerprint, result FROM receipts WHERE user_id=? AND id=?",
                                 (identity, operation)).fetchone()
            if receipt:
                if receipt["fingerprint"] != fingerprint:
                    raise ShoppingError(409, "operation_reused")
                result = json.loads(receipt["result"])
                if action == "invite":
                    self.list_access(db, identity, identifier(payload.get("list")), owner=True)
                    return {"invite": self.invite_code(identity, operation)}
                return result

            result = self.mutate(db, identity, payload, operation, action)
            stored = {} if action == "invite" else result
            db.execute("INSERT INTO receipts VALUES (?, ?, ?, ?)", (identity, operation, fingerprint, json.dumps(stored)))
            return result

    def invite_code(self, identity, operation):
        return self.sign(f"shopping-invite:{identity}:{operation}")

    @staticmethod
    def list_access(db, identity, list_id, owner=False):
        row = db.execute("""
            SELECT lists.owner FROM lists JOIN members ON members.list_id=lists.id
            WHERE lists.id=? AND members.user_id=?
        """, (list_id, identity)).fetchone()
        if row is None:
            raise ShoppingError(404, "list_unavailable")
        if owner and row["owner"] != identity:
            raise ShoppingError(403, "owner_required")

    def mutate(self, db, identity, payload, operation, action):
        if action == "join":
            code = payload.get("invite")
            if not isinstance(code, str) or not re.fullmatch(r"[0-9a-f]{64}", code):
                raise ShoppingError(404, "invite_unavailable")
            digest = hashlib.sha256(code.encode()).hexdigest()
            invite = db.execute("SELECT list_id FROM invites WHERE digest=? AND expires>?",
                                (digest, int(time.time()))).fetchone()
            if invite is None:
                raise ShoppingError(404, "invite_unavailable")
            db.execute("INSERT OR IGNORE INTO members VALUES (?, ?)", (invite["list_id"], identity))
            db.execute("DELETE FROM invites WHERE digest=?", (digest,))
            return {"id": invite["list_id"]}

        list_id = identifier(payload.get("list"))
        if action == "create":
            if db.execute("SELECT 1 FROM lists WHERE id=?", (list_id,)).fetchone():
                raise ShoppingError(409, "list_exists")
            db.execute("INSERT INTO lists VALUES (?, ?, ?)", (list_id, text(payload.get("title"), 80), identity))
            db.execute("INSERT INTO members VALUES (?, ?)", (list_id, identity))
            return {"id": list_id}

        self.list_access(db, identity, list_id, owner=action in ("invite", "revoke", "rename", "delete_list"))
        if action == "invite":
            code = self.invite_code(identity, operation)
            digest = hashlib.sha256(code.encode()).hexdigest()
            now = int(time.time())
            db.execute("DELETE FROM invites WHERE expires <= ?", (now,))
            db.execute("INSERT INTO invites VALUES (?, ?, ?)", (digest, list_id, now + 7 * 86400))
            return {"invite": code}
        if action == "revoke":
            member = payload.get("member")
            if not isinstance(member, str) or not re.fullmatch(r"[1-9][0-9]{0,18}", member):
                raise ShoppingError(400, "invalid_member")
            if int(member) == identity or int(member) >= 2**63:
                raise ShoppingError(400, "invalid_member")
            db.execute("DELETE FROM members WHERE list_id=? AND user_id=?", (list_id, int(member)))
            return {}
        if action == "rename":
            db.execute("UPDATE lists SET title=? WHERE id=?", (text(payload.get("title"), 80), list_id))
            return {}
        if action == "delete_list":
            db.execute("DELETE FROM lists WHERE id=?", (list_id,))
            return {}

        item_id = identifier(payload.get("item"))
        if action == "add":
            if db.execute("SELECT 1 FROM items WHERE list_id=? AND id=?", (list_id, item_id)).fetchone():
                raise ShoppingError(409, "item_exists")
            name = text(payload.get("name"), 120)
            quantity = text(payload.get("quantity", ""), 40, blank=True)
            category = text(payload.get("category", ""), 60, blank=True)
            db.execute("INSERT INTO items VALUES (?, ?, ?, ?, ?, 0)", (list_id, item_id, name, quantity, category))
        elif action == "edit":
            changes = {field: text(payload[field], limit, blank=field != "name")
                       for field, limit in (("name", 120), ("quantity", 40), ("category", 60))
                       if field in payload}
            if not changes:
                raise ShoppingError(400, "invalid_change")
            columns = ", ".join(field + "=?" for field in changes)
            cursor = db.execute(f"UPDATE items SET {columns} WHERE list_id=? AND id=?",
                                (*changes.values(), list_id, item_id))
            if cursor.rowcount != 1:
                raise ShoppingError(404, "item_unavailable")
        elif action == "check":
            if type(payload.get("done")) is not bool:
                raise ShoppingError(400, "invalid_change")
            cursor = db.execute("UPDATE items SET done=? WHERE list_id=? AND id=?",
                                (int(payload["done"]), list_id, item_id))
            if cursor.rowcount != 1:
                raise ShoppingError(404, "item_unavailable")
        elif action == "remove":
            db.execute("DELETE FROM items WHERE list_id=? AND id=?", (list_id, item_id))
        else:
            raise ShoppingError(400, "unknown_action")
        return {}
