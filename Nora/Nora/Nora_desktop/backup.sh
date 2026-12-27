#!/bin/bash
# Create a compact, restorable source snapshot for a Nora release.
# Usage: ./backup.sh [version]

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
PLIST="$ROOT/Resources/Info.plist"
VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST")}"
BACKUP_DIR="$ROOT/backups"
ARCHIVE="$BACKUP_DIR/Nora Desktop $VERSION — исходники.tar.gz"
TEMP="$ARCHIVE.tmp"

mkdir -p "$BACKUP_DIR"
rm -f "$TEMP"

tar -czf "$TEMP" \
    --exclude='./.DS_Store' \
    --exclude='*/.git' \
    --exclude='*/.git/*' \
    --exclude='./backups' \
    --exclude='./build' \
    --exclude='*/.venv' \
    --exclude='*/__pycache__' \
    --exclude='*/.env' \
    --exclude='*/.env.local' \
    --exclude='*/.env.production' \
    --exclude='*.sqlite*' \
    --exclude='*/secrets.json' \
    --exclude='*.pem' \
    --exclude='*.key' \
    --exclude='./release' \
    --exclude='./Preview' \
    --exclude='./snapshots' \
    --exclude='./Nora Desktop.app' \
    --exclude='*.dmg' \
    --exclude='*.zip' \
    -C "$ROOT" .

tar -tzf "$TEMP" >/dev/null
mv -f "$TEMP" "$ARCHIVE"
echo "Резервная копия исходников: $ARCHIVE"
du -h "$ARCHIVE"
