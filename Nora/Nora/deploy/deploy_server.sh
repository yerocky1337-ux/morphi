#!/usr/bin/env bash
# ============================================================
# deploy_server.sh — развёртывание сервера Нора на Mac G5
# Debian Linux (ppc64el / powerpc)
# ============================================================
set -euo pipefail

echo "=== Нора: Установка сервера (Mac G5 / Debian ppc64) ==="

# 1. Системные зависимости
sudo apt-get update
sudo apt-get install -y \
    python3 python3-pip python3-venv \
    mosquitto mosquitto-clients \
    snapserver snapclient \
    ffmpeg \
    portaudio19-dev \
    git curl wget \
    build-essential \
    libopenblas-dev  # Для Whisper на PowerPC

# 2. Mosquitto (MQTT брокер)
sudo systemctl enable mosquitto
sudo systemctl start mosquitto
echo "Mosquitto запущен."

# 3. Snapcast-сервер
sudo systemctl enable snapserver
sudo systemctl start snapserver
echo "SnapServer запущен."

# 4. Python-окружение
python3 -m venv /opt/nora/venv
source /opt/nora/venv/bin/activate
pip install --upgrade pip

# Устанавливаем зависимости (с core ML флагом)
export WHISPER_CUDA=0  # На PowerPC только CPU
pip install -r /opt/nora/requirements.txt

# 5. Ollama (через официальный скрипт или сборка под ppc64)
if ! command -v ollama &> /dev/null; then
    echo "Ollama требуется установить вручную под ppc64."
    echo "См. https://github.com/ollama/ollama"
    echo "Или используйте альтернативу: llama.cpp"
fi

# 6. Копируем проект
mkdir -p /opt/nora
cp -r ../Nora/* /opt/nora/
cp config.py /opt/nora/

# 7. Systemd-сервис
cat > /etc/systemd/system/nora.service << 'SERVICEEOF'
[Unit]
Description=Nora AI Assistant Server
After=mosquitto.service network.target

[Service]
Type=simple
User=nora
WorkingDirectory=/opt/nora
ExecStart=/opt/nora/venv/bin/python /opt/nora/nora_main.py --mode server
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
SERVICEEOF

sudo systemctl daemon-reload
sudo systemctl enable nora
sudo systemctl start nora

echo "=== Сервер Нора развёрнут ==="
echo "Проверка: sudo systemctl status nora"
echo "Логи: sudo journalctl -u nora -f"