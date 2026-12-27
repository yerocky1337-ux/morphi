"""Nora Voice ID — голосовая идентификация для доступа к замкам."""

import logging
from pathlib import Path
from typing import Optional, TYPE_CHECKING

if TYPE_CHECKING:
    import numpy as np

log = logging.getLogger(__name__)

VOICE_DIR = Path("profiles/voices")
try:
    VOICE_DIR.mkdir(parents=True, exist_ok=True)
except OSError as exc:
    log.warning("Не удалось создать папку голосовых профилей: %s", exc)

try:
    import numpy as np
    _NP_AVAILABLE = True
except ImportError:
    _NP_AVAILABLE = False
    np = None


class VoiceID:
    def __init__(self):
        self.registered_users: dict[str, str] = {}
        self._load()

    def _load(self):
        for f in VOICE_DIR.glob("*.npy"):
            self.registered_users[f.stem] = str(f)

    def register(self, user: str, audio_bytes: bytes) -> bool:
        if not _NP_AVAILABLE:
            log.warning("VoiceID: numpy не установлен")
            return False
        try:
            embedding = self._extract_embedding(audio_bytes)
            if embedding is not None:
                np.save(VOICE_DIR / f"{user}.npy", embedding)
                self.registered_users[user] = str(VOICE_DIR / f"{user}.npy")
                log.info("Голос %s зарегистрирован", user)
                return True
        except Exception as exc:
            log.warning("VoiceID register: %s", exc)
        return False

    def identify(self, audio_bytes: bytes) -> Optional[str]:
        if not _NP_AVAILABLE or not self.registered_users:
            return None
        try:
            embedding = self._extract_embedding(audio_bytes)
            if embedding is None:
                return None
            best_user = None
            best_sim = -1
            for user, path in self.registered_users.items():
                stored = np.load(path)
                sim = np.dot(embedding, stored) / (np.linalg.norm(embedding) * np.linalg.norm(stored) + 1e-10)
                if sim > best_sim:
                    best_sim = sim
                    best_user = user
            if best_sim > 0.7:
                return best_user
        except Exception as exc:
            log.warning("VoiceID identify: %s", exc)
        return None

    def _extract_embedding(self, audio_bytes: bytes) -> Optional[object]:
        if not _NP_AVAILABLE:
            return None
        samples = np.frombuffer(audio_bytes, dtype=np.int16).astype(np.float32)
        if len(samples) < 16000:
            return None
        frame_size = 512
        frames = len(samples) // frame_size
        features = []
        for i in range(frames):
            frame = samples[i * frame_size:(i + 1) * frame_size]
            features.extend([float(np.mean(frame)), float(np.std(frame)), float(np.max(np.abs(frame)))])
        if not features:
            return None
        embedding = np.array(features[:256], dtype=np.float32)
        if len(embedding) < 256:
            embedding = np.pad(embedding, (0, 256 - len(embedding)))
        norm = np.linalg.norm(embedding)
        return embedding / (norm + 1e-10)

    def check_access(self, audio_bytes: bytes, allowed_users: list[str]) -> bool:
        user = self.identify(audio_bytes)
        return bool(user and user in allowed_users)

    def is_locked(self, user: str) -> bool:
        return user not in self.registered_users
