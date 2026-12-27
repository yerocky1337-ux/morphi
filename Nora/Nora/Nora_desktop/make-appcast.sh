#!/bin/bash
# Список обновлений для автообновления: appcast.xml с подписью.
#
# Запуск:  ./make-appcast.sh [базовый-адрес]
# Итог:    ./release/appcast.xml и образ рядом с ним.
#
# Базовый адрес — это папка на сайте, куда вы выложите содержимое ./release.
# По умолчанию берётся https://example.com/nora/ — ЗАМЕНИТЕ на свой.
# Тот же адрес должен стоять в Resources/Info.plist (SUFeedURL), к нему
# приложение добавляет «appcast.xml».
#
# Закрытый ключ подписи (EdDSA) лежит в связке ключей под именем nora:
# он создаётся один раз командой  ./Tools/sparkle/generate_keys --account nora
# Открытый ключ записан в Resources/Info.plist (SUPublicEDKey).
# Без закрытого ключа подписать обновление нельзя — в этом и защита.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
TOOLS="$ROOT/Tools/sparkle"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
RELEASE="$ROOT/release"
DMG="$ROOT/Nora Desktop $VERSION.dmg"
NOTES="$ROOT/Nora(v $VERSION).md"
ACCOUNT=nora
# Закрытый ключ подписи. Файл важнее связки ключей: связка может не отдать ключ
# без окна доступа, а выпуск тогда срывается. Свой путь — через NORA_SIGN_KEY.
SIGN_KEY="${NORA_SIGN_KEY:-$HOME/.nora/sparkle_ed_key}"
BASE="${1:-https://example.com/nora/}"

echo "Версия: $VERSION"
echo "Адрес:  $BASE"

if [ ! -x "$TOOLS/generate_appcast" ]; then
    echo "Нет инструментов Sparkle в $TOOLS"
    exit 1
fi
if [ ! -f "$DMG" ]; then
    echo "Нет образа «Nora Desktop $VERSION.dmg» — сначала соберите: ./make-dmg.sh"
    exit 1
fi

echo "[1/3] Готовлю папку раздачи"
mkdir -p "$RELEASE"
rm -f "$RELEASE/appcast.xml"
cp -f "$DMG" "$RELEASE/"
if [ -f "$NOTES" ]; then
    # generate_appcast берёт описание изменений из файла с тем же именем, что и образ.
    cp -f "$NOTES" "$RELEASE/Nora Desktop $VERSION.md"
    echo "  описание изменений «$(basename "$NOTES")» приложено"
fi

KEY_ARGS=(--account "$ACCOUNT")
if [ -f "$SIGN_KEY" ]; then
    KEY_ARGS=(--ed-key-file "$SIGN_KEY")
    echo "  ключ подписи: файл $SIGN_KEY"
else
    echo "  ключ подписи: связка ключей, запись «${ACCOUNT}»"
fi

echo "[2/3] Считаю подпись и составляю список обновлений"
"$TOOLS/generate_appcast" \
    "${KEY_ARGS[@]}" \
    --download-url-prefix "$BASE" \
    --embed-release-notes \
    -o "$RELEASE/appcast.xml" "$RELEASE"

echo "[3/3] Проверка списка"
ITEMS="$(grep -c "<item>" "$RELEASE/appcast.xml" || true)"
SIGS="$(grep -c "sparkle:edSignature" "$RELEASE/appcast.xml" || true)"
echo "  записей в списке: $ITEMS, подписей: $SIGS"
if [ "$ITEMS" -lt 1 ] || [ "$SIGS" -lt 1 ]; then
    echo "Список пустой или без подписи — проверьте ключ подписи."
    exit 1
fi

echo
echo "Готово: $RELEASE"
echo
echo "Что выложить на сайт (все файлы из папки release):"
ls -1 "$RELEASE" | sed 's/^/  /'
echo
echo "Адрес списка обновлений получится: ${BASE}appcast.xml"
echo "Он же должен быть указан в приложении: «Устройство» → «Обновления»."
