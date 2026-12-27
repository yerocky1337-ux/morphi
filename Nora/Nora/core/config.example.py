# Nora — Конфигурация (скопируйте в config.py и заполните)
# Для ElevenLabs: https://elevenlabs.io/
# Для Ollama: устанавливается отдельно на сервере

# === СЕРВЕР ===
SERVER_HOST = "0.0.0.0"
SERVER_PORT = 8765

# === MQTT ===
MQTT_BROKER = "localhost"
MQTT_PORT = 1883
MQTT_TOPIC_COMMAND = "nora/command"
MQTT_TOPIC_RESPONSE = "nora/response"
MQTT_TOPIC_LOCATION = "nora/location"
MQTT_TOPIC_WAKE = "nora/wake"

# === РАСПОЗНАВАНИЕ РЕЧИ ===
STT_MODEL_SIZE = "small"       # tiny / base / small / medium / large
STT_DEVICE = "cpu"             # cpu или cuda
STT_LANGUAGE = "ru"
WAKE_WORD = "нора"
WAKE_WORD_MODEL = "nora_wake.onnx"  # Путь к модели wake word

# === СИНТЕЗ РЕЧИ ===
TTS_ENGINE = "elevenlabs"         # elevenlabs или gtts (offline fallback)
ELEVENLABS_API_KEY = ""           # Из личного кабинета ElevenLabs
ELEVENLABS_VOICE_ID = ""          # Голос Пола Беттани: "EXAVITQu4vrVxnwl2W6b" (оригинал) или свой
ELEVENLABS_MODEL = "eleven_multilingual_v2"

# === ИИ / NLP ===
OLLAMA_HOST = "http://localhost:11434"
OLLAMA_MODEL = "llama3.1"        # или mistral, gemma, qwen 2.5
LLM_CONTEXT_SIZE = 4096          # Размер контекста в токенах

# === Snapcast ===
SNAPSERVER_HOST = "localhost"
SNAPSERVER_PORT = 1704
SNAPSOURCE_NAME = "nora-tts"

# === УМНЫЙ ДОМ ===
HASS_HOST = "http://localhost:8123"
HASS_TOKEN = ""

# === ПАМЯТЬ ===
BRAIN_FILE = "brain.json"
MAX_MEMORY_ITEMS = 500
