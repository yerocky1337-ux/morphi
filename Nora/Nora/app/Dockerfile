#!/usr/bin/env bash
# ============================================================
# Dockerfile — контейнер для сервера Нора
# ============================================================

FROM python:3.11-slim

WORKDIR /nora

# Системные зависимости
RUN apt-get update && apt-get install -y --no-install-recommends \
    git ffmpeg portaudio19-dev build-essential \
    && rm -rf /var/lib/apt/lists/*

# Копируем проект
COPY . .

# Установка зависимостей
RUN pip install --upgrade pip && \
    pip install -r requirements.txt && \
    pip install paho-mqtt requests gtts

# Настройка
RUN cp config.example.py config.py 2>/dev/null || true

# Точка входа
CMD ["python", "nora_app.py", "--server"]

EXPOSE 5000
EXPOSE 8000