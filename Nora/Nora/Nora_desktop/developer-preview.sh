#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
MODE="${1:-}"
VERSION="$MODE"
if [[ "$MODE" == "--require-tested" ]]; then VERSION="${2:-}"; fi
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Использование: ./developer-preview.sh 0.5.25" >&2
    exit 2
fi
OUTPUT="$ROOT/Preview/Developer/$VERSION"

fingerprint() {
    /usr/bin/python3 - <<'PY'
from hashlib import sha256
from pathlib import Path

digest = sha256()
paths = [Path(name) for name in ("build.sh", "make-dmg.sh", "release.sh", "developer-preview.sh", "publish-update.sh", "Tools/nora_sign.swift")]
paths.extend(Path(".").glob("Nora(v *.md"))
for directory in ("Sources", "Core", "Resources", "Widget", "Tests", "Tools/nora_gateway", "Tools/wake_relay"):
    paths.extend(
        item for item in Path(directory).rglob("*")
        if item.is_file() and "__pycache__" not in item.parts and not item.name.startswith(".")
    )
for path in sorted(paths):
    digest.update(path.as_posix().encode() + b"\0")
    digest.update(sha256(path.read_bytes()).digest())
print(digest.hexdigest())
PY
}

STAMP="$(fingerprint)"
if [[ "$MODE" == "--require-tested" ]]; then
    if [[ ! -f "$OUTPUT/tested.sha256" || "$(<"$OUTPUT/tested.sha256")" != "$STAMP" ]]; then
        echo "Перед выпуском проверьте эти исходники: ./developer-preview.sh $VERSION" >&2
        exit 1
    fi
    echo "Проверенная Developer Preview $VERSION найдена."
    exit 0
fi

mkdir -p "$OUTPUT"
rm -f "$OUTPUT/tested.sha256"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/nora-developer-preview.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
LABEL="Developer Preview $VERSION $(date '+%Y%m%d-%H%M%S')"
./backup.sh "$LABEL"
tar -xzf "$ROOT/backups/Nora Desktop $LABEL — исходники.tar.gz" -C "$SCRATCH"

# Reuse the production build with faster compiler settings.
mkdir "$SCRATCH/preview-tools"
cat > "$SCRATCH/preview-tools/swiftc" <<'SCRIPT'
#!/bin/bash
args=()
for argument; do
    if [[ "$argument" == "-O" ]]; then
        args+=("-Onone" "-whole-module-optimization")
    else
        args+=("$argument")
    fi
done
exec "${NORA_SWIFTC:-/usr/bin/swiftc}" "${args[@]}"
SCRIPT
chmod +x "$SCRATCH/preview-tools/swiftc"
(
    cd "$SCRATCH"
    PATH="$SCRATCH/preview-tools:$PATH" ./build.sh --native
)

bash Tests/IsolatedApp/run.sh "$SCRATCH/Nora Desktop.app" "$OUTPUT/self-test.log"

APP="$SCRATCH/Nora Developer Preview.app"
mv "$SCRATCH/Nora Desktop.app" "$APP"
PLIST="$APP/Contents/Info.plist"
BUDDY=/usr/libexec/PlistBuddy
"$BUDDY" -c 'Set :CFBundleIdentifier ru.nora.desktop.developer-preview' \
    -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" \
    -c 'Add :NoraDeveloperPreview bool true' "$PLIST"
"$BUDDY" -c 'Set :CFBundleDisplayName Nora Developer Preview' "$PLIST" 2>/dev/null \
    || "$BUDDY" -c 'Add :CFBundleDisplayName string Nora Developer Preview' "$PLIST"
for key in NoraUpdateKey CFBundleURLTypes CFBundleDocumentTypes UTExportedTypeDeclarations; do
    "$BUDDY" -c "Delete :$key" "$PLIST" >/dev/null 2>&1 || true
done

# The desktop widget and URL associations belong to the production app.
rm -rf "$APP/Contents/PlugIns"
codesign --force --sign - "$APP"
# Run the preview checks outside an APPL process so AppKit does not register with the window server.
mkdir -p "$SCRATCH/layout-runtime/bin" "$SCRATCH/speech-home"
ln -s "$APP/Contents/Frameworks" "$SCRATCH/layout-runtime/Frameworks"
cp "$APP/Contents/MacOS/NoraDesktop" "$SCRATCH/layout-runtime/bin/preview-layout-check"
"$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-smoke "$APP" 2>&1 | tee "$OUTPUT/smoke.log"
"$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-glass-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-speech-smoke 2>&1 | tee -a "$OUTPUT/smoke.log" || {
    echo "FAIL: --preview-speech-smoke exited with status ${PIPESTATUS[0]}" | tee -a "$OUTPUT/smoke.log"
    exit 1
}
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-search-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-reminder-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-chat-draft-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-dictation-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-legacy-stop-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-daily-note-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-launch-shortcut-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-action-journal-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" printf '%s\n' "DEBUG routes:" | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-direct-shortcut-smoke 2>&1 | tee -a "$OUTPUT/smoke.log" || {
    echo "FAIL: --preview-direct-shortcut-smoke exited with status ${PIPESTATUS[0]}" | tee -a "$OUTPUT/smoke.log"
    exit 1
}
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-icon-audit-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-lyrics-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
CFFIXED_USER_HOME="$SCRATCH/speech-home" "$SCRATCH/layout-runtime/bin/preview-layout-check" --preview-scenario-smoke 2>&1 | tee -a "$OUTPUT/smoke.log"
mkdir -p "$SCRATCH/pistachio-home"
CFFIXED_USER_HOME="$SCRATCH/pistachio-home" HOME="$SCRATCH/pistachio-home" NORA_DEMO=1 \
    NORA_PREVIEW_RESOURCES="$APP/Contents/Resources" "$SCRATCH/layout-runtime/bin/preview-layout-check" \
    --preview-pistachio-smoke -nora_interface_layout pistachio 2>&1 | tee -a "$OUTPUT/smoke.log"
cat > "$SCRATCH/preview.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
PLIST
codesign --force --sign - --entitlements "$SCRATCH/preview.entitlements" "$APP"
codesign --verify --deep --strict "$APP"

Tests/run.sh "$APP" "$OUTPUT/checks" 2>&1 | tee -a "$OUTPUT/smoke.log"
test "$(fingerprint)" = "$STAMP"
ditto -c -k --keepParent "$APP" "$OUTPUT/Nora Developer Preview.zip.tmp"
unzip -tq "$OUTPUT/Nora Developer Preview.zip.tmp"
mv -f "$OUTPUT/Nora Developer Preview.zip.tmp" "$OUTPUT/Nora Developer Preview.zip"
printf '%s\n' "$STAMP" > "$OUTPUT/tested.sha256"
echo "Developer Preview: $OUTPUT/Nora Developer Preview.zip"
