# MQTT-протокол Норы

> Брокер: Mosquitto. Топики фиксированы в `core/config.py`.
> Безопасность: включите `MQTT_TLS=true`, `MQTT_USER`, `MQTT_PASSWORD` в `.env`.

## Топики

| Топик | Направление | Payload | Описание |
|-------|-------------|---------|----------|
| `nora/wake` | клиент → сервер | `"<комната>"` | Wake word пойман в комнате X. Сервер запоминает, где пользователь |
| `nora/command` | клиент → сервер | `"<текст>"` **или** JSON `{"text": "...", "room": "кухня"}` | Голосовая команда после STT на клиенте |
| `nora/response/<room>` | сервер → клиенты | текст или аудио-байты | Ответ Норы (текстовый fallback, если Snapcast недоступен) |
| `nora/location` | датчики → сервер | JSON от ESP32/RPi | События присутствия (BLE/RSSI/mmWave) |

## Примеры

### Wake word (гостиная)
```
PUBLISH nora/wake "гостиная"
```

### Команда (простая)
```
PUBLISH nora/command "включи свет на кухне"
```

### Команда (JSON, рекомендованный формат)
```json
PUBLISH nora/command {"text": "какая погода", "room": "кухня"}
```

### Ответ в комнату
```
PUBLISH nora/response/кухня "Сейчас +18, облачно."
```

### Событие присутствия (ESP32 BLE-маячок)
```json
PUBLISH nora/location {"type": "ble", "beacon": "phone-alex", "room": "спальня", "rssi": -58}
```

## Настройка Mosquitto с авторизацией

`/etc/mosquitto/conf.d/nora.conf`:
```
listener 1883 0.0.0.0
allow_anonymous false
password_file /etc/mosquitto/passwd

# TLS (рекомендуется):
# listener 8883 0.0.0.0
# certfile /etc/mosquitto/certs/server.crt
# keyfile  /etc/mosquitto/certs/server.key
```

```bash
mosquitto_passwd -c /etc/mosquitto/passwd nora
```

В `.env`:
```
MQTT_USER=nora
MQTT_PASSWORD=секрет
MQTT_TLS=false        # true, если настроен 8883 + сертификаты
```

## Аудио

Голосовые ответы идут не через MQTT, а через **Snapcast** (порт 1704):
сервер пишет wav в pipe `/tmp/nora_tts_<room>.wav`, snapclient в комнате
воспроизводит синхронно. MQTT `nora/response/<room>` — текстовый fallback.
