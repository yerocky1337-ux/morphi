#!/usr/bin/env bash
# ============================================================
# deploy_client.sh — развёртывание клиента на Raspberry Pi
# Raspberry Pi OS Lite (RPi Zero 2 W)
# ============================================================
set -euo pipefail

ROOM="${1:-living_room}"
echo "=== Нора: Установка клиента для комнаты '$ROOM' ==="

# 1. Системные зависимости
sudo apt-get update
sudo apt-get install -y \
    python3 python3-pip python3-venv \
    portaudio19-dev \
    pulseaudio pulseaudio-module-jack \
    alsa-utils \
    git curl wget \
    snapclient

# 2. Настройка Snapcast-клиента (подключается к серверу)
SNAPSERVER="${SNAPSERVER:-nora-server.local}"
sudo snapclient --host "$SNAPSERVER" --port 1704 &

# 3. Автозапуск Snapcast
sudo systemctl enable snapclient
sudo systemctl start snapclient

# 4. Python-окружение
python3 -m venv /opt/nora-client/venv
source /opt/nora-client/venv/bin/activate
pip install --upgrade pip
pip install paho-mqtt pyaudio

# 5. Настройка аудио-устройств
echo "Проверка микрофона..."
arecord -l || echo "Микрофон не найден. Подключите USB-микрофон."
echo "Проверка динамиков (3.5 мм jack)..."
aplay -l || echo "Динамики не найдены."

# 6. Systemd-сервис
cat > /etc/systemd/system/nora-client.service << 'SERVICEEOF'
[Unit]
Description=Nora Client (RPi)
After=network.target

[Service]
Type=simple
User=pi
WorkingDirectory=/opt/nora-client
ExecStart=/opt/nora-client/venv/bin/python /opt/nora-client/nora_client.py --room ROOM_PLACEHOLDER
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
SERVICEEOF

sed -i "s/ROOM_PLACEHOLDER/$ROOM/" /etc/systemd/system/nora-client.service

sudo systemctl daemon-reload
sudo systemctl enable nora-client

echo "=== Клиент '$ROOM' развёрнут ==="
echo "Запуск: sudo systemctl start nora-client"
echo "Просмотр логов: sudo journalctl -u nora-client -f"