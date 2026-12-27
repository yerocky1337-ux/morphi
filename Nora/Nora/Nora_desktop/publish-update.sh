#!/bin/bash
# Выкладывает собранную версию в папку обновлений iCloud Drive:
#   iCloud Drive/Nora/Обновления/Nora Desktop <версия>.dmg + latest.json
# Нора на любом вашем Mac видит новую версию, проверяет подпись (Ed25519,
# ключ ~/.nora/update_key) и ставит её сама.
# Запуск: ./publish-update.sh   (release.sh вызывает его сам)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
DMG="$ROOT/release/Nora Desktop $VERSION.dmg"
NOTES="$ROOT/release/Nora Desktop $VERSION.md"
KEY="${NORA_UPDATE_KEY:-$HOME/.nora/update_key}"
FOLDER="$HOME/Library/Mobile Documents/com~apple~CloudDocs/Nora/Обновления"

[ -f "$DMG" ] || { echo "Нет образа $DMG"; exit 1; }
[ -f "$KEY" ] || { echo "Нет ключа подписи $KEY — обновление не выложено"; exit 1; }
[ -d "$HOME/Library/Mobile Documents/com~apple~CloudDocs" ] || { echo "iCloud Drive не включён — обновление не выложено"; exit 1; }

SIGNER="$ROOT/build/nora_sign"
if [ ! -x "$SIGNER" ] || [ "$ROOT/Tools/nora_sign.swift" -nt "$SIGNER" ]; then
    mkdir -p "$ROOT/build"
    swiftc -O "$ROOT/Tools/nora_sign.swift" -o "$SIGNER"
fi
SIG="$("$SIGNER" sign "$KEY" "$DMG")"
SIZE="$(stat -f%z "$DMG")"

mkdir -p "$FOLDER"
STAGE="$(mktemp -d "$FOLDER/.nora-upload.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
cp "$DMG" "$STAGE/"
cp "$NOTES" "$STAGE/"
"$SIGNER" verify "$ROOT/Resources/Info.plist" "$STAGE/$(basename "$DMG")" "$SIG"
cmp "$DMG" "$STAGE/$(basename "$DMG")"
cmp "$NOTES" "$STAGE/$(basename "$NOTES")"
export NORA_PUBLICATION_STAGE="$STAGE"
/usr/bin/python3 - "$FOLDER/latest.json" "$VERSION" "Nora Desktop $VERSION.dmg" "$SIG" "$SIZE" "$NOTES" <<'PY'
import json, sys, os, datetime
path, version, name, sig, size, notes = sys.argv[1:7]
from pathlib import Path
import filecmp
stage = Path(os.environ["NORA_PUBLICATION_STAGE"])
manifest = Path(path)
def version_tuple(text):
    parts = tuple(map(int, text.split(".")))
    if len(parts) != 3 or min(parts) < 0:
        raise ValueError("Неверная версия")
    return parts

if manifest.exists():
    active = json.loads(manifest.read_text(encoding="utf-8"))
    if version_tuple(active["version"]) > version_tuple(version):
        raise SystemExit("В iCloud уже есть более свежая версия. Публикация отменена.")
text = (stage / Path(notes).name).read_text(encoding="utf-8")
if not text.strip() or (stage / name).stat().st_size != int(size):
    raise SystemExit("Неполная копия обновления.")
proposed = {"version": version, "file": name, "signature": sig, "size": int(size),
            "date": datetime.datetime.now().isoformat(timespec="seconds"), "notes": text}
temporary = stage / "latest.json"
temporary.write_text(json.dumps(proposed, ensure_ascii=False, indent=1), encoding="utf-8")
files = [(stage / entry, manifest.parent / entry) for entry in [name, Path(notes).name]]
for source, target in files:
    if target.exists() and not filecmp.cmp(source, target, shallow=False):
        raise SystemExit("В iCloud уже лежит другой файл этой версии. Публикация отменена.")
for source, target in files:
    if not target.exists():
        os.replace(source, target)
os.replace(temporary, manifest)
PY
# Удаление прежних выпусков выполняется отдельно, после проверки обновления.
echo "Обновление $VERSION выложено в iCloud Drive/Nora/Обновления"
