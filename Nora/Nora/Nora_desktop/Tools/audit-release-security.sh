#!/usr/bin/env bash
set -euo pipefail

# S10: Security audit of entitlements, privacy usage descriptions, and pinned dependencies.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DESKTOP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
NORA_ROOT="$(cd "$DESKTOP_DIR/.." && pwd)"
REPORT_PATH="${1:-$DESKTOP_DIR/docs/SECURITY-AUDIT-REPORT.md}"

mkdir -p "$(dirname "$REPORT_PATH")"

python3 - "$DESKTOP_DIR" "$NORA_ROOT" "$REPORT_PATH" <<'PY'
import json
import os
import plistlib
import re
import sys
from datetime import datetime, timezone

desktop_dir, nora_root, report_path = sys.argv[1], sys.argv[2], sys.argv[3]

info_plist_path = os.path.join(desktop_dir, "Resources", "Info.plist")
entitlements_path = os.path.join(desktop_dir, "Widget", "Widget.entitlements")
desktop_yml_path = os.path.abspath(os.path.join(nora_root, "..", "..", ".github", "workflows", "desktop.yml"))
pyproject_path = os.path.join(nora_root, "pyproject.toml")
windows_pkg_path = os.path.join(nora_root, "Nora_windows", "package.json")

info = {}
if os.path.isfile(info_plist_path):
    with open(info_plist_path, "rb") as f:
        info = plistlib.load(f)

entitlements = {}
if os.path.isfile(entitlements_path):
    with open(entitlements_path, "rb") as f:
        entitlements = plistlib.load(f)

usage_keys = sorted(k for k in info.keys() if k.endswith("UsageDescription"))
ats = info.get("NSAppTransportSecurity", {})
sparkle_version = "unknown"
sparkle_sha256 = "unknown"
if os.path.isfile(desktop_yml_path):
    with open(desktop_yml_path, "r", encoding="utf-8") as f:
        yml = f.read()
    m_ver = re.search(r"Sparkle-([0-9]+\.[0-9]+\.[0-9]+)\.tar\.xz", yml)
    if m_ver:
        sparkle_version = m_ver.group(1)
    m_sha = re.search(r"([0-9a-f]{64})", yml)
    if m_sha:
        sparkle_sha256 = m_sha.group(1)

py_version = "unknown"
if os.path.isfile(pyproject_path):
    with open(pyproject_path, "r", encoding="utf-8") as f:
        text = f.read()
    m = re.search(r'^version\s*=\s*"([^"]+)"', text, re.M)
    if m:
        py_version = m.group(1)

win_deps = {}
if os.path.isfile(windows_pkg_path):
    with open(windows_pkg_path, "r", encoding="utf-8") as f:
        pkg = json.load(f)
    win_deps = {**pkg.get("dependencies", {}), **pkg.get("devDependencies", {})}

lines = [
    "# Security & Entitlements Audit Report (S10)",
    "",
    f"- **Generated (UTC):** {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%SZ')}",
    f"- **App Version:** `{info.get('CFBundleShortVersionString', 'unknown')}` (`{info.get('CFBundleIdentifier', 'unknown')}`)",
    f"- **Minimum macOS:** `{info.get('LSMinimumSystemVersion', 'unknown')}`",
    f"- **ATS Config:** `{json.dumps(ats, ensure_ascii=False)}`",
    "",
    "## Privacy Usage Descriptions (`Resources/Info.plist`)",
    "",
    "| Key | Description |",
    "|---|---|",
]
for k in usage_keys:
    desc = str(info[k]).replace("|", "\\|").replace("\n", " ")
    lines.append(f"| `{k}` | {desc} |")

lines += [
    "",
    "## Widget Entitlements (`Widget/Widget.entitlements`)",
    "",
    "| Entitlement | Value |",
    "|---|---|",
]
for k in sorted(entitlements.keys()):
    lines.append(f"| `{k}` | `{entitlements[k]}` |")

lines += [
    "",
    "## Pinned Dependencies",
    "",
    f"- **Sparkle:** `{sparkle_version}` (SHA-256: `{sparkle_sha256}`)",
    f"- **Python `pyproject.toml` version:** `{py_version}`",
    f"- **Windows `package.json` dependencies count:** `{len(win_deps)}`",
]

with open(report_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")

print(f"PASS: wrote security audit report to {report_path}")
PY
