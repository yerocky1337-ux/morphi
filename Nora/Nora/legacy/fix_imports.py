#!/usr/bin/env python3
"""fix_imports.py — автоматически чинит импорты после сортировки по папкам.

Сопоставляет модули с папками:
  core/   → nora_main, brain, speech, nlu, executor, skills, config, automation
  ai/     → cogito, memory, decide, thoughts, personality, daily, dreams, proactive,
            lang, emotion, learning, rag
  home/   → presence, followme, atmosphere, conditions, patrol, eco, vision,
            faces, autoscene, voiceid
  tasks/  → reminders, alarm, timers, notes, shopping, food, calendar, converter,
            music, news, weather
  comm/   → telegram, alisa, rest, stream, multithread, context
  system/ → health, alerts, profiles, guest, plugins, sandbox, update, repl, vad,
            gestures, silence, sounds, extra, files, custom_actions

Заменяет:
  import config            → from core import config
  from nora_X import Y   → from <folder>.nora_X import Y
  from web.umbrel import   → from web.umbrel import (без изменений)
"""

import re
from pathlib import Path

ROOT = Path(__file__).parent

# Модуль → папка
MODULE2DIR = {}
for folder in ["core", "ai", "home", "tasks", "comm", "system"]:
    for f in (ROOT / folder).glob("*.py"):
        MODULE2DIR[f.stem] = folder

# web, agent, client остаются на месте
for folder in ["web", "agent"]:
    for f in (ROOT / folder).glob("*.py"):
        MODULE2DIR[f.stem] = folder


def fix_file(path: Path):
    text = path.read_text(encoding="utf-8")
    orig = text
    changed = []

    # import config → from core import config
    text = re.sub(r"^import config\b", "from core import config", text, flags=re.M)

    # from nora_X import ... → from <dir>.nora_X import ...
    # Также from nora_X import ... внутри core остаётся from core.nora_X
    def repl_from(m):
        mod = m.group(1)
        folder = MODULE2DIR.get(mod)
        if not folder:
            return m.group(0)
        return f"from {folder}.nora_{mod} import"

    text = re.sub(r"^from nora_(\w+) import", repl_from, text, flags=re.M)

    if text != orig:
        path.write_text(text, encoding="utf-8")
        return True
    return False


def main():
    fixed = []
    for folder in ["core", "ai", "home", "tasks", "comm", "system", "web"]:
        d = ROOT / folder
        if not d.exists():
            continue
        for f in d.glob("*.py"):
            if f.stem == "__init__":
                continue
            if fix_file(f):
                fixed.append(str(f))
    # Файлы в корне
    for f in ROOT.glob("*.py"):
        if f.name in {"fix_imports.py"}:
            continue
        if fix_file(f):
            fixed.append(str(f))
    print(f"Исправлено файлов: {len(fixed)}")
    for f in fixed:
        print(f"  ✅ {f}")


if __name__ == "__main__":
    main()