#!/bin/bash
# Выпуск новой версии Nora Desktop: версия +1, сборка, DMG, копирование в release.
#
# Запуск:  ./release.sh            — поднять патч-версию (0.0.N → 0.0.N+1)
#          ./release.sh 0.1.0      — задать версию явно
#
# Требует заранее написанного описания «Nora(v <версия>).md» (если нет — создаётся заглушка).

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
PLIST="$ROOT/Resources/Info.plist"
RELEASE="$ROOT/release"

CUR="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST")"

if [ "${1:-}" != "" ]; then
    NEW="$1"
else
    MAJ="${CUR%%.*}"
    REST="${CUR#*.}"
    MIN="${REST%%.*}"
    PAT="${REST#*.}"
    NEW="$MAJ.$MIN.$((PAT + 1))"
fi

"$ROOT/developer-preview.sh" --require-tested "$NEW"

echo "Версия: $CUR → $NEW"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $NEW" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEW" "$PLIST"

NOTES="$ROOT/Nora(v $NEW).md"
if [ ! -f "$NOTES" ]; then
    printf '# Nora Desktop — версия %s (альфа)\n\nДата: %s. Предыдущая версия: %s.\n\n## Изменения\n\n- (заполните)\n' \
        "$NEW" "$(date '+%-d %B %Y')" "$CUR" > "$NOTES"
    echo "  создана заготовка описания: $(basename "$NOTES")"
fi

"$ROOT/make-dmg.sh"

# Сохранить исходники именно этой версии перед публикацией обновления.
"$ROOT/backup.sh" "$NEW"

mkdir -p "$RELEASE"
cp -f "$ROOT/Nora Desktop $NEW.dmg" "$RELEASE/Nora Desktop $NEW.dmg"
cp -f "$NOTES" "$RELEASE/Nora Desktop $NEW.md"
# Тот же образ с понятным именем: он подходит для macOS 12 Monterey и новее, Intel и Apple Silicon.
cp -f "$ROOT/Nora Desktop $NEW.dmg" "$RELEASE/Nora Desktop $NEW — macOS 12 и новее.dmg"

# Автообновление: выложить в iCloud Drive/Nora/Обновления (если iCloud и ключ есть).
if [[ "${NORA_LOCAL_RELEASE:-0}" == 1 ]]; then
    echo "  Локальный выпуск. Публикация в iCloud отключена."
else
    "$ROOT/publish-update.sh" || {
        echo "  Локальный DMG готов. Публикация в iCloud не удалась." >&2
        exit 1
    }
fi

echo
echo "Релиз $NEW готов:"
ls -1 "$RELEASE" | grep "$NEW" | sed 's/^/  /'
