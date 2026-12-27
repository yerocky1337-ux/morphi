#!/usr/bin/env bash
# ============================================================
# install.sh — установка Нора на macOS / Linux
# ============================================================
set -euo pipefail

echo "╔══════════════════════════════════════════════════╗"
echo "║       Установка Нора — Голосовой ассистент   ║"
echo "╚══════════════════════════════════════════════════╝"

# Определяем директорию
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# 1. Проверка Python
echo ""
echo "📋 Проверка системы..."
PYTHON=""
for cmd in python3 python; do
    if command -v $cmd &>/dev/null; then
        PYTHON=$cmd
        break
    fi
done
if [ -z "$PYTHON" ]; then
    echo "❌ Python не найден. Установите Python 3.10+"
    exit 1
fi
echo "✅ Python: $($PYTHON --version 2>&1)"

# 2. Создание venv
echo ""
echo "📦 Настройка виртуального окружения..."
if [ ! -d "venv" ]; then
    $PYTHON -m venv venv
    echo "✅ venv создан"
else
    echo "⏺ venv уже существует"
fi

# 3. Активация
if [[ "$OSTYPE" == "msys" || "$OSTYPE" == "win32" ]]; then
    source venv/Scripts/activate
else
    source venv/bin/activate
fi
echo "✅ venv активирован"

# 4. Установка зависимостей
echo ""
echo "📥 Установка зависимостей..."
pip install --upgrade pip
pip install -r requirements.txt 2>&1 | tail -3
echo "✅ Зависимости установлены"

# 5. Базовые зависимости
echo ""
echo "📥 Установка базовых зависимостей..."
pip install paho-mqtt requests gtts 2>&1 | tail -3

# 6. Настройка config
echo ""
echo "⚙️ Настройка..."
if [ ! -f "config.py" ]; then
    cp config.example.py config.py
    echo "✅ config.py создан. Отредактируйте его позже."
else
    echo "⏺ config.py уже существует"
fi

# 7. Права на скрипты
chmod +x nora_app.py 2>/dev/null || true
chmod +x app/*.py 2>/dev/null || true

# 8. Создание alias
SHELL_CONFIG=""
if [[ "$SHELL" == *"zsh"* ]]; then
    SHELL_CONFIG="$HOME/.zshrc"
elif [[ "$SHELL" == *"bash"* ]]; then
    SHELL_CONFIG="$HOME/.bashrc"
fi
if [ -n "$SHELL_CONFIG" ]; then
    if ! grep -q "alias nora=" "$SHELL_CONFIG" 2>/dev/null; then
        echo "alias nora='cd $SCRIPT_DIR && $SCRIPT_DIR/venv/bin/python nora_app.py'" >> "$SHELL_CONFIG"
        echo "✅ alias nora добавлен в $SHELL_CONFIG"
    fi
fi

# 9. Запуск
echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  ✅ Установка завершена!                        ║"
echo "║                                                 ║"
echo "║  Запуск:                                        ║"
echo "║    python3 nora_app.py          — графический  ║"
echo "║    python3 nora_app.py --cli    — консоль     ║"
echo "║    python3 nora_app.py --server — серверный   ║"
echo "║    nora                        — из терминала ║"
echo "║                                                 ║"
echo "║  Веб-дашборд: http://localhost:8000             ║"
echo "╚══════════════════════════════════════════════════╝"