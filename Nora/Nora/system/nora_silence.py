"""Nora Silence — тишина-режим.

Если VAD детектит непрерывную речь >30 секунд (пользователь с кем-то разговаривает),
Нора:
  - не отвечает на wake word
  - не перебивает проактивными сообщениями
  - автоматически выходит из режима через 30 секунд тишины
"""

import logging
import time
from typing import Optional

log = logging.getLogger(__name__)


class SilenceMode:
    def __init__(self, vad=None):
        self.vad = vad
        self._is_silent = True
        self._speech_start: Optional[float] = None
        self._silence_start: Optional[float] = None
        self._active = False
        self.speech_threshold = 30  # секунд непрерывной речи → тишина-режим
        self.silence_exit = 30      # секунд тишины → выход из режима

    def update(self, audio_frame: bytes = None, energy: float = None):
        """Обновляет состояние на основе аудио."""
        now = time.time()

        if energy is not None:
            is_speech = energy > 300
        elif self.vad and audio_frame:
            result = self.vad.process_frame(audio_frame)
            is_speech = result == "speech"
        else:
            return

        if is_speech:
            self._is_silent = False
            self._silence_start = None
            if self._speech_start is None:
                self._speech_start = now
            elif now - self._speech_start >= self.speech_threshold and not self._active:
                self._active = True
                log.info("Тишина-режим: активирован (речь >%dс)", self.speech_threshold)
        else:
            self._speech_start = None
            if self._active:
                if self._silence_start is None:
                    self._silence_start = now
                elif now - self._silence_start >= self.silence_exit:
                    self._active = False
                    self._silence_start = None
                    log.info("Тишина-режим: деактивирован")

    @property
    def is_active(self) -> bool:
        return self._active

    def should_respond(self) -> bool:
        """Проверяет, можно ли отвечать на wake word."""
        if self._active:
            now = time.time()
            if self._silence_start and (now - self._silence_start) >= self.silence_exit:
                self._active = False
                return True
            return False
        return True
