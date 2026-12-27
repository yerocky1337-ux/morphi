#!/bin/bash
# Настоящая подпись Apple и нотаризация — чтобы приложение открывалось
# на любом Mac обычным двойным щелчком, совсем без предупреждений.
#
# ВНИМАНИЕ: этот скрипт НЕ ПРОВЕРЕН — на этом Mac нет сертификата разработчика.
# Он написан заранее, чтобы после получения учётной записи всё делалось одной командой.
#
# Что нужно:
#   1. Учётная запись разработчика Apple (платная, 99 $ в год): developer.apple.com
#   2. Сертификат «Developer ID Application» — добавить в связку ключей
#   3. Один раз сохранить доступ для нотаризации:
#      xcrun notarytool store-credentials "nora-notary" \
#          --apple-id <ваш Apple ID> --team-id <Team ID> --password <пароль приложения>
#
# Запуск:  ./make-signed-release.sh
# Итог:    подписанный и нотаризованный «Nora Desktop <версия>.dmg»

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
APP="$ROOT/Nora Desktop.app"
DMG="$ROOT/Nora Desktop $VERSION.dmg"
PROFILE="${NORA_NOTARY_PROFILE:-nora-notary}"

echo "Версия: $VERSION"
echo

echo "[1/5] Ищу сертификат разработчика"
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | grep "Developer ID Application" | head -1 | sed 's/.*"\(.*\)"/\1/')"
if [ -z "$IDENTITY" ]; then
    cat <<'TEXT'

Сертификата «Developer ID Application» нет.

Без него macOS будет предупреждать при первом запуске на другом Mac — это правило
системы, а не приложения. Подпись ad-hoc это предупреждение не убирает.

Что даёт сертификат: приложение открывается двойным щелчком на любом Mac,
без «неизвестного разработчика» и без снятия карантина.

Пока сертификата нет, пользуйтесь переносом через ./make-transfer.sh —
там запускатель, который решает всё одним двойным щелчком.

TEXT
    exit 1
fi
echo "  нашёл: $IDENTITY"

echo "[2/5] Собираю приложение"
"$ROOT/build.sh"

echo "[3/5] Подписываю сертификатом"
# Порядок важен: сначала вложенный фреймворк, потом само приложение.
codesign --force --options runtime --timestamp \
    --sign "$IDENTITY" "$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "  подписано"

echo "[4/5] Собираю образ"
STAGE="$ROOT/build/signed"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Программы"
hdiutil create -volname "Nora Desktop" -srcfolder "$STAGE" \
    -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
echo "  образ готов"

echo "[5/5] Отправляю на нотаризацию (может занять несколько минут)"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo
echo "Готово: $DMG"
echo "Проверка: spctl -a -vvv -t install \"$DMG\" — должно быть accepted"
