"""Настройки relay: секреты в .env, поведение в config.yaml.

Зависимостей нет: читаем только тот YAML-подмножество, которое описано в
README (вложенные словари на два уровня и строки/числа). Неизвестные ключи
игнорируются, чтобы старый .env продолжал работать.
"""
from __future__ import annotations

import os
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, Mapping

MAC_RE = re.compile(r"[0-9a-fA-F]{2}([:-][0-9a-fA-F]{2}){5}")
HOST_RE = re.compile(r"[A-Za-z0-9.-]{1,253}")
TOKEN_RE = re.compile(r"\d{5,12}:[A-Za-z0-9_-]{30,}")

DEFAULT_COMMANDS = {
    "sleep": 'osascript -e \'tell application "System Events" to sleep\'',
    "shutdown": 'osascript -e \'tell application "System Events" to shut down\'',
    "restart": 'osascript -e \'tell application "System Events" to restart\'',
    "lock": 'osascript -e \'tell application "System Events" to keystroke "q" using {control down, command down}\'',
}

DEFAULT_RUN = {
    "uptime": "uptime",
    "disk": "df -h /",
    "battery": "pmset -g batt",
    "who": "who",
}


def parse_env(text: str) -> Dict[str, str]:
    """KEY=VALUE, комментарии, необязательные export и кавычки."""
    values: Dict[str, str] = {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[7:].lstrip()
        key, sep, value = line.partition("=")
        if not sep:
            continue
        key = key.strip()
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        if key:
            values[key] = value
    return values


def _strip_comment(line: str) -> str:
    quote = ""
    for index, char in enumerate(line):
        if quote:
            if char == quote:
                quote = ""
        elif char in "\"'":
            quote = char
        elif char == "#":
            return line[:index]
    return line


def _scalar(value: str):
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    lowered = value.lower()
    if lowered in ("true", "false"):
        return lowered == "true"
    if re.fullmatch(r"-?\d+", value):
        return int(value)
    if re.fullmatch(r"-?\d+\.\d+", value):
        return float(value)
    return value


def parse_yaml(text: str) -> Dict[str, object]:
    """Двухуровневый YAML: `key: value` и вложенные словари по отступу."""
    root: Dict[str, object] = {}
    stack = [(-1, root)]
    for raw in text.splitlines():
        line = _strip_comment(raw).rstrip()
        if not line.strip():
            continue
        if "\t" in line:
            raise ValueError("табуляция в config.yaml не поддерживается")
        indent = len(line) - len(line.lstrip(" "))
        key, sep, value = line.strip().partition(":")
        if not sep or not key.strip():
            raise ValueError("ожидается «ключ: значение»: " + line.strip())
        while len(stack) > 1 and indent <= stack[-1][0]:
            stack.pop()
        parent = stack[-1][1]
        if not isinstance(parent, dict):
            raise ValueError("вложенность глубже двух уровней не поддерживается")
        key = key.strip()
        if value.strip():
            parent[key] = _scalar(value)
        else:
            if len(stack) >= 2:
                raise ValueError("вложенность глубже двух уровней не поддерживается")
            child: Dict[str, object] = {}
            parent[key] = child
            stack.append((indent, child))
    return root


def _as_int(values: Mapping[str, object], key: str, default: int) -> int:
    value = values.get(key, default)
    try:
        number = int(value)  # type: ignore[arg-type]
    except (TypeError, ValueError):
        return default
    return number if number > 0 else default


@dataclass
class Settings:
    token: str
    owner_id: int
    mac: str
    broadcast: str = "255.255.255.255"
    wake_port: int = 9
    host: str = ""
    ssh_user: str = ""
    ssh_port: int = 22
    ssh_key: str = ""
    connect_timeout: int = 8
    ping_timeout: int = 2
    wake_timeout: int = 45
    screenshot_timeout: int = 25
    log_file: str = ""
    limits: Dict[str, int] = field(default_factory=lambda: {"wake": 30, "power": 10, "screenshot": 5, "run": 2})
    commands: Dict[str, str] = field(default_factory=lambda: dict(DEFAULT_COMMANDS))
    run: Dict[str, str] = field(default_factory=lambda: dict(DEFAULT_RUN))

    def validate(self) -> None:
        if not TOKEN_RE.fullmatch(self.token):
            raise ValueError("токен бота не похож на токен BotFather")
        if not 1 <= self.owner_id <= 10**12:
            raise ValueError("NORA_WAKE_USER_ID должен быть числом Telegram user ID")
        if not MAC_RE.fullmatch(self.mac):
            raise ValueError("MAC-адрес должен состоять из шести пар hex через : или -")
        if not HOST_RE.fullmatch(self.broadcast):
            raise ValueError("broadcast должен быть IPv4-адресом")
        octets = self.broadcast.split(".")
        if len(octets) != 4 or any(not 0 <= int(part) <= 255 for part in octets if part.isdigit()) or not all(part.isdigit() for part in octets):
            raise ValueError("broadcast должен быть IPv4-адресом")
        if self.host and not HOST_RE.fullmatch(self.host):
            raise ValueError("адрес Mac содержит недопустимые символы")
        for name in ("wake_port", "ssh_port"):
            port = getattr(self, name)
            if not 1 <= port <= 65535:
                raise ValueError(f"{name} должен быть от 1 до 65535")


def load(env_path: str | Path = ".env", config_path: str | Path = "config.yaml",
         environ: Mapping[str, str] | None = None) -> Settings:
    """Собирает настройки: config.yaml, затем .env поверх него."""
    environ = dict(os.environ if environ is None else environ)
    config: Dict[str, object] = {}
    path = Path(config_path)
    if path.is_file():
        config = parse_yaml(path.read_text(encoding="utf-8"))
    env_file = Path(env_path)
    if env_file.is_file():
        environ.update(parse_env(env_file.read_text(encoding="utf-8")))

    def pick(keys, default=""):
        for key in keys:
            value = environ.get(key)
            if value is not None and str(value).strip() != "":
                return str(value).strip()
        return default

    def section(name: str) -> Mapping[str, object]:
        value = config.get(name)
        return value if isinstance(value, dict) else {}

    mac_section, wake_section = section("mac"), section("wake")
    timeouts, limits = section("timeouts"), section("limits")
    commands = dict(DEFAULT_COMMANDS)
    run = dict(DEFAULT_RUN)
    if isinstance(config.get("commands"), dict):
        commands.update({str(k): str(v) for k, v in config["commands"].items() if str(v).strip()})
    if isinstance(config.get("run"), dict):
        run.update({str(k): str(v) for k, v in config["run"].items() if str(v).strip()})

    token = pick(("NORA_BOT_TOKEN", "NORA_WAKE_BOT_TOKEN"))
    owner = pick(("NORA_OWNER_ID", "NORA_WAKE_USER_ID"), "0")
    try:
        owner_id = int(owner)
    except ValueError:
        owner_id = 0

    settings = Settings(
        token=token,
        owner_id=owner_id,
        mac=pick(("NORA_MAC", "NORA_WAKE_MAC"), str(wake_section.get("mac", ""))),
        broadcast=pick(("NORA_BROADCAST", "NORA_WAKE_BROADCAST"), str(wake_section.get("broadcast", "255.255.255.255"))),
        wake_port=_as_int({"v": wake_section.get("port", 9)}, "v", 9),
        host=pick(("NORA_MAC_HOST", "NORA_WAKE_HOST"), str(mac_section.get("host", ""))),
        ssh_user=pick(("NORA_SSH_USER",), str(mac_section.get("ssh_user", ""))),
        ssh_port=_as_int({"v": pick(("NORA_SSH_PORT", "NORA_WAKE_PORT"), str(mac_section.get("ssh_port", 22)))}, "v", 22),
        ssh_key=pick(("NORA_SSH_KEY",), str(mac_section.get("ssh_key", ""))),
        connect_timeout=_as_int(timeouts, "connect", 8),
        ping_timeout=_as_int(timeouts, "ping", 2),
        wake_timeout=_as_int(timeouts, "wake", 45),
        screenshot_timeout=_as_int(timeouts, "screenshot", 25),
        log_file=pick(("NORA_LOG_FILE",), str(config.get("log_file", ""))),
        limits={name: _as_int(limits, name, fallback) for name, fallback in
                {"wake": 30, "power": 10, "screenshot": 5, "run": 2}.items()},
        commands=commands,
        run=run,
    )
    settings.validate()
    return settings
