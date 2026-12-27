#!/bin/bash
# Сборка Nora Desktop: C + C++ + Objective-C + Swift → .app
#
# Требуется только Command Line Tools (Xcode не нужен):
#   xcode-select --install
#
# Запуск:            ./build.sh
# Только этот Mac:   ./build.sh --native
# Итог:              ./Nora Desktop.app
#
# По умолчанию собирается УНИВЕРСАЛЬНЫЙ бинарник (arm64 + x86_64),
# чтобы приложение запускалось и на Intel, и на Apple Silicon.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
# Бандл собирается рядом, в build/, и подменяет готовый одним переименованием:
# запущенная из папки проекта Нора не теряет свои файлы на время сборки.
FINAL_APP="$ROOT/Nora Desktop.app"
APP="$ROOT/build/Nora Desktop.app"
BIN="NoraDesktop"
SDK="$(xcrun --show-sdk-path)"
MINVER=12.0

NATIVE=0
[ "${1:-}" = "--native" ] && NATIVE=1

echo "SDK: $SDK"

rm -rf "$BUILD"
mkdir -p "$BUILD"

CFLAGS=(-isysroot "$SDK" -O2 -Wall -Wextra -Wno-unused-parameter)

if [ "$NATIVE" = "1" ]; then
    ARCHS=("native")
    echo "Режим: только этот Mac"
else
    ARCHS=("arm64" "x86_64")
    echo "Режим: универсальный (arm64 + x86_64)"
fi

build_arch() {
    local arch="$1" tag target out

    if [ "$arch" = "native" ]; then
        tag="native"
        target="$(uname -m)-apple-macos$MINVER"
    else
        tag="$arch"
        target="$arch-apple-macos$MINVER"
    fi

    out="$BUILD/$tag"
    mkdir -p "$out"
    echo "[$tag] C, C++, Objective-C"
    clang   "${CFLAGS[@]}" -target "$target" -c "$ROOT/Core/sysmon.c"        -o "$out/sysmon.o"
    clang++ "${CFLAGS[@]}" -target "$target" -std=c++17 -c "$ROOT/Core/metrics.cpp" -o "$out/metrics.o"
    clang   "${CFLAGS[@]}" -target "$target" -fobjc-arc -c "$ROOT/Core/audio_bridge.m" -o "$out/audio_bridge.o"

    echo "[$tag] Swift + линковка"
    swiftc -sdk "$SDK" -O -target "$target" \
        -import-objc-header "$ROOT/Core/nora_core.h" \
        "$ROOT/Sources/"*.swift \
        "$out/sysmon.o" "$out/metrics.o" "$out/audio_bridge.o" \
        -o "$out/$BIN" \
        -F "$ROOT/Frameworks" -framework Sparkle \
        -Xlinker -rpath -Xlinker "@executable_path/../Frameworks" \
        -framework AppKit -framework CoreAudio -framework Foundation -framework AVFoundation -framework AudioToolbox \
        -framework WidgetKit -framework IOKit -framework WebKit -framework AVKit

    # Виджет для рабочего стола — отдельное расширение (WidgetKit, macOS 14+).
    echo "[$tag] виджет"
    local wtarget="${target%macos$MINVER}macos14.0"
    swiftc -sdk "$SDK" -O -target "$wtarget" -parse-as-library -application-extension \
        "$ROOT/Widget/NoraWidget.swift" -o "$out/NoraWidget" \
        -framework WidgetKit -framework SwiftUI -framework AppKit
}

for arch in "${ARCHS[@]}"; do
    build_arch "$arch"
done

echo "[сборка бинарника]"
if [ "$NATIVE" = "1" ]; then
    cp "$BUILD/native/$BIN" "$BUILD/$BIN"
    cp "$BUILD/native/NoraWidget" "$BUILD/NoraWidget"
else
    lipo -create "$BUILD/arm64/$BIN" "$BUILD/x86_64/$BIN" -o "$BUILD/$BIN"
    lipo -create "$BUILD/arm64/NoraWidget" "$BUILD/x86_64/NoraWidget" -o "$BUILD/NoraWidget"
    lipo -info "$BUILD/$BIN"
fi

echo "[сборка бандла .app]"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/$BIN" "$APP/Contents/MacOS/$BIN"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/TahoeWallpaper.jpg" "$APP/Contents/Resources/TahoeWallpaper.jpg"
cp -R "$ROOT/Resources/Pistachio" "$APP/Contents/Resources/"
if [ -d "$ROOT/Resources/Fonts" ]; then
    cp -R "$ROOT/Resources/Fonts" "$APP/Contents/Resources/Fonts"
fi
if [ -d "$ROOT/Resources/Gestures" ]; then
    cp -R "$ROOT/Resources/Gestures" "$APP/Contents/Resources/Gestures"
fi
# Питомцы на рабочем столе: страница three.js и сами модели (.glb) читаются из бандла.
if [ -d "$ROOT/Resources/Pet3D" ]; then
    rm -rf "$APP/Contents/Resources/Pet3D"
    cp -R "$ROOT/Resources/Pet3D" "$APP/Contents/Resources/Pet3D"
fi

cp "$ROOT/Resources/nora_tts_server.py" "$APP/Contents/Resources/nora_tts_server.py"
# Локальный движок распознавания (модель речи устанавливается отдельно в данные пользователя).
if [ -x "$ROOT/Tools/whisper-runtime/whisper-cli" ]; then
    cp "$ROOT/Tools/whisper-runtime/whisper-cli" "$APP/Contents/Resources/whisper-cli"
    chmod 755 "$APP/Contents/Resources/whisper-cli"
    cp "$ROOT/Tools/whisper.cpp/LICENSE" "$APP/Contents/Resources/whisper.cpp-LICENSE"
fi
# Bundle the relay installer without local configuration or test data.
mkdir -p "$APP/Contents/Resources/WakeRelay"
for relay_file in relay.py README.md Dockerfile compose.yaml .env.example .dockerignore nora-wake-relay.service.example openwrt.init.example openwrt.config.example; do
    if [ -f "$ROOT/Tools/wake_relay/$relay_file" ]; then
        cp "$ROOT/Tools/wake_relay/$relay_file" "$APP/Contents/Resources/WakeRelay/"
    fi
done
mkdir -p "$APP/Contents/Resources/TelegramGateway"
for gateway_file in gateway.py shared_shopping.py README.md Dockerfile compose.yaml .env.example .dockerignore nora-gateway.service.example; do
    if [ -f "$ROOT/Tools/nora_gateway/$gateway_file" ]; then
        cp "$ROOT/Tools/nora_gateway/$gateway_file" "$APP/Contents/Resources/TelegramGateway/"
    fi
done
if [ -d "$ROOT/Tools/nora_gateway/miniapp" ]; then
    cp -R "$ROOT/Tools/nora_gateway/miniapp" "$APP/Contents/Resources/TelegramGateway/miniapp"
fi
if [ -d "$ROOT/Tools/nora_gateway/shopping" ]; then
    cp -R "$ROOT/Tools/nora_gateway/shopping" "$APP/Contents/Resources/TelegramGateway/shopping"
fi
if [ -f "$ROOT/Tools/nora_gateway/mini_auth.py" ]; then
    cp "$ROOT/Tools/nora_gateway/mini_auth.py" "$APP/Contents/Resources/TelegramGateway/"
fi
# Заметки к выпускам — для плашки «Что нового» и истории версий в «Устройстве».
mkdir -p "$APP/Contents/Resources/Changelog"
cp "$ROOT"/Nora\(v\ *\).md "$APP/Contents/Resources/Changelog/" 2>/dev/null || true
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "[виджет рабочего стола]"
WIDGET="$APP/Contents/PlugIns/NoraWidget.appex"
mkdir -p "$WIDGET/Contents/MacOS"
cp "$BUILD/NoraWidget" "$WIDGET/Contents/MacOS/NoraWidget"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
sed "s/VERSION/$VERSION/g" "$ROOT/Widget/Info.plist" > "$WIDGET/Contents/Info.plist"

echo "[Sparkle для автообновления]"
mkdir -p "$APP/Contents/Frameworks"
cp -R "$ROOT/Frameworks/Sparkle.framework" "$APP/Contents/Frameworks/"
echo "  фреймворк вложен"

echo "[подпись] ad-hoc"
codesign --force --deep --sign - "$APP/Contents/Frameworks/Sparkle.framework"
# Sign the widget first to preserve its sandbox entitlements.
codesign --force --sign - --entitlements "$ROOT/Widget/Widget.entitlements" "$WIDGET"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "  подписи проверены"

rm -rf "$FINAL_APP.old"
[ -d "$FINAL_APP" ] && mv "$FINAL_APP" "$FINAL_APP.old"
mv "$APP" "$FINAL_APP"
rm -rf "$FINAL_APP.old"
APP="$FINAL_APP"

echo
echo "Готово: $APP"
echo "Проверка архитектур:  lipo -info \"$APP/Contents/MacOS/$BIN\""
echo "Запуск:               open \"$APP\""
echo
echo "Перед первым запуском на ДРУГОМ Mac снимите карантин:"
echo "  xattr -dr com.apple.quarantine \"$APP\""
