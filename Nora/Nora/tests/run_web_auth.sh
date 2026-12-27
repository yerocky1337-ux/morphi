#!/bin/sh
# Тест клиентской логики авторизации web_nora.
#
# Браузера в этом окружении нет, поэтому обработчики форм из
# web_nora/js/js/auth.js прогоняются на моках DOM и клиента
# Supabase средствами JavaScriptCore (osascript), входящим в macOS.
# Проверяется, что формы вызывают правильные методы клиента и
# правильно ведут себя при ошибке Supabase.
#
# Промисы в JXA выполняются после синхронного кода, поэтому сам
# скрипт не может вернуть osascript'у нужный код: результат он
# пишет в файл, а код возврата выставляем здесь.
set -u
cd "$(dirname "$0")"

RESULT="$(mktemp -t nora_auth)"
trap 'rm -f "$RESULT"' EXIT
NORA_AUTH_RESULT="$RESULT" osascript -l JavaScript test_web_auth.js
rc=$?

if [ ! -s "$RESULT" ]; then
    echo "  ★ тест не записал результат (osascript: $rc)"
    exit 1
fi

cat "$RESULT"
if grep -q 'timeout=1' "$RESULT"; then
    echo "  ★ тест не завершился за 20 с"
    exit 1
fi
if grep -q 'bad=0 timeout=0' "$RESULT"; then
    exit 0
fi
exit 1