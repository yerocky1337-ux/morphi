#!/bin/bash
# Собирает пакет для переноса на другой Mac.
#
# Запуск:  ./make-transfer.sh
# Итог:    «Nora Desktop <версия> для переноса.zip»
#
# Внутри — приложение, запускатель и инструкция в одной папке.
#
# Почему именно ditto: обычный zip теряет подпись и права доступа,
# после чего macOS считает приложение повреждённым. ditto сохраняет всё как есть.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
APP="$ROOT/Nora Desktop.app"
STAGE="$ROOT/build/transfer/Nora Desktop"
ZIP="$ROOT/Nora Desktop $VERSION для переноса.zip"

if [ ! -d "$APP" ]; then
    echo "Нет приложения «Nora Desktop.app» — сначала соберите: ./build.sh"
    exit 1
fi

echo "Версия: $VERSION"

echo "[1/3] Готовлю папку для переноса"
rm -rf "$ROOT/build/transfer" "$ZIP"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Nora Desktop.app"
cp "$ROOT/Запустить.command" "$STAGE/"
cp "$ROOT/КАК-ЗАПУСТИТЬ.md" "$STAGE/"
chmod +x "$STAGE/Запустить.command"
echo "  приложение, запускатель и инструкция — в одной папке"

echo "[2/3] Упаковываю без потери подписи"
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$ZIP"

echo "[3/3] Проверяю, что архив читается"
if unzip -t "$ZIP" >/dev/null 2>&1; then
    echo "  архив целый"
else
    echo "  архив повреждён — это ошибка"
    exit 1
fi

rm -rf "$ROOT/build/transfer"

echo
echo "Готово: $ZIP"
echo "Размер: $(du -h "$ZIP" | cut -f1)"
echo
echo "Как передать (важно для того, чтобы открылось без предупреждений):"
echo "  • флешка или папка по сети — приложение откроется сразу;"
echo "  • почта, мессенджер, браузер, AirDrop — macOS поставит метку «скачано"
echo "    из интернета», и первый запуск будет через запускатель или правой кнопкой."
