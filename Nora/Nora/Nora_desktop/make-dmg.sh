#!/bin/bash
# Сборка установочного образа Nora Desktop: приложение + ярлык «Программы».
#
# Запуск:  ./make-dmg.sh
# Итог:    ./Nora Desktop <версия>.dmg
#
# Приложение собирается заново через build.sh, поэтому отдельно его собирать не нужно.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/Nora Desktop.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
DMG="$ROOT/Nora Desktop $VERSION.dmg"
STAGE="$ROOT/build/dmg"
VOLUME="Nora Desktop"

echo "Версия: $VERSION"

echo "[1/4] Сборка приложения"
"$ROOT/build.sh"

echo "[2/4] Подготовка содержимого образа"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Программы"

echo "[3/4] Создание образа"
if ! hdiutil create \
    -volname "$VOLUME" \
    -srcfolder "$STAGE" \
    -fs HFS+ \
    -format UDZO \
    -ov "$DMG" >/dev/null; then
    RAW="$ROOT/build/dmg-uncompressed.dmg"
    rm -f "$RAW"
    hdiutil makehybrid -hfs -hfs-volume-name "$VOLUME" -o "$RAW" "$STAGE" >/dev/null
    hdiutil convert "$RAW" -format UDZO -ov -o "$DMG" >/dev/null
    rm -f "$RAW"
fi

echo "[4/4] Проверка образа"
hdiutil verify "$DMG" >/dev/null
echo "  образ целый"

rm -rf "$STAGE"

echo
echo "Готово: $DMG"
echo "Размер: $(du -h "$DMG" | cut -f1)"
echo
echo "Как поставить: открыть образ, перетащить «Nora Desktop» в «Программы»."
echo "Первый запуск на чужом Mac — правой кнопкой → «Открыть» (см. КАК-ЗАПУСТИТЬ.md)."
