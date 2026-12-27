#!/usr/bin/env bash
# ============================================================
# test_pipeline.sh — сквозная проверка всех компонентов
# Запускать на сервере после развёртывания
# ============================================================
set -euo pipefail

echo "=== Тестирование пайплайна Нора ==="

# 1. Проверка MQTT
echo "--- MQTT брокер ---"
if mosquitto_pub -t "nora/test" -m "ping" -r && \
   mosquitto_sub -t "nora/test" -C 1 --quiet 2>/dev/null; then
    echo "MQTT OK"
else
    echo "MQTT FAIL"
fi

# 2. Проверка Whisper (STT)
echo "--- Whisper STT ---"
python3 -c "
from nora_speech import Speech
s = Speech()
print('Whisper загружен:', s.stt_model is not None)
"

# 3. Проверка NLU
echo "--- NLU ---"
python3 -c "
from nora_nlu import NLU
from nora_brain import Brain
b = Brain()
nlu = NLU(b)
tests = ['включи свет', 'расскажи шутку', 'сколько времени', 'найди рецепт борща']
for t in tests:
    r = nlu.parse(t)
    print(f'  {t:30s} → {r[\"intent\"]:20s} (conf={r[\"confidence\"]:.2f})')
"

# 4. Проверка навыков
echo "--- Навыки ---"
python3 -c "
from nora_brain import Brain
from nora_executor import Executor
b = Brain()
e = Executor(b)
tests = {'joke': '', 'time': '', 'date': ''}
for intent in tests:
    result = e.execute({'intent': intent, 'confidence': 0.9})
    print(f'  {intent}: {result[:60]}...')
"

# 5. Проверка Ollama
echo "--- Ollama ---"
if curl -s "$OLLAMA_HOST/api/tags" > /dev/null 2>&1; then
    echo "Ollama OK"
else
    echo "Ollama недоступен (не критично, навыки работают)"
fi

echo "=== Тесты завершены ==="