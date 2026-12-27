"""Small MQTT presence helper shared by the Pi listener and the console client."""
from __future__ import annotations

import json
import os
import re
import secrets
import socket
import ssl
import threading
import time


class RoomSignal:
    def __init__(self, client, room):
        self.client = client
        self.base = f"nora/room/{room}/"
        self.pi = os.environ.get("NORA_PI_ID") or socket.gethostname()
        self.stopped = threading.Event()
        self.capture = None
        self.enabled = os.getenv("NORA_HOME_MQTT") == "1"
        self.voice = os.getenv("NORA_HOME_VOICE") == "1"
        if self.voice and not self.enabled:
            raise ValueError("NORA_HOME_VOICE requires NORA_HOME_MQTT=1")
        if not self.enabled:
            return
        if not re.fullmatch(r"[a-z0-9_-]{1,48}", room) or not re.fullmatch(r"[a-zA-Z0-9._:-]{1,96}", self.pi):
            raise ValueError("Invalid room or Pi id")
        tls = tls_enabled()
        if not tls and os.getenv("MQTT_BROKER") not in {"127.0.0.1", "localhost", "::1"}:
            raise ValueError("Use MQTT_TLS for a remote room broker")
        if os.getenv("MQTT_USER"):
            client.username_pw_set(os.environ["MQTT_USER"], os.getenv("MQTT_PASSWORD"))
        if tls:
            client.tls_set_context(ssl.create_default_context())
        client.will_set(self.base + "online", self._data(online=False), qos=1, retain=True)

    def _data(self, **fields):
        return json.dumps({"pi": self.pi, "time": time.time(), **fields}, separators=(",", ":"))

    def online(self):
        if self.enabled and not self.stopped.is_set():
            self.client.publish(self.base + "online", self._data(online=True), qos=1, retain=True)

    def start(self):
        if not self.enabled:
            return

        def heartbeat():
            while not self.stopped.wait(25):
                if self.client.is_connected():
                    self.online()

        self.worker = threading.Thread(target=heartbeat, name="nora-room-presence", daemon=True)
        self.worker.start()

    def listening(self):
        """Return whether the client should record on this activation."""
        self.capture = None
        if not self.enabled:
            return True
        if self.stopped.is_set() or not self.client.is_connected():
            return False
        capture = secrets.token_hex(12) if self.voice else None
        sent = self.client.publish(self.base + "listening", self._data(capture=capture), qos=0, retain=False)
        if sent.rc or not self.voice:
            return False
        self.capture = capture
        return True

    def send(self, audio):
        capture, self.capture = self.capture, None
        if not capture or self.stopped.is_set() or not audio or len(audio) > 320000 or len(audio) % 2:
            return False
        data = self._data(capture=capture, audio=audio.hex())
        return self.client.publish(self.base + "voice", data, qos=0, retain=False).rc == 0

    def stop(self):
        if not self.enabled or self.stopped.is_set():
            return
        self.stopped.set()
        if hasattr(self, "worker"):
            self.worker.join(timeout=1)
        self.client.publish(self.base + "online", self._data(online=False), qos=1, retain=True)


def tls_enabled():
    return os.getenv("MQTT_TLS", "").lower() in {"1", "on", "yes", "true"}


def broker_port():
    default = "8883" if os.getenv("NORA_HOME_MQTT") == "1" and tls_enabled() else "1883"
    return int(os.getenv("MQTT_PORT", default))
