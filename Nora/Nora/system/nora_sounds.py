"""Nora Sounds — белый шум, звуки для сна, окружающие звуки."""

import logging
import subprocess
import tempfile
from pathlib import Path

from core.nora_storage_safe import ensure_dir
from typing import Optional

log = logging.getLogger(__name__)

SOUNDS_DIR = Path("sounds")
ensure_dir(SOUNDS_DIR)

_BUILTIN = {
    "white_noise": {
        "desc": "Белый шум",
        "freq": (100, 8000),
        "duration": 3600,
    },
    "rain": {
        "desc": "Шум дождя",
        "freq": (200, 4000),
        "duration": 3600,
    },
    "ocean": {
        "desc": "Океанские волны",
        "freq": (100, 2000),
        "duration": 3600,
    },
    "forest": {
        "desc": "Лес",
        "freq": (500, 6000),
        "duration": 3600,
    },
    "fireplace": {
        "desc": "Камин",
        "freq": (100, 3000),
        "duration": 3600,
    },
}


class SoundEngine:
    def __init__(self):
        self._process: Optional[subprocess.Popen] = None
        self._current = None

    def play(self, name: str, duration: int = None) -> str:
        if name not in _BUILTIN:
            files = list(SOUNDS_DIR.glob(f"{name}.*"))
            if not files:
                return f"Звук «{name}» не найден. Доступно: {', '.join(_BUILTIN.keys())}"
            path = files[0]
            self._play_file(path)
            return f"Включаю {name}."

        info = _BUILTIN[name]
        dur = duration or info["duration"]
        freq_min, freq_max = info["freq"]
        self._generate_and_play(freq_min, freq_max, dur)
        self._current = name
        return f"Включаю {info['desc']} на {dur//60} минут."

    def _generate_and_play(self, freq_min: int, freq_max: int, duration: int):
        import numpy as np
        sample_rate = 44100
        n_samples = sample_rate * duration
        noise = np.random.normal(0, 0.3, n_samples).astype(np.float32)
        # Фильтр
        from scipy.signal import butter, sosfilt
        sos = butter(10, [freq_min, freq_max], btype='band', fs=sample_rate, output='sos')
        filtered = sosfilt(sos, noise)
        filtered = np.int16(filtered / np.max(np.abs(filtered)) * 32767)

        import soundfile as sf
        path = tempfile.mktemp(suffix=".wav")
        sf.write(path, filtered, sample_rate)
        self._play_file(path)

    def _play_file(self, path: str):
        self.stop()
        try:
            self._process = subprocess.Popen(
                ["ffplay", "-nodisp", "-autoexit", "-loop", "0", path],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except FileNotFoundError:
            try:
                self._process = subprocess.Popen(["afplay", path])
            except FileNotFoundError:
                log.error("Ни ffplay, ни afplay не найдены")

    def stop(self):
        if self._process and self._process.poll() is None:
            self._process.terminate()
            self._process = None
        self._current = None

    def list_sounds(self) -> str:
        lines = ["🔊 Доступные звуки:"]
        for name, info in _BUILTIN.items():
            lines.append(f"  • {name} — {info['desc']}")
        custom = list(SOUNDS_DIR.glob("*"))
        if custom:
            lines.append("  Пользовательские:")
            for f in custom:
                lines.append(f"    • {f.stem}")
        return "\n".join(lines)
