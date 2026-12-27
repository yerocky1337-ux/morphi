#!/usr/bin/env python3
"""Telegram-бот удалённого управления Mac.

Работает на всегда включённом устройстве в локальной сети Mac: принимает
команды через long polling, будит Mac по Wake-on-LAN и выполняет остальное
по SSH. Секреты — в .env, поведение — в config.yaml.
"""
from __future__ import annotations

import json
import logging
import os
import re
import secrets
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from logging.handlers import RotatingFileHandler
from typing import Callable, Dict, Optional, Tuple

import maclink
import settings as settings_module

log = logging.getLogger("nora.relay")

# Совместимость со старыми тестами и импортами.
magic_packet = maclink.magic_packet
send_wake = maclink.send_wake

COMMAND_ALIASES = {
    "разбудить": "wake", "статус": "status", "скриншот": "screenshot",
    "сон": "sleep", "блокировка": "lock", "заблокировать": "lock",
    "выключить": "ask:shutdown", "перезагрузить": "ask:restart",
    "помощь": "help", "меню": "menu", "настройки": "config", "start": "menu",
}

ACTION_LABELS = {"shutdown": "выключение", "restart": "перезагрузка"}


@dataclass
class Reply:
    text: str = ""
    markup: Optional[dict] = None
    photo: Optional[bytes] = None


def request(token: str, method: str, data: dict):
    url = "https://api.telegram.org/bot" + token + "/" + method
    body = json.dumps(data).encode("utf-8")
    req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=40) as response:
        result = json.load(response)
    if not result.get("ok"):
        raise RuntimeError("Telegram rejected the request")
    return result.get("result")


def send_photo(token: str, chat_id: int, photo: bytes, caption: str = "") -> None:
    boundary = "----nora" + secrets.token_hex(8)
    parts = []

    def field(name: str, value: str) -> None:
        parts.append(f"--{boundary}\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{value}\r\n".encode())

    field("chat_id", str(chat_id))
    field("caption", caption[:1024])
    parts.append(f"--{boundary}\r\nContent-Disposition: form-data; name=\"photo\"; "
                 f"filename=\"screen.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".encode())
    parts.append(photo)
    parts.append(b"\r\n")
    parts.append(f"--{boundary}--\r\n".encode())
    body = b"".join(parts)
    url = "https://api.telegram.org/bot" + token + "/sendPhoto"
    req = urllib.request.Request(url, data=body,
                                 headers={"Content-Type": f"multipart/form-data; boundary={boundary}"})
    with urllib.request.urlopen(req, timeout=60) as response:
        result = json.load(response)
    if not result.get("ok"):
        raise RuntimeError("Telegram rejected the photo")


def authorized(message: dict, allowed_id: int) -> bool:
    chat = message.get("chat", {})
    sender = message.get("from", {})
    return chat.get("type") == "private" and chat.get("id") == allowed_id and sender.get("id") == allowed_id


def fresh(message: dict, now: Optional[float] = None) -> bool:
    stamp = message.get("date")
    if not isinstance(stamp, (int, float)) or isinstance(stamp, bool):
        return False
    age = (time.time() if now is None else now) - stamp
    return -10 <= age <= 60


def command_for(message: dict) -> Tuple[str, str]:
    text = message.get("text", "")
    if not isinstance(text, str):
        return "", ""
    words = text.strip().split()
    if not words:
        return "", ""
    command = words[0].split("@", 1)[0].lower()
    if command == "/start" and len(words) == 2 and words[1].lower() == "wake":
        command = "/wake"
    if not command.startswith("/"):
        return COMMAND_ALIASES.get(command, ""), ""
    command = command[1:]
    if command in COMMAND_ALIASES:
        command = COMMAND_ALIASES[command]
    argument = words[1] if len(words) > 1 else ""
    return command, argument


def menu_markup() -> dict:
    return {"inline_keyboard": [
        [{"text": "🖥 Статус", "callback_data": "do:status"},
         {"text": "🌙 Разбудить", "callback_data": "do:wake"}],
        [{"text": "📸 Скриншот", "callback_data": "do:screenshot"},
         {"text": "🔒 Заблокировать", "callback_data": "do:lock"}],
        [{"text": "☾ Сон", "callback_data": "do:sleep"},
         {"text": "⟳ Перезагрузка", "callback_data": "ask:restart"}],
        [{"text": "⏻ Выключить", "callback_data": "ask:shutdown"},
         {"text": "❓ Помощь", "callback_data": "do:help"}],
    ]}


def confirm_markup(nonce: str) -> dict:
    return {"inline_keyboard": [[
        {"text": "✅ Подтвердить", "callback_data": f"yes:{nonce}"},
        {"text": "✖️ Отмена", "callback_data": f"no:{nonce}"},
    ]]}


HELP_TEXT = (
    "Команды:\n"
    "/menu — кнопки\n"
    "/wake — разбудить Mac по Wake-on-LAN и проверить ping\n"
    "/status — онлайн, аптайм, батарея, CPU и RAM\n"
    "/screenshot — снимок экрана\n"
    "/lock — заблокировать экран\n"
    "/sleep — усыпить Mac\n"
    "/shutdown, /restart — с подтверждением\n"
    "/run <имя> — команда из белого списка\n"
    "/config — настройки relay без секретов\n\n"
    "Подтверждение приходит кнопками и действует 60 секунд."
)


class WakeRelay:
    def __init__(self, settings, *, wake: Callable = maclink.send_wake,
                 ping: Callable = maclink.ping, status_reader: Callable = maclink.status,
                 power_runner: Callable = maclink.power, run_runner: Callable = maclink.run_alias,
                 shot_reader: Callable = maclink.screenshot, notify: Callable = lambda text: None,
                 clock: Callable = time.monotonic, sleep: Callable = time.sleep,
                 now: Callable = time.time):
        self.settings = settings
        self.wake = wake
        self.ping = ping
        self.status_reader = status_reader
        self.power_runner = power_runner
        self.run_runner = run_runner
        self.shot_reader = shot_reader
        self.notify = notify
        self.clock = clock
        self.sleep = sleep
        self.now = now
        self.last: Dict[str, float] = {}
        self.pending: Dict[str, Tuple[str, float]] = {}
        self.packet = maclink.magic_packet(settings.mac)

    # ---- лимиты и подтверждения -------------------------------------------------
    def _throttle(self, action: str, seconds: int, clock: Optional[float] = None) -> Tuple[bool, str]:
        moment = self.clock() if clock is None else clock
        previous = self.last.get(action)
        if previous is not None and moment - previous < seconds:
            wait = max(1, int(seconds - (moment - previous) + 0.999))
            return False, f"Слишком часто. Повторите через {wait} с."
        self.last[action] = moment
        return True, ""

    def _ask(self, action: str) -> Reply:
        nonce = secrets.token_urlsafe(6)
        moment = self.clock()
        self.pending = {key: value for key, value in self.pending.items() if value[1] > moment}
        self.pending[nonce] = (action, moment + 60)
        log.info("confirm requested action=%s", action)
        return Reply(f"Подтвердите {ACTION_LABELS.get(action, action)}.", confirm_markup(nonce))

    def _resolve(self, nonce: str, approve: bool) -> Reply:
        item = self.pending.pop(nonce, None)
        if item is None:
            return Reply("Подтверждение устарело или уже использовано.")
        action, expires = item
        if self.clock() > expires:
            return Reply("Время подтверждения истекло.")
        if not approve:
            log.info("confirm cancelled action=%s", action)
            return Reply("Отменено.")
        return self._power(action)

    # ---- действия ---------------------------------------------------------------
    def _power(self, action: str) -> Reply:
        allowed, message = self._throttle(f"power:{action}", self.settings.limits.get("power", 10))
        if not allowed:
            return Reply(message)
        log.info("action=%s", action)
        ok, error = self.power_runner(self.settings, action)
        if not ok:
            log.warning("action=%s failed: %s", action, error)
            return Reply(f"Не удалось выполнить {ACTION_LABELS.get(action, action)}:\n{error}")
        return Reply(f"Команда «{ACTION_LABELS.get(action, action)}» отправлена.")

    def _wake(self) -> Reply:
        allowed, message = self._throttle("wake", self.settings.limits.get("wake", 30))
        if not allowed:
            return Reply(message)
        try:
            self.wake(self.packet, self.settings.broadcast, self.settings.wake_port)
        except OSError as exc:
            self.last.pop("wake", None)
            log.warning("wake failed: %s", exc)
            return Reply("Не удалось отправить Wake-on-LAN пакет. Проверьте сеть relay.")
        log.info("action=wake packet sent")
        self.notify("Пакет отправлен. Проверяю, отвечает ли Mac…")
        deadline = self.clock() + self.settings.wake_timeout
        while self.clock() < deadline:
            if self.ping(self.settings.host, self.settings.ping_timeout):
                log.info("action=wake online")
                return Reply("✅ Mac проснулся и отвечает на ping.")
            self.sleep(2)
        log.info("action=wake timeout")
        return Reply(f"Пакет отправлен, но Mac не ответил за {self.settings.wake_timeout} с. "
                     "Проверьте Wake for network access и питание.")

    def _status(self) -> Reply:
        if not self.settings.host:
            return Reply("Mac не настроен: добавьте mac.host и mac.ssh_user в config.yaml.")
        data, error = self.status_reader(self.settings)
        if data:
            lines = ["🖥 Mac онлайн"]
            if data.get("UPTIME"):
                lines.append("⏱ " + maclink.parse_uptime(data["UPTIME"]))
            cpu = data.get("CPU", "").strip()
            if cpu:
                lines.append(f"⚙️ CPU: {cpu}%")
            memory = re.search(r"(\d+)%", data.get("MEM", ""))
            if memory:
                lines.append(f"🧠 Свободно RAM: {memory.group(1)}%")
            battery = maclink.parse_battery(data.get("BATT", ""))
            if battery:
                lines.append(f"🔋 {battery}")
            return Reply("\n".join(lines))
        log.warning("status ssh failed: %s", error)
        if self.settings.host and self.ping(self.settings.host, self.settings.ping_timeout):
            return Reply(f"Mac отвечает на ping, но SSH недоступен:\n{error}")
        return Reply(f"Mac офлайн: не отвечает ping и SSH.\n{error}")

    def _screenshot(self) -> Reply:
        allowed, message = self._throttle("screenshot", self.settings.limits.get("screenshot", 5))
        if not allowed:
            return Reply(message)
        data, error = self.shot_reader(self.settings)
        if not data:
            log.warning("screenshot failed: %s", error)
            return Reply("Не удалось сделать скриншот:\n" + error)
        return Reply(photo=data, text="Экран Mac")

    def _run(self, alias: str) -> Reply:
        if not alias:
            names = ", ".join(sorted(self.settings.run))
            return Reply("Укажите имя команды из белого списка: " + names)
        if alias not in self.settings.run:
            return Reply("Такой команды нет в белом списке. Доступно: " + ", ".join(sorted(self.settings.run)))
        allowed, message = self._throttle("run", self.settings.limits.get("run", 2))
        if not allowed:
            return Reply(message)
        output, error = self.run_runner(self.settings, alias)
        if error:
            return Reply(f"Команда «{alias}» не выполнена:\n{error}")
        log.info("action=run alias=%s", alias)
        return Reply(f"`{alias}`:\n{output[:3500] or '(пусто)'}")

    def _config(self) -> Reply:
        lines = [
            f"MAC: {self.settings.mac}",
            f"Broadcast: {self.settings.broadcast}",
            f"Mac: {self.settings.host + ':' + str(self.settings.ssh_port) if self.settings.host else 'не настроен'}",
            f"Пользователь SSH: {self.settings.ssh_user or 'не настроен'}",
            "Команды: " + ", ".join(sorted(self.settings.run)),
        ]
        return Reply("\n".join(lines))

    def _dispatch(self, action: str, argument: str = "") -> Reply:
        if action == "menu":
            return Reply("Пульт управления Mac:", menu_markup())
        if action == "help":
            return Reply(HELP_TEXT, menu_markup())
        if action == "status":
            return self._status()
        if action == "wake":
            return self._wake()
        if action == "screenshot":
            return self._screenshot()
        if action in ("sleep", "lock"):
            return self._power(action)
        if action in ("shutdown", "restart"):
            return self._ask(action)
        if action == "run":
            return self._run(argument)
        if action == "config":
            return self._config()
        return Reply("Неизвестная команда. /help — список.")

    # ---- обработка Telegram -----------------------------------------------------
    def handle_message(self, message: dict, now: Optional[float] = None) -> Optional[Reply]:
        if not authorized(message, self.settings.owner_id):
            log.warning("denied message from=%s chat=%s", message.get("from", {}).get("id"),
                        message.get("chat", {}).get("id"))
            return None
        action, argument = command_for(message)
        if not action:
            return None
        if not fresh(message, self.now() if now is None else now):
            return Reply("Запрос устарел. Отправьте команду заново.")
        log.info("command user=%s action=%s", self.settings.owner_id, action)
        try:
            reply = self._dispatch(action, argument)
        except Exception:  # noqa: BLE001 - одна команда не должна ронять поллер
            log.exception("command failed user=%s action=%s", self.settings.owner_id, action)
            return Reply("Внутренняя ошибка. Подробности в логе relay.")
        log.info("done user=%s action=%s", self.settings.owner_id, action)
        return reply

    def handle_callback(self, callback: dict) -> Optional[Reply]:
        message = callback.get("message", {})
        chat = message.get("chat", {})
        sender = callback.get("from", {})
        # В callback_query message.from — сам бот, поэтому проверяем чат и автора нажатия.
        if chat.get("type") != "private" or chat.get("id") != self.settings.owner_id:
            log.warning("denied callback chat=%s", chat.get("id"))
            return None
        if sender.get("id") != self.settings.owner_id:
            log.warning("denied callback from=%s", sender.get("id"))
            return None
        data = callback.get("data", "")
        if not isinstance(data, str):
            return None
        kind, _, value = data.partition(":")
        log.info("callback user=%s data=%s", self.settings.owner_id, data)
        try:
            if kind == "do":
                return self._dispatch(value)
            if kind == "ask":
                return self._ask(value)
            if kind in ("yes", "no"):
                return self._resolve(value, kind == "yes")
        except Exception:  # noqa: BLE001 - ошибка кнопки не должна ронять поллер
            log.exception("callback failed user=%s data=%s", self.settings.owner_id, data)
            return Reply("Внутренняя ошибка. Подробности в логе relay.")
        return None


def configure_logging(settings) -> None:
    formatter = logging.Formatter("%(asctime)s %(levelname)s %(message)s")
    root = logging.getLogger()
    root.setLevel(logging.INFO)
    if not root.handlers:
        stream = logging.StreamHandler()
        stream.setFormatter(formatter)
        root.addHandler(stream)
    if settings.log_file:
        handler = RotatingFileHandler(os.path.expanduser(settings.log_file),
                                      maxBytes=1_000_000, backupCount=3, encoding="utf-8")
        handler.setFormatter(formatter)
        root.addHandler(handler)


def identify(token: str) -> int:
    if not settings_module.TOKEN_RE.fullmatch(token):
        print("Set NORA_BOT_TOKEN first.", file=sys.stderr)
        return 2
    print("Send /start to the bot in a private chat.", flush=True)
    try:
        updates = request(token, "getUpdates", {"timeout": 25, "allowed_updates": ["message"]})
        for update in updates:
            message = update.get("message", {})
            chat = message.get("chat", {})
            sender = message.get("from", {})
            if (chat.get("type") == "private" and isinstance(chat.get("id"), int)
                    and chat.get("id") == sender.get("id") and message.get("text") == "/start"):
                print("Private user ID:", chat["id"])
        return 0
    except (OSError, ValueError, KeyError, TypeError, RuntimeError, urllib.error.URLError):
        print("Could not contact Telegram. Check the token, network and webhook.", file=sys.stderr)
        return 1


def bootstrap_offset(token: str) -> int:
    queued = request(token, "getUpdates", {
        "offset": -1, "timeout": 0, "allowed_updates": ["message", "callback_query"]})
    return max((item["update_id"] + 1 for item in queued), default=0)


def deliver(token: str, settings, reply: Optional[Reply]) -> None:
    if reply is None:
        return
    if reply.photo is not None:
        send_photo(token, settings.owner_id, reply.photo, reply.text)
    elif reply.text:
        payload = {"chat_id": settings.owner_id, "text": reply.text}
        if reply.markup:
            payload["reply_markup"] = reply.markup
        request(token, "sendMessage", payload)


def main() -> int:
    argv = sys.argv[1:]
    if argv == ["--identify"]:
        environ = dict(os.environ)
        if os.path.isfile(".env"):
            with open(".env", encoding="utf-8") as handle:
                environ.update(settings_module.parse_env(handle.read()))
        return identify(environ.get("NORA_BOT_TOKEN", environ.get("NORA_WAKE_BOT_TOKEN", "")))
    if argv:
        print("Usage: relay.py [--identify]", file=sys.stderr)
        return 2
    try:
        settings = settings_module.load()
    except ValueError as exc:
        print("Invalid configuration:", exc, file=sys.stderr)
        return 2
    configure_logging(settings)
    relay = WakeRelay(settings, notify=lambda text: request(
        settings.token, "sendMessage", {"chat_id": settings.owner_id, "text": text}))
    log.info("relay started owner=%s host=%s", settings.owner_id, settings.host or "not configured")
    offset = None
    while True:
        try:
            if offset is None:
                offset = bootstrap_offset(settings.token)
            updates = request(settings.token, "getUpdates", {
                "offset": offset, "timeout": 25, "allowed_updates": ["message", "callback_query"]})
            for update in updates:
                offset = max(offset, update["update_id"] + 1)
                callback = update.get("callback_query")
                if callback:
                    request(settings.token, "answerCallbackQuery", {"callback_query_id": callback["id"]})
                    deliver(settings.token, settings, relay.handle_callback(callback))
                else:
                    deliver(settings.token, settings, relay.handle_message(update.get("message", {})))
        except (OSError, ValueError, KeyError, TypeError, RuntimeError, urllib.error.URLError):
            log.exception("relay connection error")
            time.sleep(5)


if __name__ == "__main__":
    sys.exit(main())
