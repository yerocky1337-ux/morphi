#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d "${TMPDIR:-/tmp}/nora-playlist-sync.XXXXXX")"
trap 'rm -rf "$work"' EXIT
export CFFIXED_USER_HOME="$work/home"
mkdir "$CFFIXED_USER_HOME"

# Берём модели, запись и обработчики импорта из рабочего Monitor без запуска приложения.
{
    echo 'import Foundation'
    echo 'final class Monitor {'
    echo '    let defaults = MemoryDefaults()'
    echo '    static let isDemo = false'
    echo '    var playlistQueue = [String](), playlistIndex = 0, radioActive = false'
    echo '    func notifyObservers() {}'
    echo '    func playFile(at url: URL) -> String { url.path }'
    echo '    func playRemote(_ path: String) -> String { path }'
    sed -n \
        -e '/^    private(set) var playlistRevision:/,/^    }$/p' \
        -e '/^    let playlistWrites = /,/^    var musicImportEpoch = /p' Sources/Monitor.swift
    sed -n \
        -e '/^    func shuffleUpcoming(/,/^    }$/p' \
        -e '/^    func moveInQueue(/,/^    }$/p' \
        -e '/^    func clearUpNext(/,/^    }$/p' \
        -e '/^    private func advanceInQueue(/,/^    }$/p' \
        -e '/^    static func waveOrder(/,/^    }$/p' \
        -e '/^    func importMatched(/,/^    }$/p' \
        -e '/^    struct Playlist: Codable {/,/^    }$/p' \
        -e '/^    struct PlaylistTrack: /,/^    }$/p' \
        -e '/^    func savePlaylists(/,/^    }$/p' \
        -e '/^    func importMusic(/,/^    }$/p' \
        -e '/^    private func prepareMusic(/,/^    }$/p' \
        -e '/^    func importVK(/,/^    }$/p' \
        -e '/^    func applyVersions(/,/^    }$/p' \
        -e '/^    func chooseOriginal(/,/^    }$/p' \
        -e '/^    func prepareForMusicRemoval(/,/^    }$/p' Sources/Monitor+Music.swift
    echo '}'
    cat Tests/MusicPlaylistSync/Sync.swift
} > "$work/main.swift"

xcrun swiftc Sources/AgentError.swift Sources/MusicImportPlan.swift Sources/MusicImport.swift Sources/YandexMusic.swift Sources/VKMusic.swift Sources/MusicVersion.swift Sources/MusicCatalog.swift Sources/MusicArtwork.swift \
    "$work/main.swift" -o "$work/check"
# В закрытом окружении macOS может запретить повторное наложение sandbox.
# Запуск без второго профиля допустим только при уже действующем запрете сети.
if /usr/bin/python3 - <<'PYTHON'
import os, ctypes
check = ctypes.CDLL(None).sandbox_check
raise SystemExit(0 if all(check(os.getpid(), op, 0) == 1
                          for op in (b"network-outbound", b"network-inbound", b"network-bind")) else 1)
PYTHON
then
    echo "MusicPlaylistSync: inherited network restrictions verified"
    "$work/check"
else
    sandbox-exec -p '(version 1)(allow default)(deny network*)' "$work/check"
fi
