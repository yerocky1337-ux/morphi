#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
APP="${1:-Nora Desktop.app}"
mkdir -p "${2:-build/desktop-checks}"
REPORTS="$(cd "${2:-build/desktop-checks}" && pwd)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/nora-desktop-checks.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
export CFFIXED_USER_HOME="$SCRATCH/home"
export PYTHONDONTWRITEBYTECODE=1
mkdir -p "$CFFIXED_USER_HOME" "$SCRATCH/bin"

# Both surfaces can coexist during the animated transition.
for identity in voice-command-bar voice-orb; do
    test "$(grep -Fc "glassIdentity: (namespace, \"$identity\")" Sources/NoraTahoeDesignSystem.swift)" -eq 1
done
grep -Fq 'surface.glassEffectID(id, in: namespace)' Sources/NoraTahoeDesignSystem.swift
! grep -q '<key>SUFeedURL</key>' Resources/Info.plist || exit 1

swift_test() {
    local name="$1"
    shift
    echo "=== Tests/$name ==="
    xcrun swiftc "$@" "Tests/$name/main.swift" -o "$SCRATCH/bin/test"
    if [[ "$name" == GestureLibrary ]]; then
        "$SCRATCH/bin/test" Resources/Gestures/RSL_class_list.txt
    else
        "$SCRATCH/bin/test"
    fi
}

for test in Tests/*/main.swift; do
    name="${test#Tests/}"
    name="${name%/main.swift}"
    if [[ "${NORA_AVATAR_CHECK:-}" == 1 && "$name" != AvatarCode && "$name" != AvatarPreparedOutfit && "$name" != PetPresentation ]]; then continue; fi
    case "$name" in
        AIUsage) swift_test "$name" Sources/AIUsage.swift Sources/AIUsageMeter.swift ;;
        AIApps) swift_test "$name" Sources/AIApps.swift Sources/AIUsage.swift ;;
        AssistantStates) swift_test "$name" -D ASSISTANT_STATES_TEST Sources/AssistantStates.swift Sources/ConnectionVerdict.swift Sources/AIConnectionProbe.swift Tests/ConnectionVerdict/Failure.swift ;;
        AvatarCode) swift_test "$name" -D AVATAR_CODE_TEST Sources/AvatarCode.swift Sources/AvatarDetail.swift ;;
        AvatarPreparedOutfit) swift_test "$name" -D AVATAR_CODE_TEST Sources/AvatarCode.swift Sources/AvatarPreparedOutfit.swift ;;
        ChatBranch) swift_test "$name" Sources/ChatBranch.swift ;;
        ChatDrafts) swift_test "$name" Sources/ChatDrafts.swift Sources/PrivateSecretsFile.swift ;;
        ClipboardHistory) swift_test "$name" -D CLIPBOARD_HISTORY_TEST Sources/ClipboardHistory.swift Sources/PrivateSecretsFile.swift ;;
        ConnectionVerdict) swift_test "$name" Sources/ConnectionVerdict.swift Sources/AIConnectionProbe.swift Tests/ConnectionVerdict/Failure.swift ;;
        DictationTarget) swift_test "$name" -D DICTATION_TARGET_TEST Sources/DictationTarget.swift ;;
        FolderSpotlightSearch) swift_test "$name" -D FOLDER_SPOTLIGHT_TEST Sources/FolderSpotlightSearch.swift ;;
        GeminiStudio) swift_test "$name" Sources/GeminiStudioProtocol.swift ;;
        HomeClient) swift_test "$name" Sources/HomeClient.swift Sources/HomeAudio.swift ;;
        LyricsLibrary) swift_test "$name" Sources/TimedLyrics.swift Sources/LyricsLibrary.swift ;;
        LocalRequest) swift_test "$name" Sources/LocalRequest.swift Sources/ReminderSchedule.swift Sources/AlarmSchedule.swift ;;
        PistachioFileRequest) swift_test "$name" Sources/PistachioFileRequest.swift Sources/LocalRequest.swift Sources/ReminderSchedule.swift Sources/AlarmSchedule.swift ;;
        LaunchShortcuts) swift_test "$name" Sources/LaunchShortcuts.swift Sources/PrivateSecretsFile.swift ;;
        MemoryArchive) swift_test "$name" -D MEMORY_ARCHIVE_TEST Sources/Memory.swift Sources/MemoryArchive.swift Sources/PrivateSecretsFile.swift ;;
        MemorySummary) swift_test "$name" -D MEMORY_ARCHIVE_TEST Sources/Memory.swift Sources/MemoryArchive.swift Sources/PrivateSecretsFile.swift Sources/MemorySummary.swift ;;
        NoteLibrary) swift_test "$name" Sources/NoteLibrary.swift Sources/PrivateSecretsFile.swift ;;
        MusicMovie) swift_test "$name" -target "$(uname -m)-apple-macos12.0" Sources/TimedLyrics.swift Sources/MusicMovie.swift Sources/MusicMovieWriter.swift ;;
        MediaKeys) swift_test "$name" Sources/MediaKeys.swift Sources/MediaKeyCode.swift ;;
        NoteRichText) swift_test "$name" ;;
        SpeechLexicon) swift_test "$name" Sources/SpeechLexicon.swift Sources/PrivateSecretsFile.swift ;;
        Shortcuts) swift_test "$name" Sources/ShortcutCatalog.swift ;;
        SpeechLanguage) swift_test "$name" -D SPEECH_LANGUAGE_TEST Sources/SpeechLanguage.swift ;;
        Templates) swift_test "$name" -D TEXT_TEMPLATES_TEST Sources/TextTemplates.swift Sources/PrivateSecretsFile.swift ;;
        TodoPlanning) swift_test "$name" -D TODO_PLANNING_TEST Sources/TodoPlanning.swift ;;
        VoiceCommands) swift_test "$name" -D VOICE_COMMANDS_TEST Sources/VoiceCommands.swift ;;
        TelegramComputer) swift_test "$name" Sources/TelegramComputer.swift Sources/TelegramWakeSettings.swift Tests/TelegramControl/Fakes.swift ;;
        TelegramMiniState) swift_test "$name" Sources/TelegramMiniState.swift Tests/TelegramControl/Fakes.swift ;;
        TelegramControl)
            swift_test "$name" Sources/Telegram{Control,Computer,Personal,Music,MiniState,WakeSettings}.swift Tests/TelegramControl/Fakes.swift
            ;;
        WhisperSpeech) swift_test "$name" Sources/WhisperSpeech.swift Sources/NoraSTT.swift Sources/ApiKeys.swift Sources/PrivateSecretsFile.swift Sources/AgentError.swift Sources/DeveloperPreview.swift Sources/SpeechLanguage.swift ;;
        *) swift_test "$name" "Sources/$name.swift" ;;
    esac
done

if [[ "${NORA_AVATAR_CHECK:-}" == 1 ]]; then
    node Tests/PetGaze/main.mjs
    for test in Tests/{Mocha,Neya,Ember,Snow}/main.mjs; do
        if [[ -f "$test" ]]; then node "$test"; fi
    done
    exit 0
fi
echo "=== Tests/MusicPlaylistSync ==="
bash Tests/MusicPlaylistSync/run.sh

for directory in Tests/* Tools/nora_gateway Tools/wake_relay; do
    if compgen -G "$directory/test_*.py" >/dev/null; then
        echo "=== $directory ==="
        python3 -m unittest discover -s "$directory" -p 'test_*.py'
    fi
done

if command -v node >/dev/null 2>&1; then
    echo "=== Tests/PetGaze ==="
    node Tests/PetGaze/main.mjs
    node Tests/Pixel/main.mjs
    node Tests/Mocha/main.mjs
    node Tests/Neya/main.mjs
    node Tests/Ember/main.mjs
    node Tests/Snow/main.mjs
    node Tests/Luna/main.mjs
fi

Tests/DesignSystem/run.sh "$REPORTS/design-system"
Tests/DesignSystem/run.sh "$REPORTS/navigation" "$PWD/Tests/WorkspaceNavigation/NavigationShowcase.swift"

ln -s "$(cd "$APP/Contents/Frameworks" && pwd)" "$SCRATCH/Frameworks"
cp "$APP/Contents/MacOS/NoraDesktop" "$SCRATCH/bin/nora-layout-check"
codesign --force --sign - "$SCRATCH/bin/nora-layout-check"
export NORA_PREVIEW_RESOURCES="$(cd "$APP/Contents/Resources" && pwd)"
for layout in classic modern studio pistachio; do
    for theme in light dark; do
        for size in 823x620 963x775 1080x700 1163x830; do
            echo "=== Layout $layout $theme $size ==="
            log="$REPORTS/layout-$layout-$theme-$size.log"
            NORA_DEMO=1 NORA_LAYOUT_CHECK=1 NORA_LAYOUT_TARGETS=1 NORA_LAYOUT_WIDTH="${size%x*}" \
                NORA_LAYOUT_HEIGHT="${size#*x}" NORA_THEME="$theme" \
                "$SCRATCH/bin/nora-layout-check" -nora_interface_layout "$layout" >"$log" 2>&1
            if [[ "$(grep -Ec '^=== [0-9]+: ' "$log")" -ne 26 ]] ||
                ! grep -qx 'всего замечаний: 0' "$log"; then
                cat "$log"
                exit 1
            fi
        done
    done
done

# Capture the same native hierarchy and bundled icons as the shipping application.
for theme in light dark; do
    for size in 823x620 976x800; do
        echo "=== Pistachio gallery $theme $size ==="
        gallery="$REPORTS/gallery-$theme-$size"
        mkdir -p "$gallery"
        NORA_DEMO=1 NORA_LAYOUT_CHECK=1 NORA_LAYOUT_TARGETS=1 NORA_PISTACHIO_GALLERY="$gallery" \
            NORA_LAYOUT_WIDTH="${size%x*}" NORA_LAYOUT_HEIGHT="${size#*x}" NORA_THEME="$theme" \
            "$SCRATCH/bin/nora-layout-check" -nora_interface_layout pistachio > "$gallery/layout.log" 2>&1
        grep -qx 'всего замечаний: 0' "$gallery/layout.log" || { cat "$gallery/layout.log"; exit 1; }
        for page in pistachio glass organic precision editorial spatial chat notes tasks voice; do
            test -s "$gallery/$page.png"
        done
    done
done
