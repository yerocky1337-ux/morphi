#!/usr/bin/env python3
"""Замена сервера Норы для проверки связи по MQTT.

Слушает тему команд, отвечает в тему ответов — то же самое делает настоящая
Нора в режиме `--server` (см. core/nora_main.py и темы в core/config.py).

Запуск:
    python3 Tools/mqtt_test_peer.py <брокер> <порт> <тема-команд> <тема-ответов> <секунды>

Например:
    python3 Tools/mqtt_test_peer.py test.mosquitto.org 1883 nora/command nora/response 30

Нужен пакет paho-mqtt (pip3 install paho-mqtt).
"""

import sys
import time

import paho.mqtt.client as mqtt

HOST = sys.argv[1] if len(sys.argv) > 1 else "localhost"
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 1883
CMD_TOPIC = sys.argv[3] if len(sys.argv) > 3 else "nora/command"
RESP_TOPIC = sys.argv[4] if len(sys.argv) > 4 else "nora/response"
SECONDS = float(sys.argv[5]) if len(sys.argv) > 5 else 30.0


def on_connect(client, userdata, flags, reason_code, properties=None):
    print(f"подключено к {HOST}:{PORT}, код {reason_code}", flush=True)
    client.subscribe(CMD_TOPIC, qos=0)
    print(f"слушаю тему {CMD_TOPIC}", flush=True)


def on_message(client, userdata, message):
    text = message.payload.decode("utf-8", "replace")
    print(f"получена команда: {text}", flush=True)
    reply = f"Нора приняла команду: {text}"
    client.publish(RESP_TOPIC, reply, qos=0)
    print(f"отправлен ответ: {reply}", flush=True)


def main():
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="nora-test-server")
    client.on_connect = on_connect
    client.on_message = on_message
    try:
        client.connect(HOST, PORT, keepalive=30)
    except OSError as error:
        print(f"не удалось подключиться: {error}", flush=True)
        return 1
    client.loop_start()
    try:
        time.sleep(SECONDS)
    finally:
        client.loop_stop()
        client.disconnect()
    print("замена сервера Норы закончила работу", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
