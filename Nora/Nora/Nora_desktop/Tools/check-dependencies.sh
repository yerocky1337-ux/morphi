#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import hashlib
import os
import re
import sys
from pathlib import Path


def require(condition, message):
    if not condition:
        sys.exit("FAIL " + message)


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


version = "2.10.0"
sha = "c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c"
workflow = Path("../../../.github/workflows/desktop.yml").read_text()
archive = f"Sparkle-{version}.tar.xz"
url = f"https://github.com/sparkle-project/Sparkle/releases/download/{version}/{archive}"
lines = [line.strip() for line in workflow.splitlines() if not line.lstrip().startswith("#")]
require([line for line in lines if "Sparkle/releases/download/" in line] == [url],
        "Sparkle download URL")
i = lines.index(url)
require(lines[i-2:i] == [f'archive="$RUNNER_TEMP/{archive}"',
                         'curl --fail --location --retry 3 -o "$archive" \\']
        and lines[i+1:i+3] == [r"printf '%s  %s\n' " + sha + ' "$archive" |', "shasum -a 256 -c -"],
        "Sparkle download or SHA-256 verification")
print("OK Sparkle", version, sha)

speech = Path("Sources/WhisperSpeech.swift").read_text()
for key, value in (("modelName", "ggml-large-v3-turbo.bin"),
                   ("modelSHA1", "4af2b29d7ec73d781377bfd1758ca957a807e941")):
    require(re.findall(r'^\s*static let ' + key + r' = "([^"]+)"', speech, re.M) == [value],
            "Whisper " + key)
print("OK Whisper model pins")
runtime = Path("Tools/whisper-runtime/whisper-cli")
if runtime.exists():
    require(os.access(runtime, os.X_OK) and digest(runtime) ==
            "3a2d8672de6dd1917a35eacf2bd69a4852afe0cdc669c9f4ead3bec89a9aaa0a",
            "Whisper runtime")
    print("OK whisper-cli SHA-256")
else:
    print("SKIP optional whisper-cli absent")
cmake = Path("Tools/whisper.cpp/CMakeLists.txt")
if cmake.exists():
    source = cmake.read_text()
    for part, number in zip(("MAJOR", "MINOR", "PATCH"), (1, 9, 5)):
        require(f"set(WHISPER_VERSION_{part} {number})" in source, "whisper.cpp version")
    print("OK whisper.cpp sources 1.9.5")

locks = {"Python": ("uv.lock", "poetry.lock", "Pipfile.lock", "pylock.toml", "requirements.lock"),
         "Node": ("package-lock.json", "npm-shrinkwrap.json", "pnpm-lock.yaml", "yarn.lock")}
seen = set()


def check(folder, files, required):
    for name, manifests in (("Python", {"pyproject.toml", "requirements.txt", "Pipfile"}),
                            ("Node", {"package.json"})):
        if not manifests.intersection(files):
            continue
        found = [f for f in locks[name] if f in files and (folder / f).stat().st_size]
        if required:
            seen.add(name)
            require(found, f"{folder} missing {name} lock")
        print("OK" if required else "INFO", folder, name, found or "missing lock")


for root, dirs, files in os.walk("."):
    dirs[:] = [d for d in dirs if not d.startswith((".", "build")) and not d.endswith(".app")
               and d not in ("node_modules", "Frameworks", "whisper.cpp", "venv", "__pycache__")]
    check(Path(root), files, True)
for name in sorted(set(locks) - seen):
    print("SKIP", name, "no Desktop manifest")
for folder in (Path(".."), Path("../Nora_windows")):
    if folder.is_dir():
        check(folder, os.listdir(folder), False)
PY
