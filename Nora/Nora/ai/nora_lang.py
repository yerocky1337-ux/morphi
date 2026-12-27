"""Nora Lang — определение языка и переключение TTS."""

import logging
import re

log = logging.getLogger(__name__)

RU_PATTERN = re.compile(r"[а-яА-ЯёЁ]")
EN_PATTERN = re.compile(r"[a-zA-Z]")


class LanguageDetector:
    def __init__(self):
        self.detected = "ru"

    def detect(self, text: str) -> str:
        t = text.strip()
        if not t:
            return self.detected
        ru = len(RU_PATTERN.findall(t))
        en = len(EN_PATTERN.findall(t))
        if ru > en * 2:
            self.detected = "ru"
        elif en > ru * 2:
            self.detected = "en"
        return self.detected

    def get_tts_lang(self) -> str:
        return self.detected

    def translate_response(self, response: str) -> str:
        """При необходимости переводит ответ (заглушка — пользуемся gTTS per-lang)."""
        return response
