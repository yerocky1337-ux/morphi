# Nora — Конфигурация по умолчанию; секреты читаются из окружения/.env
import os

# Секреты загружаются из .env (python-dotenv), если файл есть рядом с проектом
try:
    from dotenv import load_dotenv
    from pathlib import Path as _P
    # Ищем .env в корне проекта (на два уровня выше core/)
    _root = _P(__file__).resolve().parent.parent
    load_dotenv(_root / ".env")
    load_dotenv()  # и в текущей папке
except ImportError:
    pass  # python-dotenv не установлен — работаем с переменными окружения

SERVER_HOST = "127.0.0.1"
SERVER_PORT = int(os.getenv("Nora_PORT", "8765"))

MQTT_BROKER = os.getenv("MQTT_BROKER", "localhost")
MQTT_PORT = int(os.getenv("MQTT_PORT", "8883"))
# Безопасность MQTT: TLS + логин/пароль (настраиваются на брокере Mosquitto)
MQTT_TLS = os.getenv("MQTT_TLS", "true").lower() in ("1", "true", "yes", "on")
MQTT_USER = os.getenv("MQTT_USER", "")
MQTT_PASSWORD = os.getenv("MQTT_PASSWORD", "")
MQTT_TOPIC_COMMAND = "nora/command"
MQTT_TOPIC_RESPONSE = "nora/response"
MQTT_TOPIC_LOCATION = "nora/location"
MQTT_TOPIC_WAKE = "nora/wake"

STT_MODEL_SIZE = os.getenv("STT_MODEL", "small")
STT_DEVICE = os.getenv("STT_DEVICE", "cpu")
STT_LANGUAGE = os.getenv("STT_LANG", "ru")
WAKE_WORD = "нора"

TTS_ENGINE = os.getenv("TTS_ENGINE", "gtts")
ELEVENLABS_API_KEY = os.getenv("ELEVENLABS_API_KEY", "")
ELEVENLABS_VOICE_ID = os.getenv("ELEVENLABS_VOICE_ID", "")
ELEVENLABS_MODEL = "eleven_multilingual_v2"

OLLAMA_HOST = os.getenv("OLLAMA_HOST", "http://localhost:11434")
OLLAMA_MODEL = os.getenv("OLLAMA_MODEL", "llama3.1")
LLM_CONTEXT_SIZE = 4096

SNAPSERVER_HOST = os.getenv("SNAPSERVER_HOST", "localhost")
SNAPSERVER_PORT = int(os.getenv("SNAPSERVER_PORT", "1704"))

HASS_HOST = os.getenv("HASS_HOST", "http://localhost:8123")
HASS_TOKEN = os.getenv("HASS_TOKEN", "")

BRAIN_FILE = "brain.json"
MAX_MEMORY_ITEMS = 500

# ─── Безопасность ──────────────────────────────────────────────
# Telegram: токен бота и allowlist user_id (через запятую)
TELEGRAM_BOT_TOKEN = os.getenv("TELEGRAM_BOT_TOKEN", "")
_owner_id = os.getenv("TELEGRAM_OWNER_ID", "").strip()
TELEGRAM_OWNER_ID = int(_owner_id) if _owner_id.isdecimal() else None
TELEGRAM_ALLOWED_IDS = [int(x) for x in os.getenv("TELEGRAM_ALLOWED_IDS", "").split(",") if x.strip().isdecimal()]

# REST API: обязательный токен доступа
DASHBOARD_TOKEN = os.getenv("DASHBOARD_TOKEN", "")
DASHBOARD_PORT = int(os.getenv("DASHBOARD_PORT", "5000"))

# ─── TTS-кэш ───────────────────────────────────────────────────
TTS_CACHE_DIR = os.getenv("TTS_CACHE_DIR", "tts_cache")
TTS_CACHE_ENABLED = os.getenv("TTS_CACHE_ENABLED", "true").lower() in ("1", "true", "yes", "on")

# ─── Бэкап ─────────────────────────────────────────────────────
BACKUP_DIR = os.getenv("BACKUP_DIR", "backups")
BACKUP_KEEP = int(os.getenv("BACKUP_KEEP", "14"))          # сколько копий хранить
BACKUP_INTERVAL_HOURS = int(os.getenv("BACKUP_INTERVAL_HOURS", "24"))

# ─── Логи ──────────────────────────────────────────────────────
LOG_DIR = os.getenv("LOG_DIR", "logs")
LOG_MAX_BYTES = int(os.getenv("LOG_MAX_BYTES", str(2 * 1024 * 1024)))
LOG_BACKUP_COUNT = int(os.getenv("LOG_BACKUP_COUNT", "5"))

# ─── Музыка (Mopidy/MPD) ───────────────────────────────────────
MOPIDY_URL = os.getenv("MOPIDY_URL", "http://localhost:6680")
MPD_HOST = os.getenv("MPD_HOST", "localhost")
MPD_PORT = int(os.getenv("MPD_PORT", "6600"))

# ─── Календарь (CalDAV) ────────────────────────────────────────
CALDAV_URL = os.getenv("CALDAV_URL", "")
CALDAV_USER = os.getenv("CALDAV_USER", "")
CALDAV_PASSWORD = os.getenv("CALDAV_PASSWORD", "")

# ─── Wake word (openWakeWord) ──────────────────────────────────
WAKE_WORD_MODEL = os.getenv("WAKE_WORD_MODEL", "")
