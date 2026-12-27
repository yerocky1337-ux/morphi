"""Nora VAD — Voice Activity Detection."""

import logging
import struct
import time
from typing import Optional

log = logging.getLogger(__name__)


class VADDetector:
    """Детектор конца фразы по тишине."""

    def __init__(self, silence_seconds: float = 0.8, threshold: float = 300):
        self.silence_seconds = silence_seconds
        self.threshold = threshold
        self._silence_start: Optional[float] = None
        self._last_voice: float = 0
        self._is_speaking = False

    def reset(self):
        self._silence_start = None
        self._last_voice = 0
        self._is_speaking = False

    def process_frame(self, audio_frame: bytes) -> str:
        samples = struct.unpack(f"<{len(audio_frame)//2}h", audio_frame)
        energy = sum(abs(s) for s in samples) / max(len(samples), 1)
        now = time.time()

        if energy > self.threshold:
            self._is_speaking = True
            self._last_voice = now
            self._silence_start = None
            return "speech"
        else:
            if self._is_speaking:
                if self._silence_start is None:
                    self._silence_start = now
                elif now - self._silence_start >= self.silence_seconds:
                    self.reset()
                    return "end"
            return "silence"

    def is_speaking(self) -> bool:
        return self._is_speaking
