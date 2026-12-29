#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DESTINATION="${1:-$ROOT/Roadmap/screenshots/design-system}"
SHOWCASE="${2:-$ROOT/Tests/DesignSystem/ComponentShowcase.swift}"
SHOWCASE_DIR="$(cd "$(dirname "$SHOWCASE")" && pwd)"
SHOWCASE="$SHOWCASE_DIR/$(basename "$SHOWCASE")"
export NORA_GALLERY_WALLPAPER="${NORA_GALLERY_WALLPAPER:-$SHOWCASE_DIR/TahoeWallpaper.jpg}"
mkdir -p "$DESTINATION"
DESTINATION="$(cd "$DESTINATION" && pwd)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/nora-design-system.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT

cd "$ROOT"
tar -cf - Sources Core Resources Widget Frameworks build.sh | tar -xf - -C "$SCRATCH"
cp "$SHOWCASE" "$SCRATCH/Sources/ComponentShowcase.swift"
cd "$SCRATCH"
python3 - <<'PY'
from pathlib import Path
p = Path("Sources/main.swift")
source = p.read_text()
anchor = "// MARK: - Точка входа"
assert source.count(anchor) == 1
source = source.replace(anchor, anchor + '''
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--test-components" {
    do {
        try MainActor.assumeIsolated {
            try ComponentShowcase.run(output: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
        exit(0)
    } catch {
        fputs("Не удалось записать снимок компонентов.\\n", stderr)
        exit(1)
    }
}
''')
p.write_text(source)
PY

mkdir tools
cat > tools/swiftc <<'SH'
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
SH
chmod +x tools/swiftc
PATH="$SCRATCH/tools:$PATH" ./build.sh --native
mkdir -p runner/bin
ln -s "$SCRATCH/Nora Desktop.app/Contents/Frameworks" runner/Frameworks
cp 'Nora Desktop.app/Contents/MacOS/NoraDesktop' runner/bin/nora-component-check
NORA_PLAIN_COLORS=1 runner/bin/nora-component-check --test-components "$DESTINATION" -nora_interface_layout modern

if [[ "$SHOWCASE" == */ComponentShowcase.swift ]]; then
    for layout in pistachio studio classic; do
        NORA_PLAIN_COLORS=1 runner/bin/nora-component-check --test-components "$DESTINATION/$layout" -nora_interface_layout "$layout"
    done
fi
