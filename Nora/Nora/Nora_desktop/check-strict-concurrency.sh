#!/bin/bash
# Проверка строгой конкурентности Swift без сборки приложения.
#
# Запуск: ./check-strict-concurrency.sh
# Итог:   код возврата 1 при любой ошибке компилятора.
#         Число предупреждений печатается для контроля динамики.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK="$(xcrun --show-sdk-path)"
TARGET="$(uname -m)-apple-macos12.0"
LOG="$(mktemp "${TMPDIR:-/tmp}/nora-strict.XXXXXX")"
trap 'rm -f "$LOG"' EXIT

swiftc -sdk "$SDK" -typecheck -target "$TARGET" \
    -import-objc-header "$ROOT/Core/nora_core.h" \
    "$ROOT/Sources/"*.swift \
    -F "$ROOT/Frameworks" -framework Sparkle \
    -framework AppKit -framework CoreAudio -framework Foundation -framework AVFoundation \
    -framework AudioToolbox -framework WidgetKit -framework IOKit -framework WebKit -framework AVKit \
    -strict-concurrency=complete -warn-concurrency 2>"$LOG" || true

ERRORS="$(grep -c ': error: ' "$LOG" || true)"
WARNINGS="$(grep -c ': warning: ' "$LOG" || true)"

if [ "$ERRORS" -gt 0 ]; then
    grep ': error: ' "$LOG"
    echo "Ошибок: $ERRORS, предупреждений: $WARNINGS"
    exit 1
fi

echo "Строгая конкурентность: ошибок нет, предупреждений: $WARNINGS"
