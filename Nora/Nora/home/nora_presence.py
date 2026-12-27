"""Nora Presence — GPS-трекинг телефона + BLE + Wi-Fi + mmWave.

Определяет:
  - Где пользователь (дома/вне дома / конкретная комната)
  - Координаты GPS с телефона (через MQTT-клиент на смартфоне)
  - Геозоны: «дом», «работа», «магазин», «тренажёрка», «в пути»
  - Когда ушёл и дома никого — триггер уборки
  - Когда вернулся — отмена режима уборки
"""

import json
import logging
import math
import time
from collections import defaultdict
from datetime import datetime, time as dtime
from pathlib import Path
from threading import Thread, Event
from typing import Optional, Callable

log = logging.getLogger(__name__)

# ─── Геозоны ────────────────────────────────────────────────────

GEOZONES = {
    "home": {
        "lat": 55.7558,        # Заменить на свои координаты дома
        "lon": 37.6173,
        "radius_m": 100,       # Радиус геозоны в метрах
    },
    "work": {
        "lat": 55.7600,
        "lon": 37.6200,
        "radius_m": 150,
    },
    "gym": {
        "lat": 55.7500,
        "lon": 37.6400,
        "radius_m": 50,
    },
    "supermarket": {
        "lat": 55.7700,
        "lon": 37.6000,
        "radius_m": 80,
    },
}

ROOM_CONFIG = {
    "living_room": {
        "ble_beacons": ["esp32-living-01", "esp32-living-02"],
        "wifi_ap": ["ap-living"],
        "schedule": {},
    },
    "kitchen": {
        "ble_beacons": ["esp32-kitchen-01"],
        "wifi_ap": ["ap-kitchen"],
        "schedule": {},
    },
    "bedroom": {
        "ble_beacons": ["esp32-bedroom-01"],
        "wifi_ap": ["ap-bedroom"],
        "schedule": {"likely_from": dtime(22, 0), "likely_to": dtime(8, 0)},
    },
    "study": {
        "ble_beacons": ["esp32-study-01"],
        "wifi_ap": ["ap-study"],
        "schedule": {},
    },
    "hallway": {
        "ble_beacons": ["esp32-hallway-01"],
        "wifi_ap": ["ap-hallway"],
        "schedule": {},
    },
    "bathroom": {
        "ble_beacons": ["esp32-bathroom-01"],
        "wifi_ap": ["ap-bathroom"],
        "schedule": {},
    },
}

BLE_RSSI_THRESHOLD = -80
WIFI_RSSI_THRESHOLD = -75
PRESENCE_TIMEOUT = 120
GPS_TIMEOUT = 180          # Если не было GPS данных 3 минуты — считаем устаревшими


def haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Расстояние между двумя координатами в метрах."""
    R = 6371000
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lon2 - lon1)
    a = (math.sin(dphi / 2) ** 2 +
         math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2)
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


class PresenceDetector:
    def __init__(self):
        self.current_room: Optional[str] = None
        self.last_seen: dict[str, float] = {}
        self.is_home: bool = False
        self.everyone_left: bool = False    # Все ушли — триггер уборки
        self.confidence: float = 0.0
        self._running = True
        self._lock = Event()

        self._ble_cache: dict[str, float] = {}
        self._mmwave = None
        self._try_mmwave()

        # GPS-данные с телефона (последнее известное положение)
        self._last_gps: Optional[dict] = None   # {"lat": ..., "lon": ..., "ts": timestamp}
        self._last_gps_zone: Optional[str] = None
        self._last_gps_zone_ts: float = 0

        # Callback для события "никого нет дома"
        self.on_everyone_left: Optional[Callable] = None
        self.on_someone_arrived: Optional[Callable] = None

    def _try_mmwave(self):
        for port in ["/dev/ttyAMA0", "/dev/ttyUSB0", "/dev/ttyS0"]:
            try:
                import serial
                self._mmwave = serial.Serial(port, 256000, timeout=1)
                log.info("mmWave на %s", port)
                break
            except Exception:
                continue

    # ─── GPS-трекинг (MQTT с телефона) ─────────────────────────

    def update_gps(self, lat: float, lon: float):
        """Обновить GPS-координаты с телефона через MQTT."""
        now = time.time()
        self._last_gps = {"lat": lat, "lon": lon, "ts": now}

        # Определяем геозону
        closest = None
        closest_dist = float("inf")
        for zone_name, zone in GEOZONES.items():
            dist = haversine(lat, lon, zone["lat"], zone["lon"])
            if dist < zone["radius_m"] and dist < closest_dist:
                closest = zone_name
                closest_dist = dist

        if closest:
            self._last_gps_zone = closest
            self._last_gps_zone_ts = now
            log.info("GPS геозона: %s (%.0fм)", closest, closest_dist)

            if closest == "home":
                was_home = self.is_home
                self.is_home = True
                if not was_home and self.on_someone_arrived:
                    self.on_someone_arrived()
            else:
                was_home = self.is_home
                self.is_home = False
                if was_home:
                    self.everyone_left = True
                    if self.on_everyone_left:
                        self.on_everyone_left()
        else:
            self._last_gps_zone = "away"
            if self.is_home:
                self.is_home = False
                self.everyone_left = True
                if self.on_everyone_left:
                    self.on_everyone_left()

    def get_gps_location(self) -> str:
        """Человекочитаемое местоположение по GPS."""
        if not self._last_gps:
            return "GPS данные не получены"

        zone_names = {"home": "дом", "work": "работа", "gym": "тренажёрный зал",
                      "supermarket": "магазин", "away": "в пути"}
        zone = self._last_gps_zone or "неизвестно"
        name = zone_names.get(zone, zone)

        if zone == "home":
            return "дома (GPS подтверждение)"
        return f"{name}"

    def get_gps_coords(self) -> Optional[tuple]:
        if self._last_gps:
            return (self._last_gps["lat"], self._last_gps["lon"])
        return None

    # ─── BLE / Wi-Fi (внутри дома) ─────────────────────────────

    def _scan_ble(self) -> dict:
        try:
            data = json.loads(Path("/tmp/ble_beacons.json").read_text())
            return data
        except Exception:
            return {}

    def _scan_wifi(self) -> dict:
        results = {}
        try:
            import subprocess
            out = subprocess.run(
                ["/System/Library/PrivateFrameworks/Apple80211.framework/Resources/airport", "-s"],
                capture_output=True, text=True, timeout=10)
            for line in out.stdout.split("\n")[1:]:
                parts = line.split()
                if len(parts) >= 3:
                    results[parts[0]] = int(parts[2])
        except Exception:
            pass
        return results

    def determine_room(self, audio_room: str = None) -> tuple[Optional[str], float]:
        scores = defaultdict(float)
        now = time.time()

        # 1. GPS — если дома, повышаем уверенность в комнатах
        if self.is_home:
            for room in ROOM_CONFIG:
                scores[room] += 0.1

        # 2. BLE-маячки
        ble_data = self._scan_ble()
        for beacon, rssi in ble_data.items():
            if rssi < BLE_RSSI_THRESHOLD:
                continue
            for room, cfg in ROOM_CONFIG.items():
                if beacon in cfg.get("ble_beacons", []):
                    strength = max(0, min(1, (rssi + 80) / 40))
                    scores[room] += strength * 0.4
                    self._ble_cache[beacon] = now

        # 3. Wi-Fi
        wifi_data = self._scan_wifi()
        for ap, rssi in wifi_data.items():
            if rssi < WIFI_RSSI_THRESHOLD:
                continue
            for room, cfg in ROOM_CONFIG.items():
                if ap in cfg.get("wifi_ap", []):
                    strength = max(0, min(1, (rssi + 75) / 35))
                    scores[room] += strength * 0.2

        # 4. Аудио-подсказка
        if audio_room and audio_room in ROOM_CONFIG:
            scores[audio_room] += 0.3

        # 5. Расписание
        now_t = datetime.now().time()
        for room, cfg in ROOM_CONFIG.items():
            sched = cfg.get("schedule", {})
            if sched:
                f = sched.get("likely_from", dtime(0, 0))
                t = sched.get("likely_to", dtime(23, 59))
                if f <= now_t <= t:
                    scores[room] += 0.15

        # 6. Тайм-аут без сигнала
        if self.current_room and (now - self.last_seen.get(self.current_room, 0)) > PRESENCE_TIMEOUT:
            self.current_room = None
            self.is_home = False

        if not scores:
            if self.current_room:
                elapsed = now - self.last_seen.get(self.current_room, now)
                decay = max(0, 1 - elapsed / PRESENCE_TIMEOUT)
                return self.current_room, decay * self.confidence * 0.5
            return None, 0.0

        best_room = max(scores, key=scores.get)
        best_score = min(scores[best_room], 1.0)

        self.current_room = best_room
        self.last_seen[best_room] = now
        self.is_home = True
        self.confidence = best_score

        return best_room, best_score

    def get_location(self) -> str:
        """Полное описание местоположения: GPS + комната."""
        gps_loc = self.get_gps_location()
        room, conf = self.determine_room()

        ru_names = {
            "living_room": "гостиной", "kitchen": "кухне", "bedroom": "спальне",
            "study": "кабинете", "hallway": "прихожей", "bathroom": "ванной",
        }

        if room and self.is_home:
            name = ru_names.get(room, room)
            if conf > 0.7:
                return f"дома, в {name} (уверен на {int(conf*100)}%)"
            return f"дома, возможно в {name}"
        if self.is_home:
            return "дома"
        return gps_loc

    def is_home_by_gps(self) -> bool:
        """Проверить, дома ли пользователь по GPS."""
        if self._last_gps and time.time() - self._last_gps["ts"] < GPS_TIMEOUT:
            return self._last_gps_zone == "home"
        return self.is_home

    def start_scanning(self, callback=None):
        def _loop():
            while self._running:
                room, conf = self.determine_room()
                if callback:
                    callback(room, conf)
                self._lock.wait(timeout=5)
        Thread(target=_loop, daemon=True).start()

    def stop(self):
        self._running = False
        self._lock.set()


class PresenceMQTT:
    def __init__(self, detector: PresenceDetector, mqtt_client):
        self.detector = detector
        self.mqtt = mqtt_client
        self.topics = {
            "nora/presence/gps": self._on_gps,
            "nora/presence/mmwave": self._on_mmwave,
            "nora/presence/ble": self._on_ble,
            "nora/presence/audio": self._on_audio,
        }

    def subscribe_all(self):
        for topic in self.topics:
            self.mqtt.subscribe(topic)
        self.mqtt.message_callback_add("nora/presence/+", self._handle)

    def _handle(self, client, userdata, msg):
        handler = self.topics.get(msg.topic)
        if handler:
            handler(msg.payload.decode())

    def _on_gps(self, payload: str):
        """Формат: 'lat,lon' или JSON {'lat':55.7,'lon':37.6}"""
        try:
            if payload.startswith("{"):
                data = json.loads(payload)
                self.detector.update_gps(data["lat"], data["lon"])
            else:
                parts = payload.split(",")
                self.detector.update_gps(float(parts[0]), float(parts[1]))
        except Exception as exc:
            log.warning("GPS ошибка: %s", exc)

    def _on_mmwave(self, payload: str):
        try:
            room, state = payload.split(":")
            if state == "present":
                self.detector.last_seen[room] = time.time()
                self.detector.current_room = room
                self.detector.is_home = True
        except ValueError:
            pass

    def _on_ble(self, payload: str):
        try:
            data = json.loads(payload)
            self.detector._ble_cache.update(data)
        except json.JSONDecodeError:
            pass

    def _on_audio(self, payload: str):
        room = payload.strip()
        if room in ROOM_CONFIG:
            self.detector.last_seen[room] = time.time()
            self.detector.current_room = room
            self.detector.is_home = True
