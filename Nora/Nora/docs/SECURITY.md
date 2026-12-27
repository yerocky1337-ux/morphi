# Безопасность Норы

> Обновлено: 2026-09-23

## Секреты (.env)

Все ключи хранятся в `.env` (не в git!). Шаблон — `.env.example`.

```bash
cp .env.example .env
```

Загрузка: `core/config.py` автоматически читает `.env` через python-dotenv.

| Переменная | Что даёт |
|------------|----------|
| `ELEVENLABS_API_KEY` | TTS ElevenLabs |
| `HASS_TOKEN` | Home Assistant API |
| `MQTT_USER` / `MQTT_PASSWORD` / `MQTT_TLS` | авторизация и TLS брокера |
| `TELEGRAM_BOT_TOKEN` | Telegram-бот |
| `TELEGRAM_ALLOWED_IDS` | allowlist: через запятую, например `123456,654321` |
| `DASHBOARD_TOKEN` | доступ к веб-дашборду |

## Веб-дашборд

- Если `DASHBOARD_TOKEN` задан — **все** страницы и API требуют токен:
  - `?token=...` в URL
  - заголовок `X-Auth-Token: ...`
  - cookie после входа на `/login` (форма с паролем)
- Без токена (пустая переменная) дашборд открыт — подходит только для
  localhost. **Для доступа из сети задайте токен.**
- API без токена отвечает `401 {"error": "unauthorized"}`.

## Telegram

- `TELEGRAM_ALLOWED_IDS` — allowlist chat_id. Пусто = бот отвечает всем
  (в логе будет предупреждение).
- Как узнать свой chat_id: напишите боту, посмотрите лог
  `Telegram [123456789]: ...` — это и есть ID.

## MQTT

- `MQTT_USER`/`MQTT_PASSWORD` — авторизация на Mosquitto
  (см. docs/MQTT_PROTOCOL.md).
- `MQTT_TLS=true` — TLS-соединение (нужны сертификаты на брокере).

## Wake word / микрофоны

- Запись только после wake word (см. docs/WAKE_WORD.md).
- «Скрытый» захват без индикации не реализуется принципиально
  (см. проблемы/ПРОБЛЕМЫ.md, P1 — отклонено).

## Бэкапы

- `backups/` — авто-бэкап каждые `BACKUP_INTERVAL_HOURS` (по умолчанию 24),
  хранятся `BACKUP_KEEP` последних копий (по умолчанию 14).
- В бэкап попадает вся память: brain.json, reminders.json, notes.json и др.
