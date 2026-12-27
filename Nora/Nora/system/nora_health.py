"""Nora Health — мониторинг сервисов, пинг каждый час, отчёты."""

import json
import logging
import shutil
import socket
import subprocess
import threading
import time
from datetime import datetime
from pathlib import Path

log = logging.getLogger(__name__)

HEALTH_FILE = "health.json"


class HealthMonitor:
    def __init__(self, scheduler=None):
        self.last_check: dict[str, dict] = {}
        self.history: list[dict] = []
        self._running = True
        self._scheduler = scheduler
        self._job = None
        self._thread = None
        self._load()

    def _load(self):
        p = Path(HEALTH_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.history = data.get("history", [])
            except Exception:
                pass

    def _save(self):
        Path(HEALTH_FILE).write_text(
            json.dumps({"last_check": self.last_check,
                        "history": self.history[-200:]},
                       ensure_ascii=False, indent=2))

    def _check(self, name: str, **kw) -> dict:
        start = time.time()
        result = {"name": name, "ts": datetime.now().isoformat()}
        try:
            fn = kw.get("fn")
            if fn:
                detail = fn()
            elif kw.get("port"):
                with socket.create_connection((kw.get("host", "localhost"), kw["port"]), timeout=5):
                    detail = f"{kw.get('host', 'localhost')}:{kw['port']} доступен"
            elif kw.get("import_mod"):
                __import__(kw["import_mod"])
                detail = f"модуль {kw['import_mod']} загружен"
            elif kw.get("cmd"):
                subprocess.run(kw["cmd"], shell=True, capture_output=True, timeout=10, check=True)
                detail = f"команда '{kw['cmd']}' выполнена"
            else:
                detail = "ok"
            result["status"] = "up"
            result["latency_ms"] = round((time.time() - start) * 1000)
            result["detail"] = detail
        except Exception as exc:
            result["status"] = "down"
            result["error"] = str(exc)
        self.last_check[name] = result
        return result

    def ping_all(self) -> dict:
        self._check("mqtt", host="localhost", port=1883)
        self._check("ollama", host="localhost", port=11434)
        self._check("home_assistant", host="localhost", port=8123)
        self._check("whisper", import_mod="whisper")
        self._check("snapcast", host="localhost", port=1704)

        # Микрофон
        self._check("microphone", fn=self._find_mic)
        # Динамики
        self._check("speaker", fn=self._find_speaker)
        # Камера
        self._check("camera", fn=self._find_camera)
        # Диск
        self._check("disk", fn=self._check_disk)
        # Память
        self._check("memory", fn=self._check_memory)

        snapshot = {
            "ts": datetime.now().isoformat(),
            "checks": {k: {"status": v.get("status")} for k, v in self.last_check.items()}
        }
        self.history.append(snapshot)
        self._save()

        down = [k for k, v in self.last_check.items() if v.get("status") == "down"]
        log.info("Health: проверено %d сервисов. Down: %s", len(self.last_check), down or "—")
        return self.last_check

    def _find_mic(self) -> str:
        try:
            import pyaudio
            p = pyaudio.PyAudio()
            for i in range(p.get_device_count()):
                info = p.get_device_info_by_index(i)
                if info.get("maxInputChannels", 0) > 0:
                    p.terminate()
                    return f"найден: {info['name']}"
            p.terminate()
            return "не найден"
        except ImportError:
            return "PyAudio не установлен"

    def _find_speaker(self) -> str:
        try:
            import pyaudio
            p = pyaudio.PyAudio()
            for i in range(p.get_device_count()):
                info = p.get_device_info_by_index(i)
                if info.get("maxOutputChannels", 0) > 0:
                    p.terminate()
                    return f"найден: {info['name']}"
            p.terminate()
            return "не найден"
        except ImportError:
            return "PyAudio не установлен"

    def _find_camera(self) -> str:
        try:
            import cv2
            cap = cv2.VideoCapture(0)
            ok = cap.isOpened()
            cap.release()
            return "доступна" if ok else "не найдена"
        except ImportError:
            return "OpenCV не установлен"

    def _check_disk(self) -> str:
        usage = shutil.disk_usage("/")
        free_gb = round(usage.free / 1024**3, 1)
        total_gb = round(usage.total / 1024**3, 1)
        pct = round(usage.free / usage.total * 100, 1)
        return f"{free_gb} ГБ свободно из {total_gb} ГБ ({pct}%)"

    def _check_memory(self) -> str:
        """Используемая память. Кроссплатформенно: psutil → /proc → macOS vm_stat."""
        try:
            import psutil
            vm = psutil.virtual_memory()
            return (f"{round(vm.used / 1024**3, 1)} ГБ из "
                    f"{round(vm.total / 1024**3, 1)} ГБ ({vm.percent}%)")
        except ImportError:
            pass

        # Linux (сервер на Debian)
        try:
            info = {}
            for line in Path("/proc/meminfo").read_text().splitlines():
                key, _, value = line.partition(":")
                info[key] = int(value.strip().split()[0]) * 1024
            total = info.get("MemTotal", 0)
            available = info.get("MemAvailable", info.get("MemFree", 0))
            if total:
                used = total - available
                return (f"{round(used / 1024**3, 1)} ГБ из "
                        f"{round(total / 1024**3, 1)} ГБ ({round(used / total * 100)}%)")
        except OSError:
            pass

        # macOS (dev-машина)
        try:
            result = subprocess.run(["vm_stat"], capture_output=True, text=True, timeout=5)
            page_size = 4096
            stats = {}
            for line in result.stdout.splitlines():
                key, _, value = line.partition(":")
                if value.strip().endswith("."):
                    stats[key.strip()] = int(value.strip().rstrip("."))
            total = (stats.get("Pages free", 0) + stats.get("Pages active", 0)
                     + stats.get("Pages inactive", 0)
                     + stats.get("Pages wired down", 0)) * page_size
            if total:
                return f"{round(total / 1024**3, 1)} ГБ всего (подробнее: vm_stat)"
        except (OSError, ValueError, subprocess.SubprocessError):
            pass

        return "недоступно"

    def get_report(self) -> str:
        lines = ["📊 Состояние сервисов Нора:"]
        emoji_map = {"up": "✅", "down": "❌", "unknown": "❓"}
        for name, check in sorted(self.last_check.items()):
            st = check.get("status", "unknown")
            emoji = emoji_map.get(st, "❓")
            detail = check.get("detail") or check.get("error") or f"{check.get('latency_ms', '?')} мс"
            lines.append(f"  {emoji} {name.upper():20s} {detail}")
        down = [k for k, v in self.last_check.items() if v.get("status") == "down"]
        if down:
            lines.append(f"\n🚨 Проблемные: {', '.join(down)}")
        else:
            lines.append("\n✅ Все системы в норме")
        return "\n".join(lines)

    def get_dashboard_data(self) -> dict:
        data = {}
        for name, check in self.last_check.items():
            data[name] = {
                "status": check.get("status", "unknown"),
                "detail": check.get("detail") or check.get("error") or "",
                "latency_ms": check.get("latency_ms"),
            }
        return data

    def start(self, initial_delay: float = 10.0):
        """Планирует пинг сервисов раз в час через общий Scheduler."""
        def _ping():
            try:
                self.ping_all()
            except Exception as exc:
                log.error("Health: %s", exc, exc_info=True)

        if self._scheduler is not None:
            self._job = self._scheduler.every(3600, _ping, name="health")
            log.info("HealthMonitor запущен (Scheduler). Пинг раз в час.")
            return

        def _loop():
            log.info("HealthMonitor запущен. Пинг раз в час.")
            time.sleep(initial_delay)
            _ping()
            while self._running:
                time.sleep(3600)
                _ping()

        self._thread = threading.Thread(target=_loop, daemon=True, name="nora-health")
        self._thread.start()

    def stop(self):
        self._running = False
        if self._job and self._scheduler is not None:
            self._scheduler.cancel(self._job)
            self._job = None
