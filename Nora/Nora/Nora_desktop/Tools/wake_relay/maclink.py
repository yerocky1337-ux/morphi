"""Связь с Mac: Wake-on-LAN, ping, SSH, статус, скриншот и белый список.

Никаких сторонних пакетов: только стандартная библиотека и системный `ssh`.
Команды выполняются на Mac от имени пользователя из config.yaml; сам relay
остаётся на всегда включённом устройстве в той же локальной сети.
"""
from __future__ import annotations

import os
import re
import socket
import subprocess
from typing import Dict, Optional, Tuple

MAC_RE = re.compile(r"[0-9a-fA-F]{2}([:-][0-9a-fA-F]{2}){5}")

STATUS_SCRIPT = r"""
printf '@@UPTIME\n'
uptime
printf '@@CPU\n'
ps -A -o %cpu= | awk '{s+=$1} END {printf "%.0f", s}'
printf '@@MEM\n'
memory_pressure 2>/dev/null | tail -1
printf '@@BATT\n'
pmset -g batt 2>/dev/null
"""

SHOT_SCRIPT = (
    'f=/tmp/nora-shot-$$.png; '
    'screencapture -x -t png "$f" && '
    'sips -Z 1920 -s format jpeg "$f" --out "$f.jpg" >/dev/null 2>&1 && '
    'cat "$f.jpg"; code=$?; rm -f "$f" "$f.jpg"; exit $code'
)


def magic_packet(mac: str) -> bytes:
    if not MAC_RE.fullmatch(mac):
        raise ValueError("MAC must have six hexadecimal pairs separated by : or -")
    address = bytes.fromhex(mac.replace(":", "").replace("-", ""))
    return b"\xff" * 6 + address * 16


def send_wake(packet: bytes, broadcast: str, port: int = 9) -> None:
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.sendto(packet, (broadcast, port))


def ping(host: str, timeout: float = 2.0, runner=subprocess.run) -> bool:
    """Один ICMP-пакет. Недоступность ping не доказывает выключение Mac."""
    if not host:
        return False
    try:
        result = runner(["ping", "-c", "1", host], stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL, timeout=timeout)
    except (OSError, subprocess.SubprocessError):
        return False
    return getattr(result, "returncode", 1) == 0


def ssh(host: str, user: str, port: int, key: str, command: str,
        connect_timeout: int = 8, timeout: int = 30) -> subprocess.CompletedProcess:
    """Одна удалённая команда. Ключ и пароль не попадают в аргументы."""
    if not host or not user:
        raise ValueError("SSH не настроен: укажите mac.host и mac.ssh_user")
    argv = ["ssh", "-T", "-o", "BatchMode=yes", "-o", f"ConnectTimeout={connect_timeout}",
            "-o", "StrictHostKeyChecking=accept-new", "-p", str(port)]
    if key:
        argv += ["-i", os.path.expanduser(key)]
    argv += [f"{user}@{host}", command]
    return subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)


def parse_status(output: str) -> Dict[str, str]:
    sections: Dict[str, str] = {}
    current = ""
    for line in output.splitlines():
        if line.startswith("@@"):
            current = line[2:].strip()
            sections[current] = ""
        elif current:
            sections[current] += line + "\n"
    return {key: value.strip() for key, value in sections.items()}


def parse_battery(text: str) -> str:
    percent = re.search(r"(\d+)%", text)
    if not percent:
        return ""
    if "discharging" in text:
        state = "разряжается"
    elif "charging" in text:
        state = "заряжается"
    elif "charged" in text:
        state = "заряжен"
    else:
        state = "от сети"
    return f"{percent.group(1)}%, {state}"


def parse_uptime(text: str) -> str:
    match = re.search(r"up\s+(.+?),\s+\d+\s+users?,\s+load averages?:\s+(.+)", text)
    if match:
        return f"с {match.group(1)}, нагрузка {match.group(2)}"
    match = re.search(r"up\s+(.+?),\s+load averages?:\s+(.+)", text)
    return f"с {match.group(1)}, нагрузка {match.group(2)}" if match else text.strip()


def status(settings) -> Tuple[Optional[Dict[str, str]], str]:
    """Возвращает показатели Mac или текст ошибки SSH."""
    try:
        result = ssh(settings.host, settings.ssh_user, settings.ssh_port, settings.ssh_key,
                     STATUS_SCRIPT, settings.connect_timeout, settings.connect_timeout + 10)
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        return None, str(exc)
    if result.returncode != 0:
        error = result.stderr.decode("utf-8", "replace").strip()
        return None, error or f"ssh завершился с кодом {result.returncode}"
    return parse_status(result.stdout.decode("utf-8", "replace")), ""


def run_alias(settings, alias: str) -> Tuple[str, str]:
    command = settings.run.get(alias)
    if not command:
        return "", "Такой команды нет в белом списке. Доступно: " + ", ".join(sorted(settings.run))
    try:
        result = ssh(settings.host, settings.ssh_user, settings.ssh_port, settings.ssh_key,
                     command, settings.connect_timeout, settings.connect_timeout + 15)
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        return "", str(exc)
    output = result.stdout.decode("utf-8", "replace").strip()
    if result.returncode != 0:
        error = result.stderr.decode("utf-8", "replace").strip()
        return "", error or output or f"ssh завершился с кодом {result.returncode}"
    return output, ""


def power(settings, action: str) -> Tuple[bool, str]:
    command = settings.commands.get(action)
    if not command:
        return False, "Действие не настроено"
    try:
        result = ssh(settings.host, settings.ssh_user, settings.ssh_port, settings.ssh_key,
                     command, settings.connect_timeout, settings.connect_timeout + 5)
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        return False, str(exc)
    if result.returncode != 0:
        error = result.stderr.decode("utf-8", "replace").strip()
        return False, error or f"ssh завершился с кодом {result.returncode}"
    return True, ""


def screenshot(settings) -> Tuple[Optional[bytes], str]:
    try:
        result = ssh(settings.host, settings.ssh_user, settings.ssh_port, settings.ssh_key,
                     SHOT_SCRIPT, settings.connect_timeout, settings.screenshot_timeout)
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        return None, str(exc)
    data = result.stdout
    start = data.find(b"\xff\xd8\xff")
    if result.returncode == 0 and start >= 0:
        return data[start:], ""
    error = result.stderr.decode("utf-8", "replace").strip()
    return None, error or "screencapture не вернул изображение (проверьте разрешение записи экрана)"
