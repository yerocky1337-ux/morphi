"""MQTT delivery, Pi presence and explicitly activated room voice input."""
from __future__ import annotations

import json
import os
import re
import secrets
import ssl
import threading
import time

from home.nora_ha import LOCAL, HomeError
from home.nora_rooms import LISTEN_SECONDS, ONLINE_SECONDS, pcm_wave, read_rooms, room_status, unique_fields


class HomeRelay:
    """Deliver approved requests once. Room audio never carries action parameters."""

    def __init__(self, client, wait=2.0, env=None):
        self.client = client
        self.wait = wait
        self.env = os.environ if env is None else env
        self.signals = {}
        self.captures = {}
        self.last_voice = {}
        self.voice_allowed = None
        self.voice_handler = None
        self._voice_slot = threading.Lock()
        self._speech = None
        self._dispatch_mid = None
        self.ready = threading.Event()
        self.pending = {}
        self.lock = threading.Lock()
        self.topic = "nora/home/commands/" + secrets.token_hex(8)
        client.on_connect = self.on_connect
        client.on_subscribe = self.on_subscribe
        client.on_disconnect = self.on_disconnect
        client.on_message = self.on_message

    @classmethod
    def configured(cls, env=None):
        env = os.environ if env is None else env
        if env.get("NORA_HOME_MQTT") != "1":
            return None
        try:
            import paho.mqtt.client as mqtt

            host = env.get("MQTT_BROKER", "localhost")
            tls = env.get("MQTT_TLS", "").lower() in ("1", "on", "yes", "true")
            port = int(env.get("MQTT_PORT", "8883" if tls else "1883"))
            if not (1 <= port <= 65535) or (host not in LOCAL and not tls):
                raise HomeError("mqtt_configuration", 503)
            client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
            result = cls(client, env=env)
            if env.get("MQTT_USER"):
                client.username_pw_set(env["MQTT_USER"], env.get("MQTT_PASSWORD"))
            if tls:
                client.tls_set_context(ssl.create_default_context())
            client.connect_async(host, port, keepalive=45)
            client.loop_start()
            return result
        except (ImportError, ValueError, OSError, AttributeError) as exc:
            raise HomeError("mqtt_configuration", 503) from exc

    def on_connect(self, client, userdata, flags, reason_code, properties):
        self.ready.clear()
        self._dispatch_mid = None
        if not reason_code.is_failure:
            client.subscribe("nora/room/+/online", qos=1)
            client.subscribe("nora/room/+/listening", qos=0)
            if self.env.get("NORA_HOME_VOICE") == "1" and self.env.get("NORA_HOME_WRITE") == "1":
                client.subscribe("nora/room/+/voice", qos=0)
            ack = client.subscribe(self.topic, qos=1)
            if ack and not ack[0]:
                self._dispatch_mid = ack[1]

    def on_subscribe(self, client, userdata, mid, reason_codes, properties):
        if self._dispatch_mid is not None and mid == self._dispatch_mid:
            if not reason_codes or any(code.is_failure for code in reason_codes):
                return
            self.ready.set()

    def on_disconnect(self, *args):
        self.ready.clear()
        self._dispatch_mid = None
        with self.lock:
            self.signals.clear()
            self.captures.clear()
            self.pending.clear()

    def on_message(self, client, userdata, msg):
        if msg.topic.startswith("nora/room/"):
            self.room_message(msg)
            return
        if not self.ready.is_set() or msg.retain or msg.topic != self.topic or len(msg.payload) > 1024:
            return
        with self.lock:
            event = self.pending.get(msg.payload)
            if event is not None:
                event.set()

    def rooms(self, config):
        with self.lock:
            return room_status(config, self.signals, time.time())

    def room_message(self, msg):
        parts = msg.topic.split("/")
        if len(parts) != 4 or self.env.get("NORA_HOME_MQTT") != "1":
            return
        name, kind = parts[-2:]
        if kind not in {"online", "listening", "voice"} or (kind != "online" and msg.retain):
            return
        if kind == "voice" and (not self.ready.is_set() or not self.voice_allowed or not self.voice_handler
                                or self.env.get("NORA_HOME_VOICE") != "1"):
            return
        if len(msg.payload) > (641024 if kind == "voice" else 512):
            return
        try:
            room = read_rooms(self.env).get(name)
            data = json.loads(msg.payload, object_pairs_hook=unique_fields)
            if not room or not room.get("pi") or not isinstance(data, dict) or data.get("pi") != room["pi"]:
                return
            allowed = {"online": {"online"}, "listening": {"capture"}, "voice": {"capture", "audio"}}
            if set(data) - {"pi", "time"} - allowed[kind]:
                return
            number = data.get("time")
            if type(number) not in (float, int) or not 0 < number < 1e11:
                return
        except (ValueError, RecursionError, HomeError):
            return
        key = (name, room["pi"])
        now = time.time()
        with self.lock:
            last, heard = self.signals.get(key, (0, 0))
            if kind == "online":
                if data.get("online") is False:
                    self.signals.pop(key, None)
                    self.captures.pop(key, None)
                elif data.get("online") is True and number >= last and -5 <= now - number < ONLINE_SECONDS:
                    self.signals[key] = (number, heard)
                return
            if not last or not -5 <= now - last < ONLINE_SECONDS or not -5 <= now - number < LISTEN_SECONDS:
                return
            capture = data.get("capture")
            if capture is not None and (not isinstance(capture, str) or not re.fullmatch("[a-f0-9]{24}", capture)):
                return
            if kind == "listening":
                if number > max(heard, self.last_voice.get(key, 0)):
                    self.signals[key] = (last, number)
                    self.captures[key] = (capture, room)
                return
            if (not capture or self.captures.get(key) != (capture, room) or not heard
                    or not 0 <= number - heard < LISTEN_SECONDS or now - heard >= LISTEN_SECONDS
                    or not isinstance(data.get("audio"), str)):
                return
            # Consume an activation even on malformed audio or a busy recogniser.
            # Commands must not queue up or get replayed on the next activation.
            self.captures.pop(key)
            self.last_voice[key] = number
            if not self._voice_slot.acquire(blocking=False):
                return
        try:
            threading.Thread(target=self._voice, args=(name, room, data["audio"], number, heard),
                             name="nora-room-voice", daemon=True).start()
        except RuntimeError:
            self._voice_slot.release()

    def _voice(self, name, room, audio, stamp, heard):
        def current():
            now = time.time()
            if not -5 <= now - stamp < 30 or room != read_rooms(self.env).get(name):
                return False
            with self.lock:
                last, latest = self.signals.get((name, room["pi"]), (0, 0))
                return latest == heard and -5 <= now - last < ONLINE_SECONDS and self.ready.is_set()

        try:
            if not self.voice_allowed(room):
                return
            wav = pcm_wave(bytes.fromhex(audio))
            if self._speech is None:
                from core.nora_speech import Speech
                self._speech = Speech()
            text = self._speech.transcribe_bytes(wav)
            if text and current():
                self.voice_handler(text, room, current)
        except Exception:
            # Voice data and transcripts must not enter service logs.
            return
        finally:
            self._voice_slot.release()

    def deliver(self, action):
        if not self.ready.is_set():
            raise HomeError("mqtt_offline", 503)
        # Compare the exact bytes issued by this process. No commands from other
        # publishers, retained messages, duplicates or expired requests are executed.
        payload = json.dumps({"request": secrets.token_hex(16), "light": action},
                             separators=(",", ":"), sort_keys=True).encode()
        event = threading.Event()
        with self.lock:
            if len(self.pending) >= 16:
                raise HomeError("mqtt_busy", 503)
            self.pending[payload] = event
        try:
            ack = self.client.publish(self.topic, payload, qos=1, retain=False)
            if ack.rc or not event.wait(self.wait) or not self.ready.is_set():
                raise HomeError("mqtt_offline", 503)
        except (OSError, RuntimeError, ValueError) as exc:
            raise HomeError("mqtt_offline", 503) from exc
        finally:
            with self.lock:
                self.pending.pop(payload, None)
