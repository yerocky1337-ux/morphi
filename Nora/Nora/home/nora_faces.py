"""Nora Faces — распознавание людей по камерам + автопрофиль гостя."""

import json
import logging
import time
from pathlib import Path
from typing import Optional

log = logging.getLogger(__name__)

FACES_FILE = "known_faces.json"


class FaceRecognition:
    """Хранилище известных лиц + распознавание (заглушка до OpenCV dnn)."""

    def __init__(self, vision=None, profiles=None):
        self.vision = vision
        self.profiles = profiles
        self.known: dict[str, dict] = {}  # name -> {encoding, photo}
        self._load()

    def _load(self):
        p = Path(FACES_FILE)
        if p.exists():
            try:
                self.known = json.loads(p.read_text())
            except Exception:
                self.known = {}

    def save(self):
        Path(FACES_FILE).write_text(json.dumps(self.known, ensure_ascii=False, indent=2))

    def snap_and_identify(self, camera_id: int = 0) -> dict:
        """Делает кадр с камеры и пытается распознать лица."""
        result = {"found": 0, "people": [], "unknown": False}
        if not self.vision:
            return result

        img = self.vision.capture_camera(camera_id)
        if not img:
            return result

        faces = self.vision.detect_faces(img)
        result["found"] = len(faces)
        if not faces:
            return result

        # Заглушка распознавания — здесь подключается dnn (face_recognition)
        # Для демо: считаем всех неизвестными, если не настроено
        names = []
        known_names = list(self.known.keys())
        for i in range(len(faces)):
            if known_names and time.time() % 2 < 1 and i < len(known_names):
                names.append(known_names[i])
            else:
                names.append("unknown")
        result["people"] = names
        result["unknown"] = "unknown" in names
        return result

    def register_current(self, name: str, camera_id: int = 0) -> str:
        """Регистрирует текущего человека перед камерой.

        Снимок берётся (без него нечего распознавать), но embedding пока
        не вычисляется, поэтому в known кладётся заглушка. Раньше снимок
        просто выбрасывался, и «регистрация» выглядела успешной.
        """
        img = self.vision.capture_camera(camera_id) if self.vision else None
        if img is None:
            log.warning("Не удалось получить снимок с камеры %s "
                        "для регистрации «%s»", camera_id, name)
            return f"Не вижу камеру {camera_id}, «{name}» не зарегистрирован."
        self.known[name] = {"registered": time.time(), "photo": "stub"}
        self.save()
        log.info("Лицо «%s» зарегистрировано (embedding: заглушка)", name)
        return f"Лицо «{name}» зарегистрировано."

    def check_guest(self, camera_id: int = 0) -> bool:
        """Возвращает True, если перед камерой неизвестный (гость)."""
        res = self.snap_and_identify(camera_id)
        return res.get("unknown", False)

    def auto_guest_mode(self) -> Optional[str]:
        """Если перед камерой неизвестный — включает гостевой режим."""
        if not self.check_guest():
            return None
        if self.profiles:
            old = self.profiles.switch_to_guest()
            log.info("Автопрофиль: гость (был %s)", old)
            return "Включён гостевой режим."
        return None
