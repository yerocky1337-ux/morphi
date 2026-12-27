"""Nora Profiles — мульти-юзер профили + голосовая идентификация."""

import json
import logging
from pathlib import Path

from core.nora_storage_safe import ensure_dir
from typing import Optional

log = logging.getLogger(__name__)

PROFILES_FILE = "profiles.json"
VOICE_PRINTS_DIR = Path("profiles/voiceprints")
ensure_dir(VOICE_PRINTS_DIR)

DEFAULT_PROFILE = "default"

PROFILES_DEFAULTS = {
    "default": {
        "name": "Пользователь",
        "title": "сэр",
        "mood_bias": "neutral",
        "allow_cameras": True,
        "allow_alarms": True,
        "allow_locks": True,
        "allow_history": True,
        "max_volume": 100,
        "guest_mode": False,
    },
    "guest": {
        "name": "Гость",
        "title": "",
        "mood_bias": "cheerful",
        "allow_cameras": False,
        "allow_alarms": False,
        "allow_locks": False,
        "allow_history": False,
        "max_volume": 60,
        "guest_mode": True,
    },
    "child": {
        "name": "Ребёнок",
        "title": "",
        "mood_bias": "playful",
        "allow_cameras": False,
        "allow_alarms": False,
        "allow_locks": False,
        "allow_history": True,
        "max_volume": 70,
        "guest_mode": False,
    },
}


class ProfileManager:
    def __init__(self):
        self.profiles: dict = {}
        self.current: str = DEFAULT_PROFILE
        self._load()

    def _load(self):
        p = Path(PROFILES_FILE)
        if p.exists():
            try:
                self.profiles = json.loads(p.read_text())
            except Exception:
                self.profiles = {}
        # Сливаем с дефолтами
        for name, defaults in PROFILES_DEFAULTS.items():
            if name not in self.profiles:
                self.profiles[name] = dict(defaults)
        self.save()

    def save(self):
        Path(PROFILES_FILE).write_text(json.dumps(self.profiles, ensure_ascii=False, indent=2))

    def get_profile(self, name: str = None) -> dict:
        name = name or self.current
        return self.profiles.get(name, self.profiles.get(DEFAULT_PROFILE, {}))

    def set_profile(self, name: str):
        if name in self.profiles:
            self.current = name
            log.info("Профиль: %s", name)
            return True
        return False

    def switch_to_guest(self):
        old = self.current
        self.current = "guest"
        log.info("Гостевой режим: %s → guest", old)
        return old

    def restore_from_guest(self, previous: str):
        self.current = previous
        log.info("Выход из гостевого режима: → %s", previous)

    def guess_by_voice(self, audio_bytes: bytes) -> Optional[str]:
        """Заглушка голосовой идентификации. В продакшене — Speaker Embedding."""
        # TODO: интеграция с SpeechBrain / Resemblyzer
        return None

    def learn_voice(self, user: str, audio_bytes: bytes) -> bool:
        """Голосовой слепок пользователя.

        Раньше функция писала в лог «слепок сохранён», но ничего не
        сохраняла — вызывающий считал, что голос распознан. Теперь
        возвращает False и честно предупреждает, пока не реализовано
        извлечение embedding.
        """
        log.warning("Голосовой слепок для %s не сохранён: "
                    "извлечение embedding не реализовано", user)
        return False

    def get_info(self) -> str:
        items = []
        for name, prof in self.profiles.items():
            cur = " ← ТЕКУЩИЙ" if name == self.current else ""
            guest = " (гость)" if prof.get("guest_mode") else ""
            items.append(f"  {name}{cur}{guest}: {prof.get('title', '')} {prof.get('name', '')}")
        return "Профили:\n" + "\n".join(items)
