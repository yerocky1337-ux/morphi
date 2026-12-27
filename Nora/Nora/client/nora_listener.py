#!/usr/bin/env python3
"""Nora Listener — легковесный stream-слушатель для RPi.

Использует openWakeWord (если установлен) или Porcupine.
Слушает микрофон постоянно, распознаёт wake word,
после чего запускает запись и отправку на сервер.

Может работать как демон (systemd).
"""

import argparse
import logging
import os
import json
import struct
import time
from pathlib import Path

import paho.mqtt.client as mqtt
import pyaudio

if __package__:
    from .nora_room import RoomSignal, broker_port
else:
    from nora_room import RoomSignal, broker_port

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] Listener: %(message)s",
)
log = logging.getLogger("nora-listener")

MQTT_BROKER = os.getenv("MQTT_BROKER", "nora-server.local")
MQTT_PORT = broker_port()
MQTT_TOPIC_COMMAND = "nora/command"
MQTT_TOPIC_WAKE = "nora/wake"

SAMPLE_RATE = 16000
CHUNK = 1024
RECORD_SECONDS = 5


class WakeWordEngine:
    """Абстракция wake word detection.

    Приоритет движков:
      1. openWakeWord + кастомная ONNX-модель «нора»
         (см. docs/WAKE_WORD.md; путь в WAKE_WORD_MODEL / .env)
      2. Porcupine (pvporcupine)
      3. Энергетический детектор (запасной, для отладки)
    """

    def __init__(self, wake_word: str = "нора", sensitivity: float = 0.5, *, require_model=False):
        self.wake_word = wake_word.lower()
        self.sensitivity = sensitivity
        self.engine = None
        self.engine_name = "energy"
        self.keyword_path = None

        if require_model and not Path(os.getenv("WAKE_WORD_MODEL", "")).is_file():
            raise RuntimeError("Укажите модель Норы в WAKE_WORD_MODEL или используйте nora_client.py с Enter.")
        if not self._try_openwakeword():
            if require_model:
                raise RuntimeError("Для комнаты нужна рабочая модель openWakeWord.")
            self._try_porcupine()

    def _try_openwakeword(self) -> bool:
        """openWakeWord с кастомной моделью (trainable, бесплатно)."""
        model_path = os.getenv("WAKE_WORD_MODEL", "")
        try:
            from openwakeword.model import Model
            if model_path and Path(model_path).is_file():
                self.engine = Model(wakeword_models=[model_path], inference_framework="onnx")
            else:
                # Встроенные модели (английские: hey nora и др.)
                self.engine = Model(inference_framework="onnx")
            self.engine_name = "openwakeword"
            log.info("Wake word engine: openWakeWord%s",
                     f" (модель: {Path(model_path).name})" if model_path else " (встроенные модели)")
            return True
        except ImportError:
            log.info("openWakeWord не установлен (pip install openwakeword) — пробую дальше")
            return False
        except Exception as exc:
            log.warning("openWakeWord ошибка инициализации: %s", exc)
            return False

    def _try_porcupine(self):
        try:
            import pvporcupine
            keywords = self.wake_word
            self.engine = pvporcupine.create(keywords=[keywords],
                                             sensitivities=[self.sensitivity])
            self.engine_name = "porcupine"
            log.info("Wake word engine: Porcupine")
        except ImportError:
            log.info("Wake word engine: energy-based (запасной)")

    def process_frame(self, audio_frame: bytes) -> bool:
        """Обрабатывает фрейм аудио. Возвращает True при обнаружении."""
        if self.engine_name == "openwakeword" and self.engine:
            import numpy as np
            chunk = np.frombuffer(audio_frame, dtype=np.int16)
            # predict() принимает произвольную длину и буферизует внутри
            scores = self.engine.predict(chunk)
            if isinstance(scores, dict):
                return any(v >= self.sensitivity for v in scores.values())
            return bool(scores)

        if self.engine_name == "porcupine" and self.engine:
            pcm = struct.unpack_from("<" + "h" * (len(audio_frame) // 2), audio_frame)
            result = self.engine.process(pcm)
            return result >= 0

        # Простой энергетический детектор
        samples = struct.unpack(f"<{len(audio_frame)//2}h", audio_frame)
        energy = sum(abs(s) for s in samples) / max(len(samples), 1)
        return energy > 500

    def close(self):
        if self.engine_name == "porcupine" and self.engine:
            self.engine.delete()


class Listener:
    def __init__(self, room: str, device_index: int = None):
        self.room = room
        self.running = True
        # MQTT
        self.mqtt = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=f"nora-listener-{room}")
        self.room_signal = RoomSignal(self.mqtt, room)
        # A burst of noise or an unrelated built-in wake word must never start
        # a room recording. Use the console client if there is no local model.
        self.wake_word_engine = WakeWordEngine(require_model=self.room_signal.enabled)
        self.mqtt.on_connect = self._on_connect
        self.audio = pyaudio.PyAudio()
        self.device_index = device_index
        self.mqtt.connect(MQTT_BROKER, MQTT_PORT, 60)
        self.mqtt.loop_start()
        self.room_signal.start()

    def _on_connect(self, client, userdata, flags, reason_code, properties):
        if not reason_code.is_failure:
            self.room_signal.online()

    def listen_loop(self):
        """Постоянно слушает микрофон, ищет wake word."""
        stream = self.audio.open(
            format=pyaudio.paInt16,
            channels=1,
            rate=SAMPLE_RATE,
            input=True,
            input_device_index=self.device_index,
            frames_per_buffer=CHUNK,
        )

        log.info("Listener [%s] запущен. Жду '%s'...", self.room,
                 self.wake_word_engine.wake_word)

        try:
            while self.running:
                try:
                    data = stream.read(CHUNK, exception_on_overflow=False)
                    if self.wake_word_engine.process_frame(data):
                        log.info("Wake word detected in %s!", self.room)
                        self._on_wake_word(stream)
                except Exception as exc:
                    log.error("Ошибка в цикле слушателя: %s", exc)
                    time.sleep(0.1)
        finally:
            stream.close()

    def _on_wake_word(self, stream):
        """Wake word услышан — записываем команду."""
        if not self.room_signal.listening():
            return
        if not self.room_signal.enabled:
            self.mqtt.publish(MQTT_TOPIC_WAKE, self.room)

        # Reuse the same input so the detector does not build up stale frames
        # while another recording stream is reading the microphone.
        frames = []
        for _ in range(0, int(SAMPLE_RATE / CHUNK * RECORD_SECONDS)):
            frames.append(stream.read(CHUNK, exception_on_overflow=False))

        audio_data = b"".join(frames)
        if self.room_signal.enabled:
            self.room_signal.send(audio_data)
            return

        # Отправляем как JSON (с метаданными комнаты)
        payload = json.dumps({
            "room": self.room,
            "duration": RECORD_SECONDS,
            "audio": audio_data.hex(),  # Для теста; в продакшене — через бинарный топик
        })
        self.mqtt.publish(MQTT_TOPIC_COMMAND, payload)
        log.info("Команда отправлена (%d байт аудио)", len(audio_data))

    def stop(self):
        self.running = False
        self.wake_word_engine.close()
        self.room_signal.stop()
        self.mqtt.disconnect()
        self.mqtt.loop_stop()
        self.audio.terminate()


def main():
    parser = argparse.ArgumentParser(description="Nora Listener — RPi")
    parser.add_argument("--room", required=True)
    args = parser.parse_args()

    listener = Listener(room=args.room)
    try:
        listener.listen_loop()
    except KeyboardInterrupt:
        pass
    finally:
        listener.stop()


if __name__ == "__main__":
    main()
