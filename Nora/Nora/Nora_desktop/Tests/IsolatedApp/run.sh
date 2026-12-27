#!/bin/bash
# Keep the real user's settings, associations, project data and updater untouched.
set -euo pipefail

app="$1"
log="$2"
mkdir -p "$(dirname "$log")"
log="$(cd "$(dirname "$log")" && pwd)/$(basename "$log")"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/nora-self-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
runner="$scratch/Nora Tests.bundle"
ditto "$app" "$runner"
mkdir "$scratch"/{home,tmp,data}
printf '%s\n' '{"facts":{"цвет":{"value":"зелёный"}}}' > "$scratch/data/brain.json"
printf '%s\n' '[{"text":"Тестовая заметка"}]' > "$scratch/data/notes.json"

plist="$runner/Contents/Info.plist"
buddy=/usr/libexec/PlistBuddy
"$buddy" -c 'Set :CFBundlePackageType BNDL' -c 'Set :CFBundleIdentifier ru.nora.desktop.test-runner' \
    -c 'Add :LSBackgroundOnly bool true' "$plist"
for key in CFBundleURLTypes CFBundleDocumentTypes UTExportedTypeDeclarations NSServices; do
    "$buddy" -c "Delete :$key" "$plist" >/dev/null 2>&1 || true
done
rm -rf "$runner/Contents/PlugIns"
codesign --force --sign - "$runner"
codesign --verify --deep --strict "$runner"

cd "$scratch"
export CFFIXED_USER_HOME="$scratch/home" HOME="$scratch/home" TMPDIR="$scratch/tmp/"
export NORA_DEMO=1 NORA_MUSIC_DEMO=1 NORA_DATA_DIR="$scratch/data" NORA_SELF_TEST=1
if ! "$runner/Contents/MacOS/NoraDesktop" --isolated-self-test -nora_interface_layout pistachio > "$log" 2>&1 ||
    ! grep -qx 'ИТОГ: все проверки пройдены' "$log" || grep -q '^ПРОВАЛ' "$log"; then
    grep '^ПРОВАЛ' "$log" || true
    tail -10 "$log"
    exit 1
fi
grep '^SKIP hardware:' "$log" || true
echo "PASS: NORA_SELF_TEST in an isolated profile, $(grep -c '^ок ' "$log") checks"
