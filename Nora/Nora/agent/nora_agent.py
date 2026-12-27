"""Nora Agent — клиент для компьютеров (Windows/Mac/Linux).

Устанавливается один раз, висит в трее, слушает MQTT-команды от сервера.
Иконка в трее — зелёная/серая — показывает, активен ли агент.

Команды от сервера:
  screenshot      — сделать скриншот, отправить на сервер
  mic_start       — начать запись с микрофона (5 сек)
  mic_stop        — остановить запись
  camera          — кадр с веб-камеры
  ping            — ответить "pong"
  log             — прислать лог агента
  status          — статус (онлайн/офлайн)

Установка: python3 nora_agent.py --install
Запуск:   python3 nora_agent.py
"""

import argparse
import io
import json
import logging
import os
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from typing import Optional

import paho.mqtt.client as mqtt

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] Agent: %(message)s")
log = logging.getLogger("nora-agent")

# ─── Конфиг ────────────────────────────────────────────────────

CONFIG_FILE = Path.home() / ".nora_agent.json"
DEFAULT_CONFIG = {
    "mqtt_broker": "nora-server.local",
    "mqtt_port": 1883,
    "device_name": socket.gethostname(),
    "enable_screenshot": True,
    "enable_mic": True,
    "enable_camera": True,
    "log_file": str(Path.home() / ".nora_agent.log"),
}

# ─── Tray Icon ─────────────────────────────────────────────────

_tray_icon = None
_tray_active = False
_icon_thread = None


def _create_tray_icon():
    """Создаёт иконку в системном трее (зелёный/серый кружок)."""
    global _tray_icon, _icon_thread
    try:
        from PIL import Image, ImageDraw
        import pystray

        def make_icon(color):
            img = Image.new("RGBA", (32, 32), (0, 0, 0, 0))
            draw = ImageDraw.Draw(img)
            draw.ellipse([4, 4, 28, 28], fill=color)
            return img

        def on_quit(icon, item):
            icon.stop()
            os._exit(0)

        def on_status(icon, item):
            return f"{'🟢 Активен' if _tray_active else '🔴 Неактивен'}"

        _tray_icon = pystray.Icon(
            "nora-agent",
            make_icon((0, 200, 0) if _tray_active else (100, 100, 100)),
            menu=pystray.Menu(
                pystray.MenuItem("Статус", on_status, enabled=False),
                pystray.MenuItem("Выйти", on_quit),
            ),
        )
        _icon_thread = threading.Thread(target=_tray_icon.run, daemon=True)
        _icon_thread.start()
        return True
    except ImportError:
        log.warning("pystray не установлен. Иконка в трее недоступна.")
        return False


def update_tray_icon(active: bool):
    global _tray_active
    _tray_active = active
    if _tray_icon:
        try:
            from PIL import Image, ImageDraw
            img = Image.new("RGBA", (32, 32), (0, 0, 0, 0))
            draw = ImageDraw.Draw(img)
            color = (0, 200, 0) if active else (100, 100, 100)
            draw.ellipse([4, 4, 28, 28], fill=color)
            _tray_icon.icon = img
        except Exception:
            pass


# ─── Аудио-запись ──────────────────────────────────────────────

def record_mic(duration: int = 5, sample_rate: int = 16000) -> Optional[bytes]:
    try:
        import pyaudio
        p = pyaudio.PyAudio()
        stream = p.open(format=pyaudio.paInt16, channels=1, rate=sample_rate,
                        input=True, frames_per_buffer=1024)
        frames = []
        for _ in range(int(sample_rate / 1024 * duration)):
            frames.append(stream.read(1024, exception_on_overflow=False))
        stream.close()
        p.terminate()
        return b"".join(frames)
    except Exception as exc:
        log.error("Mic error: %s", exc)
        return None


# ─── Скриншот ──────────────────────────────────────────────────

def take_screenshot() -> Optional[bytes]:
    try:
        import mss
        with mss.mss() as sct:
            monitor = sct.monitors[1]
            sct_img = sct.grab(monitor)
            from PIL import Image
            img = Image.frombytes("RGB", sct_img.size, sct_img.rgb)
            buf = io.BytesIO()
            img.save(buf, format="PNG")
            return buf.getvalue()
    except ImportError:
        pass
    try:
        import subprocess
        with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as f:
            tmp = f.name
        subprocess.run(["screencapture", "-x", tmp], capture_output=True, timeout=10)
        data = Path(tmp).read_bytes()
        Path(tmp).unlink(missing_ok=True)
        return data
    except Exception:
        return None


# ─── Камера ────────────────────────────────────────────────────

def capture_camera() -> Optional[bytes]:
    try:
        import cv2
        cap = cv2.VideoCapture(0)
        if not cap.isOpened():
            return None
        ret, frame = cap.read()
        cap.release()
        if not ret:
            return None
        ret, buf = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, 85])
        return buf.tobytes()
    except Exception:
        return None


# ─── MQTT-клиент ────────────────────────────────────────────────

class AgentMQTT:
    def __init__(self, config: dict):
        self.config = config
        self.client = mqtt.Client(client_id=f"nora-agent-{config['device_name']}")
        self.client.on_message = self._on_message
        self.client.on_connect = self._on_connect
        self._running = True
        self._topic_prefix = f"nora/agent/{config['device_name']}"

    def _on_connect(self, client, userdata, flags, rc):
        log.info("MQTT connected (rc=%d)", rc)
        client.subscribe(f"{self._topic_prefix}/command")
        client.publish(f"{self._topic_prefix}/status", "online")
        update_tray_icon(True)

    def _send(self, topic: str, payload, is_binary: bool = False):
        if is_binary:
            self.client.publish(topic, payload)
        else:
            if isinstance(payload, dict):
                payload = json.dumps(payload, ensure_ascii=False)
            self.client.publish(topic, str(payload))

    def _on_message(self, client, userdata, msg):
        cmd = msg.payload.decode("utf-8", errors="replace").strip().lower()
        log.info("Команда: %s", cmd)
        log.info("Выполнено: %s", cmd)

        if cmd == "screenshot" and self.config.get("enable_screenshot"):
            img = take_screenshot()
            if img:
                self._send(f"{self._topic_prefix}/screenshot", img, is_binary=True)
                self._send(f"{self._topic_prefix}/response", "screenshot: ok")
            else:
                self._send(f"{self._topic_prefix}/response", "screenshot: error")

        elif cmd == "mic_start" and self.config.get("enable_mic"):
            audio = record_mic(5)
            if audio:
                import base64
                self._send(f"{self._topic_prefix}/audio", base64.b64encode(audio).decode())

        elif cmd == "camera" and self.config.get("enable_camera"):
            img = capture_camera()
            if img:
                import base64
                self._send(f"{self._topic_prefix}/camera", base64.b64encode(img).decode())

        elif cmd == "ping":
            self._send(f"{self._topic_prefix}/response", "pong")

        elif cmd == "status":
            self._send(f"{self._topic_prefix}/response", json.dumps({
                "device": self.config["device_name"],
                "host": socket.gethostname(),
                "screenshot": self.config.get("enable_screenshot"),
                "mic": self.config.get("enable_mic"),
                "camera": self.config.get("enable_camera"),
            }))

        else:
            self._send(f"{self._topic_prefix}/response", f"unknown command: {cmd}")

    def start(self):
        try:
            self.client.connect(self.config["mqtt_broker"], self.config["mqtt_port"], 60)
            self.client.loop_start()
        except Exception as exc:
            log.error("MQTT connect error: %s", exc)
            update_tray_icon(False)

    def stop(self):
        self.client.publish(f"{self._topic_prefix}/status", "offline")
        self.client.loop_stop()
        self.client.disconnect()
        update_tray_icon(False)


# ─── Установка ─────────────────────────────────────────────────

def install():
    config_path = CONFIG_FILE
    if config_path.exists():
        log.info("Конфиг уже существует: %s", config_path)
    else:
        config_path.write_text(json.dumps(DEFAULT_CONFIG, ensure_ascii=False, indent=2))
        log.info("Создан конфиг: %s", config_path)
        log.info("Отредактируйте mqtt_broker и device_name в %s", config_path)
        log.info("Затем запустите: python3 %s", __file__)

    # Автозапуск
    if sys.platform == "darwin":
        plist = Path.home() / "Library/LaunchAgents/com.nora.agent.plist"
        if not plist.exists():
            script_path = Path(__file__).resolve()
            plist.write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.nora.agent</string>
<key>ProgramArguments</key><array><string>{sys.executable}</string><string>{script_path}</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
</dict></plist>""")
            subprocess.run(["launchctl", "load", str(plist)])
            log.info("Автозапуск установлен (macOS)")

    elif sys.platform == "win32":
        startup = Path(os.environ["APPDATA"]) / "Microsoft/Windows/Start Menu/Programs/Startup"
        vbs = startup / "nora_agent.vbs"
        vbs.write_text(f'CreateObject("Wscript.Shell").Run """{sys.executable}"" ""{Path(__file__).resolve()}""", 0, False')
        log.info("Автозапуск установлен (Windows)")

    log.info("Установка завершена.")


# ─── Главный запуск ────────────────────────────────────────────

def main():
    parser = argparse.ArgumentParser(description="Nora Agent")
    parser.add_argument("--install", action="store_true", help="Установить и настроить")
    parser.add_argument("--config", type=str, help="Путь к конфигу")
    args = parser.parse_args()

    if args.install:
        install()
        return

    config_path = Path(args.config) if args.config else CONFIG_FILE
    if not config_path.exists():
        print(f"Конфиг не найден: {config_path}")
        print(f"Запустите: python3 {__file__} --install")
        sys.exit(1)

    config = json.loads(config_path.read_text())

    # Логгирование в файл
    log_file = config.get("log_file")
    if log_file:
        fh = logging.FileHandler(log_file)
        fh.setFormatter(logging.Formatter("%(asctime)s [%(levelname)s] %(message)s"))
        logging.getLogger().addHandler(fh)

    # Иконка в трее
    _create_tray_icon()

    # MQTT
    agent = AgentMQTT(config)
    agent.start()

    log.info("Nora Agent запущен на %s", config["device_name"])
    log.info("MQTT: %s:%d", config["mqtt_broker"], config["mqtt_port"])

    # Держим процесс
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        agent.stop()


if __name__ == "__main__":
    main()