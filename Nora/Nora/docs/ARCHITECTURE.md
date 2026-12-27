# Архитектура Норы

> Обновлено: 2026-11-12

## Настольное приложение

[Nora Desktop](../Nora_desktop/PROJECT-MAP.md) — отдельное приложение на Swift и AppKit. Его карта включает навигацию, чат, локальное распознавание и сборку. Схема ниже описывает Python-сервер и его интеграции.

## Общая схема

```
┌─────────────────────────────────────────────────────────────┐
│                 Сервер «Мозг» (Mac G5 / любой Linux/macOS)  │
│                                                             │
│  core/nora_main.py  ← точка входа (cli / server)          │
│   ├─ core/nora_nlu.py        NLU: интенты, уверенность    │
│   ├─ core/nora_executor.py   маршрутизация: навык или LLM │
│   ├─ core/nora_skills.py     реестр 50+ навыков           │
│   ├─ core/nora_brain.py      память фактов (brain.json)   │
│   ├─ core/nora_speech.py     STT (GigaAM/Whisper) +       │
│   │                            TTS (ElevenLabs/gTTS/local   │
│   │                            + кэш tts_cache/)            │
│   └─ core/nora_automation.py планировщик автоматизаций    │
│                                                             │
│  ai/      личность, настроение, сны, память, обучение       │
│  home/    присутствие, follow-me, атмосфера, обход, эко     │
│  tasks/   напоминания, будильник, музыка, календарь, еда    │
│  comm/    telegram, контекст диалога, стрим                 │
│  system/  health, alerts, плагины, бэкап, логирование       │
│  comm/    REST-blueprint, MQTT, Telegram, контекст          │
└───────────────┬─────────────────────────────────────────────┘
                │  MQTT (Mosquitto, опц. TLS + логин/пароль)
                │  Snapcast (аудио по комнатам)
     ┌──────────┴──────────┬──────────────┬───────────────┐
     ▼                     ▼              ▼               ▼
 RPi Zero 2 W         RPi Zero 2 W    RPi Zero 2 W   Home Assistant
 (Гостиная: мик+дин)  (Кухня)        (Спальня)      умный дом
```

## Поток обработки команды

```
Голос/текст → STT (GigaAM → Whisper)
           → NLU.parse()            — интент + confidence
           → Executor.execute()     — три пути:
                1) напоминания (напомни …)
                2) навык из SKILL_REGISTRY (confidence > 0.5)
                3) LLM (Ollama) → при недоступности оффлайн-fallback
           → TTS.synthesize()       — кэш → ElevenLabs/gTTS → локальный
           → вывод (CLI / Snapcast / MQTT / Telegram / дашборд)
```

## Оффлайн-режим (graceful degradation)

| Компонент | Если недоступен |
|-----------|-----------------|
| Ollama (LLM) | `_fallback_response()`: приветствия, мысли, факты |
| ElevenLabs/gTTS | локальный TTS: pyttsx3 → espeak-ng → macOS `say` |
| Whisper/GigaAM | STT возвращает `""`, CLI-режим работает текстом |
| worldtimeapi | локальное время |
| Mopidy/MPD | понятное сообщение «не настроен» |

## Хранение данных

- `data/*.json` — память (brain, reminders, notes, profiles, …)
- `tts_cache/` — кэш синтезированных фраз (mp3/wav)
- `backups/` — авто-бэкапы (ротация, `BACKUP_KEEP` копий)
- `logs/nora.log` — логи с ротацией
- `.env` — секреты (не в git!), шаблон — `.env.example`

## Запуск

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
cp .env.example .env        # заполнить секреты
.venv/bin/python core/nora_main.py --mode cli      # консоль
.venv/bin/python core/nora_main.py --mode server   # MQTT-сервер
.venv/bin/python -m pytest tests/ -v                 # тесты
cd mini_Nora && ../.venv/bin/python mini_nora.py     # демо-дашборд, :8100
```
