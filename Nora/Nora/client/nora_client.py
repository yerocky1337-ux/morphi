#!/usr/bin/env python3
"""Nora Client — для Raspberry Pi Zero 2 W («Уши и голос»).

Слушает wake word, записывает команду, отправляет на сервер,
воспроизводит ответ.

Запуск:
  python3 nora_client.py --room living_room
"""

import argparse
import logging
import os
import socket
import struct
import tempfile
import threading
from pathlib import Path

import paho.mqtt.client as mqtt
import pyaudio

if __package__:
    from .nora_room import RoomSignal, broker_port
else:
    from nora_room import RoomSignal, broker_port

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
log = logging.getLogger("nora-client")

# ─── Конфигурация ───────────────────────────────────────────────

MQTT_BROKER = os.getenv("MQTT_BROKER", "nora-server.local")
MQTT_PORT = broker_port()
MQTT_TOPIC_COMMAND = "nora/command"
MQTT_TOPIC_RESPONSE = "nora/response"
MQTT_TOPIC_WAKE = "nora/wake"
MQTT_TOPIC_LOCATION = "nora/location"
WAKE_WORD = "нора"
SAMPLE_RATE = 16000
CHANNELS = 1
SAMPLE_WIDTH = 2  # 16-bit
CHUNK = 1024
RECORD_SECONDS = 5
SILENCE_THRESHOLD = 500
LISTEN_TIMEOUT = 10

# ─── Wake Word Detection ────────────────────────────────────────

class WakeWordDetector:
    def __init__(self):
        self.listening = False
        self._running = True

    def detect(self, audio_data: bytes) -> bool:
        """Простая энергетическая детекция + проверка.
        Для продакшена используйте openWakeWord или Porcupine."""
        # Энергетический порог: если звук есть — считаем, что это речь
        samples = struct.unpack(f"<{len(audio_data)//2}h", audio_data)
        energy = sum(abs(s) for s in samples) / len(samples)
        return energy > SILENCE_THRESHOLD * 3


# ─── Аудио-захват ───────────────────────────────────────────────

class AudioCapture:
    def __init__(self, device_index: int = None):
        self.p = pyaudio.PyAudio()
        self.device_index = device_index
        self.stream = None

    def open_stream(self, callback=None):
        self.stream = self.p.open(
            format=pyaudio.paInt16,
            channels=CHANNELS,
            rate=SAMPLE_RATE,
            input=True,
            input_device_index=self.device_index,
            frames_per_buffer=CHUNK,
            stream_callback=callback,
        )
        return self.stream

    def record(self, duration: int = RECORD_SECONDS) -> bytes:
        """Записывает аудио заданной длительности."""
        frames = []
        stream = self.p.open(
            format=pyaudio.paInt16,
            channels=CHANNELS,
            rate=SAMPLE_RATE,
            input=True,
            input_device_index=self.device_index,
            frames_per_buffer=CHUNK,
        )
        try:
            for _ in range(0, int(SAMPLE_RATE / CHUNK * duration)):
                data = stream.read(CHUNK, exception_on_overflow=False)
                frames.append(data)
        finally:
            stream.close()
        return b"".join(frames)

    def close(self):
        if self.stream:
            self.stream.close()
        self.p.terminate()


# ─── Аудио-воспроизведение ─────────────────────────────────────

class AudioPlayer:
    def __init__(self, device_index: int = None):
        self.p = pyaudio.PyAudio()
        self.device_index = device_index

    def play(self, audio_bytes: bytes):
        stream = self.p.open(
            format=pyaudio.paInt16,
            channels=CHANNELS,
            rate=SAMPLE_RATE,
            output=True,
            output_device_index=self.device_index,
        )
        stream.write(audio_bytes)
        stream.stop_stream()
        stream.close()

    def close(self):
        self.p.terminate()


# ─── Snapcast-клиент ───────────────────────────────────────────

class SnapcastPlayer:
    def __init__(self, server_host: str = "nora-server.local", port: int = 1704):
        self.server_host = server_host
        self.port = port
        self.sock = None

    def play_wav(self, wav_path: Path):
        """Отправляет WAV-файл на Snapcast-сервер через TCP."""
        try:
            self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            self.sock.connect((self.server_host, self.port))
            wav_data = wav_path.read_bytes()
            # Простейший протокол: размер + данные
            self.sock.sendall(struct.pack(">I", len(wav_data)))
            self.sock.sendall(wav_data)
            log.info("Отправлено %d байт на Snapcast", len(wav_data))
        except Exception as exc:
            log.error("Snapcast ошибка: %s", exc)
        finally:
            if self.sock:
                self.sock.close()

    def play(self, audio_bytes: bytes):
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f:
            f.write(audio_bytes)
            tmp = Path(f.name)
        try:
            self.play_wav(tmp)
        finally:
            tmp.unlink(missing_ok=True)


# ─── Клиент ─────────────────────────────────────────────────────

class NoraClient:
    def __init__(self, room: str = "unknown"):
        self.room = room
        self.hostname = socket.gethostname()
        self.running = True

        # MQTT
        self.mqtt_client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2,
                                       client_id=f"nora-client-{room}-{os.getpid()}")
        self.room_signal = RoomSignal(self.mqtt_client, room)
        self.mqtt_client.on_connect = self._on_connect
        self.mqtt_client.on_message = self._on_message

        # Аудио
        self.audio_capture = AudioCapture()
        self.audio_player = AudioPlayer()
        self.wake_detector = WakeWordDetector()

    def _on_connect(self, client, userdata, flags, reason_code, properties):
        if reason_code.is_failure:
            return
        if self.room_signal.enabled:
            self.room_signal.online()
            return
        # Подписываемся на ответы для нашей комнаты
        client.subscribe(f"{MQTT_TOPIC_RESPONSE}/{self.room}")

    def _on_message(self, client, userdata, msg):
        payload = msg.payload
        log.info("Получен ответ для %s (%d байт)", self.room, len(payload))

        if len(payload) > 100:
            # Это аудио-данные
            threading.Thread(target=self.audio_player.play, args=(payload,), daemon=True).start()
        else:
            text = payload.decode("utf-8", errors="replace")
            if text == "text_response":
                log.info("Сервер отправил текстовый ответ (аудио не готово)")
            else:
                log.info("Ответ текстом: %s", text)

    def start_listening(self):
        """Manual activation. Do not open the microphone until Enter."""
        log.info("Нора-клиент [%s] запущен.", self.room)
        self.mqtt_client.connect(MQTT_BROKER, MQTT_PORT, 60)
        self.mqtt_client.loop_start()
        self.room_signal.start()

        try:
            while self.running:
                try:
                    input("Нажмите Enter для активации комнаты. ")
                except EOFError:
                    break
                if self.running:
                    self._handle_wake_word()

        except KeyboardInterrupt:
            pass
        finally:
            self.room_signal.stop()
            self.mqtt_client.disconnect()
            self.mqtt_client.loop_stop()
            self.audio_capture.close()
            self.audio_player.close()

    def _handle_wake_word(self):
        if not self.room_signal.listening():
            return
        if not self.room_signal.enabled:
            self.mqtt_client.publish(MQTT_TOPIC_WAKE, self.room)

        # Записываем команду
        audio_data = self.audio_capture.record(duration=RECORD_SECONDS)
        log.info("Записано %d байт", len(audio_data))

        # Отправляем на сервер
        if self.room_signal.enabled:
            self.room_signal.send(audio_data)
            return
        self.mqtt_client.publish(MQTT_TOPIC_COMMAND, audio_data)
        self.mqtt_client.publish(MQTT_TOPIC_LOCATION, self.room)

    def stop(self):
        self.running = False


def main():
    parser = argparse.ArgumentParser(description="Nora Client — RPi Zero 2 W")
    parser.add_argument("--room", required=os.getenv("NORA_HOME_MQTT") == "1", default="living_room",
                       help="Название комнаты (living_room, kitchen, bedroom...)")
    args = parser.parse_args()

    client = NoraClient(room=args.room)

    try:
        client.start_listening()
    except KeyboardInterrupt:
        pass
    log.info("Клиент остановлен.")


if __name__ == "__main__":
    main()
