#!/usr/bin/env python3
"""Временный финальный smoke: CLI с озвучкой (TTS → _play_audio → afplay)."""
import os
import subprocess
import sys

ROOT = "/Users/designmanager/Documents/MultiTool/HomeChats/Chat-4/Nora"
env = dict(os.environ, PYTHONPATH=ROOT)

try:
    r = subprocess.run(
        [ROOT + "/.venv/bin/python", ROOT + "/core/nora_main.py", "--mode", "cli"],
        input=("сколько времени\n"
               "запомни, что меня зовут Алекс\n"
               "5 км в милях\n"
               "выход\n"),
        capture_output=True, text=True,
        timeout=120, cwd="/tmp", env=env,
    )
    print("RC:", r.returncode)
    print("STDOUT:", r.stdout[:1200])
    # Проверки
    ok = True
    ok &= "Нора" in r.stdout
    ok &= "Приятно познакомиться" in r.stdout
    err = r.stderr
    tts_ok = ("локальный macOS say" in err) or ("TTS" not in err)
    play_ok = "aplay" not in err and "Нет доступного аудиоплеера" not in err
    print("ответы есть:", ok)
    print("TTS-цепочка:", "локальный macOS say" in err)
    print("ошибок плеера нет:", play_ok)
    sys.exit(0 if (r.returncode == 0 and ok and play_ok) else 1)
except subprocess.TimeoutExpired as e:
    print("HANG")
    out = e.stdout or ""
    err = e.stderr or ""
    if isinstance(out, bytes):
        out, err = out.decode(errors="replace"), err.decode(errors="replace")
    print("STDOUT:", out[:800])
    print("STDERR:", err[-800:])
    sys.exit(1)
