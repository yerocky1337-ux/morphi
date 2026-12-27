# Wake Word — «Нора»

> Обновлено: 2026-09-23. Клиент: `client/nora_listener.py` (RPi Zero 2 W).

## Приоритет движков (автовыбор)

1. **openWakeWord** — рекомендуется: бесплатно, локально, обучаемая модель
2. **Porcupine** (pvporcupine) — быстро, но русские слова почти не поддерживает
3. **Энергетический детектор** — только для отладки (срабатывает на громкий звук)

## Установка openWakeWord на RPi

```bash
pip install openwakeword onnxruntime
# при первом запуске скачаются встроенные модели:
python -c "import openwakeword; openwakeword.utils.download_models()"
```

## Кастомная модель «Нора» (русское слово)

1. Запишите 50–100 коротких образцов «нора» (1–2 сек, 16 кГц, моно, wav)
2. Обучите на https://colab.research.google.com/github/dscripka/openWakeWord/blob/main/notebooks/training_custom_wakewords.ipynb
   (или локально из репозитория openWakeWord — `automatic_model_training.py`)
3. Получите `nora.onnx` и положите на RPi, например `/home/pi/nora.onnx`
4. Укажите путь в `.env` на клиенте:

```
WAKE_WORD_MODEL=/home/pi/nora.onnx
```

`nora_listener.py` подхватит модель автоматически (движок openWakeWord).

## Порог срабатывания

В `WakeWordEngine(sensitivity=...)` — по умолчанию 0.5.
- Много ложных срабатываний → поднимите до 0.7–0.8
- Не слышит вас → снизьте до 0.3–0.4

## Запуск слушателя (RPi)

```bash
python3 client/nora_listener.py --room гостиная
```

Как systemd-сервис: см. `deploy/deploy_client.sh`.

## Важно

- Микрофон слушает постоянно, но **отправка** на сервер происходит только
  после wake word (5 секунд записи команды).
- «Скрытая» запись без индикации не реализуется принципиально (P1 в
  проблемы/ПРОБЛЕМЫ.md — отклонено).
