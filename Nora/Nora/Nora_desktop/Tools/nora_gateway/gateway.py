#!/usr/bin/env python3
"""One Telegram bot for Nora and a LAN Wake-on-LAN gateway."""
import argparse
import base64
from collections import deque
import hashlib
import hmac
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import socket
import sqlite3
import ssl
import subprocess
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from mini_auth import verify as verify_mini
from shared_shopping import SharedShopping, ShoppingError

MAX_JSON = 12 * 1024 * 1024
MAX_FILE = 20 * 1024 * 1024
MAX_DOCUMENT = 8 * 1024 * 1024
ALLOWED_METHODS = {"getMe", "getUpdates", "sendMessage", "sendChatAction", "setMyCommands", "answerCallbackQuery", "getFile", "sendDocument"}
MINI_COMMANDS = frozenset("status battery network apps play pause next previous volume mute unmute keepawake lock sleep restart shutdown cancel menu music mac tasks scenarios scenario notes shopping reminders alarms calendar playlists tracks playlist track seek todo timer remind note buy alarm event done timer_pause timer_resume shop_done shop_undo delete_note delete_reminder delete_alarm delete_event confirm_delete reminder_done reminder_view note_view event_view alarm_on alarm_off brief day yesterday wake help input_note input_buy input_remind input_alarm input_event input_todo input_timer".split())
PRIVATE_NETWORKS = tuple(ipaddress.ip_network(x) for x in ("127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))


SHOPPING_ASSETS = {
    "/shopping/": ("index.html", "text/html; charset=utf-8"),
    "/shopping/app.js": ("app.js", "application/javascript; charset=utf-8"),
    "/shopping/app.css": ("app.css", "text/css; charset=utf-8"),
    "/shopping/state.js": ("state.js", "application/javascript; charset=utf-8"),
    "/shopping/sw.js": ("sw.js", "application/javascript; charset=utf-8"),
}


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


OPENER = urllib.request.build_opener(NoRedirect())


def private_address(value):
    try:
        ip = ipaddress.IPv4Address(value)
        return any(ip in network for network in PRIVATE_NETWORKS)
    except ipaddress.AddressValueError:
        return False


def fresh(timestamp, now=None):
    if isinstance(timestamp, bool) or not isinstance(timestamp, (int, float)):
        return False
    age = (time.time() if now is None else now) - timestamp
    return -10 <= age <= 60


def magic_packet(mac):
    if not re.fullmatch(r"[0-9A-Fa-f]{2}([:-][0-9A-Fa-f]{2}){5}", mac):
        raise ValueError("Invalid MAC address")
    return b"\xff" * 6 + bytes.fromhex(mac.replace(":", "").replace("-", "")) * 16


def send_wake(packet, broadcast):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.sendto(packet, (broadcast, 9))


def valid_path(path):
    path = urllib.parse.unquote(path)
    parts = path.split("/")
    if not path or path.startswith("/") or any(p in ("", ".", "..") for p in parts):
        return None
    if not re.fullmatch(r"[A-Za-z0-9_./-]+", path):
        return None
    return path


def mini_command(value):
    if not isinstance(value, str) or not value or len(value) > 1024 or any(ord(c) < 32 and c not in "\n\t" for c in value):
        return False
    parts = value.strip().split(maxsplit=1)
    if not parts or not re.fullmatch(r"/[a-z_]+", parts[0]):
        return False
    name = parts[0][1:]
    if name not in MINI_COMMANDS and name not in {"menu_music", "menu_mac", "menu_tasks", "menu_scenarios", "menu_notes", "menu_shopping", "menu_reminders", "menu_alarms", "menu_calendar", "menu_playlists", "menu_todos", "menu_timers"}:
        return False
    argument = parts[1].strip() if len(parts) == 2 else ""
    if name == "volume":
        return argument.isascii() and argument.isdigit() and 0 <= int(argument) <= 100
    if name == "keepawake":
        return argument == "off" or (argument.isascii() and argument.isdigit() and 1 <= int(argument) <= 240)
    if name in {"wake", "sleep", "restart", "shutdown", "lock", "cancel", "play", "pause", "next", "previous", "mute", "unmute", "status", "battery", "network", "apps"}:
        return not argument
    return True


def mini_url(value):
    try:
        parts = urllib.parse.urlsplit(value)
        host = parts.hostname
        if (parts.scheme != "https" or not host or parts.username or parts.password or parts.query or parts.fragment
                or parts.path != "/app/" or host.lower() == "localhost" or host.lower().endswith(".local")):
            return None
        try:
            if not ipaddress.ip_address(host).is_global:
                return None
        except ValueError:
            if "." not in host or not re.fullmatch(r"[A-Za-z0-9.-]+", host):
                return None
        return value
    except ValueError:
        return None


def telegram(token, method, data):
    if method not in ALLOWED_METHODS - {"getUpdates", "sendDocument"} and method not in {"poll", "setChatMenuButton"}:
        raise ValueError("Unsupported method")
    name = "getUpdates" if method == "poll" else method
    url = "https://api.telegram.org/bot" + token + "/" + name
    request = urllib.request.Request(url, data=json.dumps(data).encode(), headers={"Content-Type": "application/json"})
    with OPENER.open(request, timeout=40) as response:
        return json.loads(response.read(MAX_JSON + 1))


def download_file(token, path):
    safe = valid_path(path)
    if safe is None:
        raise ValueError("Invalid file path")
    url = "https://api.telegram.org/file/bot" + token + "/" + safe
    with OPENER.open(url, timeout=40) as response:
        data = response.read(MAX_FILE + 1)
    if len(data) > MAX_FILE:
        raise ValueError("File is too large")
    return data


def upload_document(token, owner, payload):
    name = payload.get("filename", "")
    caption = payload.get("caption", "")
    encoded = payload.get("data", "")
    if (not isinstance(name, str) or not name or len(name.encode("utf-8")) > 240 or name in (".", "..")
            or any(ord(c) < 32 or c in '/\\"' for c in name)):
        raise ValueError("Invalid filename")
    if not isinstance(caption, str) or len(caption) > 1024 or not isinstance(encoded, str) or len(encoded) > (MAX_DOCUMENT * 4 // 3 + 8):
        raise ValueError("Invalid document")
    data = base64.b64decode(encoded, validate=True)
    if not data or len(data) > MAX_DOCUMENT:
        raise ValueError("Invalid document size")
    boundary = "nora-" + secrets.token_hex(16)
    body = bytearray()
    for key, value in (("chat_id", str(owner)), ("caption", caption)):
        body.extend(f'--{boundary}\r\nContent-Disposition: form-data; name="{key}"\r\n\r\n{value}\r\n'.encode())
    body.extend(f'--{boundary}\r\nContent-Disposition: form-data; name="document"; filename="{name}"\r\nContent-Type: application/octet-stream\r\n\r\n'.encode())
    body.extend(data)
    body.extend(f"\r\n--{boundary}--\r\n".encode())
    req = urllib.request.Request("https://api.telegram.org/bot" + token + "/sendDocument", data=body,
                                 headers={"Content-Type": "multipart/form-data; boundary=" + boundary})
    with OPENER.open(req, timeout=40) as response:
        return json.loads(response.read(MAX_JSON + 1))


class Gateway:
    def __init__(self, token, owner, mac, broadcast, app_secret):
        self.token, self.owner, self.secret = token, owner, app_secret
        self.packet, self.broadcast = magic_packet(mac), str(ipaddress.IPv4Address(broadcast))
        self.lock = threading.Lock()
        self.queue = deque(maxlen=128)
        self.last_desktop = 0.0
        self.last_wake = None
        self.offset = 0
        self.generation = str(uuid.uuid4())
        self.sequence = 0
        self.state = None
        self.state_at = 0.0
        self.replies = deque(maxlen=20)
        self.callbacks = {}
        self.requests = {}
        self.app_url = None
        self.shopping = None

    def authorized(self, header):
        return isinstance(header, str) and hmac.compare_digest(header.encode("utf-8"), ("Bearer " + self.secret).encode("utf-8"))

    def owner_update(self, update):
        message = update.get("message")
        callback = update.get("callback_query")
        if isinstance(message, dict):
            chat, sender = message.get("chat", {}), message.get("from", {})
        elif isinstance(callback, dict):
            chat = callback.get("message", {}).get("chat", {})
            sender = callback.get("from", {})
        else:
            return False
        return chat.get("type") == "private" and chat.get("id") == self.owner and sender.get("id") == self.owner

    def accept(self, update, now=None):
        now = time.time() if now is None else now
        if not self.owner_update(update):
            return None
        message = update.get("message", {})
        callback = update.get("callback_query", {})
        text = message.get("text", "")
        if isinstance(text, str) and text.strip().split("@", 1)[0].lower() == "/app":
            return ("app" if fresh(message.get("date"), now) else "stale", None)
        is_wake = isinstance(text, str) and text.strip().split("@", 1)[0].lower() == "/wake"
        if callback.get("data") == "nora:gateway:wake":
            # Telegram has no callback timestamp. Reject buttons on messages older than a minute.
            if not fresh(callback.get("message", {}).get("date"), now):
                return ("callback_expired", callback.get("id"))
            is_wake = True
        if is_wake:
            if message and not fresh(message.get("date"), now):
                return ("stale", None)
            with self.lock:
                if self.last_wake is not None and now - self.last_wake < 30:
                    return ("cooldown", callback.get("id"))
                self.last_wake = now
            return ("wake", callback.get("id"))
        stamp = message.get("date") if message else callback.get("message", {}).get("date")
        # Callback message age is not the click time. Use arrival time after a clean poll.
        if message and not fresh(stamp, now):
            return ("stale", None)
        with self.lock:
            online = now - self.last_desktop <= 30
            if online:
                self.sequence += 1
                item = dict(update)
                item["update_id"] = self.sequence
                self.queue.append((now, item))
        return ("queued" if online else "offline", callback.get("id"))

    def shopping_request(self, update, now=None):
        if self.shopping is None:
            return None
        message = update.get("message") or {}
        chat, user = message.get("chat", {}), message.get("from", {})
        identity = user.get("id")
        command = str(message.get("text", "")).strip().lower()
        shared = command == "/shared_shopping" or (command == "/shopping" and identity != self.owner)
        if (shared and chat.get("type") == "private"
                and type(identity) is int and identity > 0 and chat.get("id") == identity
                and fresh(message.get("date"), time.time() if now is None else now)):
            return identity
        return None

    def open_shopping(self, identity):
        payload = {"chat_id": identity, "text": "Совместные покупки"}
        if self.app_url:
            address = urllib.parse.urlsplit(self.app_url)
            url = urllib.parse.urlunsplit((address.scheme, address.netloc, "/shopping/", "", ""))
            payload["reply_markup"] = {"inline_keyboard": [[{"text": "Открыть покупки", "web_app": {"url": url}}]]}
        else:
            payload["text"] = "Для совместных покупок нужен публичный адрес Telegram Mini App."
        telegram(self.token, "sendMessage", payload)

    def updates(self, offset, now=None, generation=None, state=None):
        now = time.time() if now is None else now
        with self.lock:
            self.last_desktop = now
            if state is not None:
                self.state = state
                self.state_at = now
            if generation is not None and generation != self.generation:
                offset = 0
            self.queue = deque(((stamp, item) for stamp, item in self.queue
                                if now - stamp <= 60 and item.get("update_id", -1) >= offset), maxlen=128)
            return [item for _, item in self.queue]

    def record_reply(self, payload, result, now=None):
        now = time.time() if now is None else now
        if not isinstance(result, dict) or not result.get("ok") or not isinstance(result.get("result"), dict):
            return
        sent = result["result"]
        if type(sent.get("message_id")) is not int:
            return
        markup = payload.get("reply_markup")
        rows = markup.get("inline_keyboard", []) if isinstance(markup, dict) else []
        safe_rows = []
        issued = {}
        if isinstance(rows, list):
            for row in rows[:20]:
                buttons = []
                if not isinstance(row, list):
                    continue
                for button in row[:8]:
                    if not isinstance(button, dict) or not isinstance(button.get("text"), str):
                        continue
                    callback = button.get("callback_data")
                    url = button.get("url")
                    if isinstance(callback, str) and 0 < len(callback.encode("utf-8")) <= 64:
                        buttons.append({"text": button["text"][:100], "callback": callback})
                        issued[callback] = {"expires": now + 600, "message_id": sent["message_id"]}
                    elif isinstance(url, str):
                        try:
                            parts = urllib.parse.urlsplit(url)
                        except ValueError:
                            continue
                        if parts.scheme == "https" and parts.hostname and not parts.username and not parts.password:
                            buttons.append({"text": button["text"][:100], "url": url})
                if buttons:
                    safe_rows.append(buttons)
        with self.lock:
            self.callbacks = {key: data for key, data in self.callbacks.items() if data["expires"] > now}
            self.callbacks.update(issued)
            while len(self.callbacks) > 256:
                self.callbacks.pop(next(iter(self.callbacks)))
            self.replies.append((now, {"id": sent["message_id"], "text": str(payload.get("text", ""))[:4000], "buttons": safe_rows}))
            visible_ids = {reply["id"] for _, reply in self.replies}
            self.callbacks = {key: item for key, item in self.callbacks.items() if item["message_id"] in visible_ids}

    def mini_state(self, now=None):
        now = time.time() if now is None else now
        with self.lock:
            online = now - self.last_desktop <= 30
            self.replies = deque(((stamp, reply) for stamp, reply in self.replies if now - stamp <= 300), maxlen=20)
            return {"ok": True, "online": online, "last_seen": self.last_desktop or None,
                    "state": self.state if online and now - self.state_at <= 30 else None,
                    "replies": [reply for _, reply in self.replies]}

    def mini_action(self, payload, now=None):
        now = time.time() if now is None else now
        if not isinstance(payload, dict) or set(payload) not in ({"request_id", "command"}, {"request_id", "callback"}):
            return {"ok": False, "error": "invalid_action"}
        try:
            request_id = str(uuid.UUID(payload["request_id"]))
        except (KeyError, ValueError, TypeError, AttributeError):
            return {"ok": False, "error": "invalid_request_id"}
        command, callback = payload.get("command"), payload.get("callback")
        if "command" in payload and not mini_command(command):
            return {"ok": False, "error": "invalid_command"}
        if "callback" in payload and (not isinstance(callback, str) or not 0 < len(callback.encode("utf-8")) <= 64):
            return {"ok": False, "error": "invalid_callback"}
        with self.lock:
            self.requests = {key: stamp for key, stamp in self.requests.items() if now - stamp <= 300}
            self.callbacks = {key: item for key, item in self.callbacks.items() if item["expires"] > now}
            if request_id in self.requests:
                return {"ok": False, "error": "duplicate_request"}
            if callback is not None and callback not in self.callbacks:
                return {"ok": False, "error": "expired_button"}
            wake = command == "/wake" or callback == "nora:gateway:wake"
            if not wake and now - self.last_desktop > 30:
                return {"ok": False, "error": "offline"}
            if len(self.requests) >= 256:
                return {"ok": False, "error": "too_many_requests"}
            if wake and self.last_wake is not None and now - self.last_wake < 30:
                return {"ok": False, "error": "cooldown"}
            self.requests[request_id] = now
            if callback is not None:
                button = self.callbacks.pop(callback)
            if wake:
                self.last_wake = now
            else:
                self.sequence += 1
                chat = {"id": self.owner, "type": "private"}
                sender = {"id": self.owner}
                if command is not None:
                    item = {"update_id": self.sequence, "message": {"date": int(now), "chat": chat, "from": sender, "text": command}}
                else:
                    item = {"update_id": self.sequence, "callback_query": {"id": "mini-" + request_id, "from": sender, "data": callback,
                            "message": {"message_id": button["message_id"], "date": int(now), "chat": chat}}}
                self.queue.append((now, item))
        if wake:
            try:
                send_wake(self.packet, self.broadcast)
            except OSError:
                return {"ok": False, "error": "wake_failed"}
            return {"ok": True, "status": "wake_packet_sent", "confirmed": False}
        return {"ok": True, "status": "queued"}

    def poll(self):
        while True:
            try:
                # On every reconnect discard queued actions, including old callback clicks.
                batch = telegram(self.token, "poll", {"offset": -1, "timeout": 0, "allowed_updates": ["message", "callback_query"]})
                if not batch.get("ok"):
                    raise RuntimeError("Telegram poll failed")
                for update in batch.get("result", []):
                    self.offset = max(self.offset, update.get("update_id", -1) + 1)
                while True:
                    response = telegram(self.token, "poll", {"offset": self.offset, "timeout": 25, "allowed_updates": ["message", "callback_query"]})
                    if not response.get("ok"):
                        raise RuntimeError("Telegram poll failed")
                    for update in response.get("result", []):
                        self.offset = max(self.offset, update.get("update_id", -1) + 1)
                        shopper = self.shopping_request(update)
                        if shopper is not None:
                            self.open_shopping(shopper)
                            continue
                        result = self.accept(update)
                        if result is None:
                            continue
                        kind, callback_id = result
                        if callback_id and kind != "queued":
                            telegram(self.token, "answerCallbackQuery", {"callback_query_id": callback_id})
                        if kind == "wake":
                            try:
                                send_wake(self.packet, self.broadcast)
                                text = "Пакет Wake-on-LAN отправлен. Пробуждение Mac не подтверждено."
                            except OSError:
                                text = "Не удалось отправить пакет Wake-on-LAN."
                            telegram(self.token, "sendMessage", {"chat_id": self.owner, "text": text})
                        elif kind == "app":
                            payload = {"chat_id": self.owner, "text": "Откройте Nora Mini App." if self.app_url else "Mini App ещё не настроен. Нужен доверенный публичный HTTPS-адрес."}
                            if self.app_url:
                                payload["reply_markup"] = {"inline_keyboard": [[{"text": "Открыть Nora", "web_app": {"url": self.app_url}}]]}
                            telegram(self.token, "sendMessage", payload)
                        elif kind in ("offline", "stale", "cooldown", "callback_expired"):
                            text = {"offline": "Mac недоступен. Отправьте /wake или нажмите кнопку.",
                                    "stale": "Сообщение устарело. Отправьте его снова.",
                                    "cooldown": "Пакет уже отправлен. Подождите 30 секунд.",
                                    "callback_expired": "Кнопка устарела. Подтвердите пробуждение ещё раз."}[kind]
                            payload = {"chat_id": self.owner, "text": text}
                            if kind in ("offline", "callback_expired"):
                                title = "Подтвердить пробуждение" if kind == "callback_expired" else "Разбудить Mac"
                                payload["reply_markup"] = {"inline_keyboard": [[{"text": title, "callback_data": "nora:gateway:wake"}]]}
                            telegram(self.token, "sendMessage", payload)
            except (OSError, ValueError, TypeError, KeyError, RuntimeError, urllib.error.URLError):
                print("Telegram connection unavailable; retrying.", flush=True)
                time.sleep(5)


class Handler(BaseHTTPRequestHandler):
    gateway = None

    def log_message(self, fmt, *args):
        return

    def reply(self, status, payload, content_type="application/json"):
        data = json.dumps(payload, ensure_ascii=False).encode() if content_type == "application/json" else payload
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'self' https://telegram.org; style-src 'self'; font-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; form-action 'none'")
        self.end_headers()
        self.wfile.write(data)

    def authenticated(self):
        if not self.gateway.authorized(self.headers.get("Authorization")):
            self.reply(401, {"ok": False, "description": "Unauthorized"})
            return False
        return True

    def do_GET(self):
        path = urllib.parse.urlsplit(self.path).path
        assets = {"/app/": ("index.html", "text/html; charset=utf-8"),
                  "/app/index.html": ("index.html", "text/html; charset=utf-8"),
                  "/app/app.js": ("app.js", "application/javascript; charset=utf-8"),
                  "/app/app.css": ("app.css", "text/css; charset=utf-8"),
                  "/app/assets/Inter-Regular.otf": ("assets/Inter-Regular.otf", "font/otf"),
                  "/app/assets/Inter-SemiBold.otf": ("assets/Inter-SemiBold.otf", "font/otf"),
                  "/app/assets/Inter-OFL.txt": ("assets/Inter-OFL.txt", "text/plain; charset=utf-8"),
                  "/app/assets/OFL.txt": ("assets/OFL.txt", "text/plain; charset=utf-8")}
        if path in assets:
            name, content_type = assets[path]
            try:
                data = (Path(__file__).resolve().parent / "miniapp" / name).read_bytes()
                if len(data) > 5 * 1024 * 1024:
                    raise ValueError("Asset too large")
                self.reply(200, data, content_type)
            except (OSError, ValueError):
                self.reply(404, {"ok": False, "description": "Asset unavailable"})
            return
        if path in SHOPPING_ASSETS and self.gateway.shopping is not None:
            name, content_type = SHOPPING_ASSETS[path]
            try:
                data = (Path(__file__).resolve().parent / "shopping" / name).read_bytes()
                self.reply(200, data, content_type)
            except OSError:
                self.reply(404, {"ok": False, "error": "asset_unavailable"})
            return
        if not self.authenticated():
            return
        if not path.startswith("/file/"):
            self.reply(404, {"ok": False, "description": "Not found"})
            return
        try:
            data = download_file(self.gateway.token, path[len("/file/"):])
            self.reply(200, data, "application/octet-stream")
        except (OSError, ValueError, urllib.error.URLError):
            self.reply(502, {"ok": False, "description": "File unavailable"})

    def shopping_api(self, path):
        service = self.gateway.shopping
        if service is None:
            self.reply(404, {"ok": False, "error": "shopping_unavailable"})
            return
        header = self.headers.get("Authorization")
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 <= size <= 16384:
                raise ValueError("Invalid length")
            payload = json.loads(self.rfile.read(size) or b"{}")
            if not isinstance(payload, dict):
                raise ValueError("Expected an object")
            if path == "/shopping/api/session":
                result = service.session(header)
            else:
                identity = service.authenticate(header)
                result = service.snapshot(identity) if path == "/shopping/api/state" else service.apply(identity, payload)
            self.reply(200, {"ok": True, **result})
        except ShoppingError as error:
            self.reply(error.status, {"ok": False, "error": error.code})
        except (ValueError, OSError, UnicodeError, RecursionError):
            self.reply(400, {"ok": False, "error": "invalid_request"})
        except sqlite3.Error:
            self.reply(503, {"ok": False, "error": "shopping_unavailable"})

    def do_POST(self):
        path = urllib.parse.urlsplit(self.path).path
        if path in ("/shopping/api/session", "/shopping/api/state", "/shopping/api/mutate"):
            self.shopping_api(path)
            return
        if path in ("/mini/state", "/mini/action"):
            if not verify_mini(self.headers.get("Authorization"), self.gateway.token, self.gateway.owner):
                self.reply(401, {"ok": False, "error": "unauthorized"})
                return
            try:
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 <= size <= 16384:
                    raise ValueError("Invalid length")
                payload = json.loads(self.rfile.read(size) or b"{}")
                result = self.gateway.mini_state() if path == "/mini/state" else self.gateway.mini_action(payload)
                self.reply(200, result)
            except (OSError, ValueError, TypeError, json.JSONDecodeError):
                self.reply(400, {"ok": False, "error": "invalid_request"})
            return
        if not self.authenticated():
            return
        method = path[len("/api/"):] if path.startswith("/api/") else ""
        if method not in ALLOWED_METHODS:
            self.reply(404, {"ok": False, "description": "Unsupported method"})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if size < 0 or size > MAX_JSON:
                raise ValueError("Invalid length")
            payload = json.loads(self.rfile.read(size) or b"{}")
            if not isinstance(payload, dict):
                raise ValueError("Invalid request")
            if method == "getUpdates":
                offset = payload.get("offset", 0)
                if isinstance(offset, bool) or not isinstance(offset, int) or offset < 0:
                    raise ValueError("Invalid offset")
                state = payload.get("state")
                if state is not None and (not isinstance(state, dict) or len(json.dumps(state).encode("utf-8")) > 1024 * 1024):
                    raise ValueError("Invalid state")
                generation = payload.get("gateway_session", "")
                if not isinstance(generation, str) or len(generation) > 64:
                    raise ValueError("Invalid session")
                result = {"ok": True, "result": self.gateway.updates(offset, generation=generation, state=state),
                          "gateway_session": self.gateway.generation}
            elif method == "answerCallbackQuery" and str(payload.get("callback_query_id", "")).startswith("mini-"):
                result = {"ok": True, "result": True}
            elif method in ("sendMessage", "sendChatAction", "sendDocument"):
                if type(payload.get("chat_id")) is not int or payload.get("chat_id") != self.gateway.owner:
                    self.reply(403, {"ok": False, "description": "Forbidden recipient"})
                    return
                result = (upload_document(self.gateway.token, self.gateway.owner, payload) if method == "sendDocument"
                          else telegram(self.gateway.token, method, payload))
            else:
                result = telegram(self.gateway.token, method, payload)
            if method == "sendMessage":
                self.gateway.record_reply(payload, result)
            self.reply(200, result)
        except (OSError, ValueError, TypeError, json.JSONDecodeError, urllib.error.URLError):
            self.reply(502, {"ok": False, "description": "Request failed"})


def initialize(directory, host):
    if not private_address(host):
        raise ValueError("Host must be loopback or RFC1918 IPv4")
    folder = Path(directory)
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    key, cert, secret = folder / "gateway-key.pem", folder / "gateway-cert.pem", folder / "app-secret.txt"
    if any(path.exists() for path in (key, cert, secret)):
        raise ValueError("Output files already exist")
    previous_umask = os.umask(0o077)
    try:
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:3072", "-sha256", "-nodes", "-days", "3650",
                        "-keyout", str(key), "-out", str(cert), "-subj", "/CN=Nora Gateway",
                        "-addext", "subjectAltName=IP:" + host], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    finally:
        os.umask(previous_umask)
    os.chmod(key, 0o600)
    app_secret = secrets.token_urlsafe(48)
    fd = os.open(secret, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as handle:
        handle.write(app_secret + "\n")
    der = ssl.PEM_cert_to_DER_cert(cert.read_text())
    print("SHA-256 certificate pin:", hashlib.sha256(der).hexdigest())
    print("Certificate:", cert)
    print("App secret file:", secret)
    print("Copy the certificate pin and app secret to Nora over a trusted channel.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--init", metavar="DIRECTORY")
    parser.add_argument("--identify", action="store_true")
    parser.add_argument("--host", default=os.environ.get("NORA_GATEWAY_BIND", "127.0.0.1"))
    args = parser.parse_args()
    if args.identify:
        token = os.environ.get("NORA_GATEWAY_BOT_TOKEN", "").strip()
        if not re.fullmatch(r"\d{5,12}:[A-Za-z0-9_-]{30,}", token):
            raise ValueError("Invalid token")
        print("Send /start to your bot in a private chat.", flush=True)
        result = telegram(token, "poll", {"timeout": 25, "allowed_updates": ["message"]})
        for update in result.get("result", []):
            msg = update.get("message", {})
            chat, sender = msg.get("chat", {}), msg.get("from", {})
            if (msg.get("text") == "/start" and chat.get("type") == "private"
                    and isinstance(chat.get("id"), int) and chat.get("id") == sender.get("id")):
                print("Private user ID:", chat["id"])
        return
    if args.init:
        initialize(args.init, args.host)
        return
    if not private_address(args.host):
        raise ValueError("Bind address must be loopback or RFC1918 IPv4")
    token = os.environ.get("NORA_GATEWAY_BOT_TOKEN", "").strip()
    secret = os.environ.get("NORA_GATEWAY_APP_SECRET", "")
    owner = int(os.environ.get("NORA_GATEWAY_OWNER_ID", "0"))
    port = int(os.environ.get("NORA_GATEWAY_PORT", "8765"))
    cert, key = os.environ.get("NORA_GATEWAY_CERT", ""), os.environ.get("NORA_GATEWAY_KEY", "")
    if not re.fullmatch(r"\d{5,12}:[A-Za-z0-9_-]{30,}", token) or owner <= 0 or not re.fullmatch(r"[A-Za-z0-9_-]{32,}", secret) or not 1 <= port <= 65535 or not cert or not key:
        raise ValueError("Invalid gateway configuration")
    gateway = Gateway(token, owner, os.environ.get("NORA_GATEWAY_MAC", ""), os.environ.get("NORA_GATEWAY_BROADCAST", "255.255.255.255"), secret)
    shopping_database = os.environ.get("NORA_SHOPPING_DB", "")
    if shopping_database:
        previous_umask = os.umask(0o077)
        try:
            gateway.shopping = SharedShopping(shopping_database, token, secret)
        finally:
            os.umask(previous_umask)
    Handler.gateway = gateway
    server = ThreadingHTTPServer((args.host, port), Handler)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.load_cert_chain(cert, key)
    server.socket = tls.wrap_socket(server.socket, server_side=True)
    public_url = os.environ.get("NORA_MINI_APP_URL", "")
    if public_url:
        validated_url = mini_url(public_url)
        if validated_url is None:
            raise ValueError("Invalid Mini App URL")
        gateway.app_url = validated_url
        def register_menu():
            try:
                telegram(token, "setChatMenuButton", {"chat_id": owner, "menu_button": {"type": "web_app", "text": "Nora", "web_app": {"url": validated_url}}})
            except (OSError, ValueError, urllib.error.URLError):
                print("Mini App menu registration failed.", flush=True)
        threading.Thread(target=register_menu, daemon=True).start()
    threading.Thread(target=gateway.poll, daemon=True).start()
    print("Nora gateway is running.", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, sqlite3.Error, subprocess.SubprocessError):
        raise SystemExit("Gateway setup failed. Check configuration, certificate and network.") from None
