"""Nora Vision — компьютерное зрение.

Нора может «видеть»:
  - Скриншот экрана (текущий монитор)
  - Веб-камеру (лица, объекты)
  - Камеры умного дома (Frigate интеграция)
  - Описание изображений через Ollama/LLM

Использует:
  - mss / PIL для скриншотов
  - opencv-python для камер
  - Ollama (llava) или описательный промпт для понимания
"""

import io
import logging
import subprocess
import tempfile
from pathlib import Path
from typing import Optional

log = logging.getLogger(__name__)


class Vision:
    def __init__(self, ollama_host: str = "http://localhost:11434"):
        self.ollama_host = ollama_host
        self._llava_available = False
        self._check_llava()

    def _check_llava(self):
        """Проверяет, доступна ли llava/модель для vision в Ollama."""
        try:
            import requests
            resp = requests.get(f"{self.ollama_host}/api/tags", timeout=5)
            models = resp.json().get("models", [])
            vision_models = ["llava", "bakllava", "moondream", "gemma3"]
            for m in models:
                name = m.get("name", "")
                for vm in vision_models:
                    if vm in name:
                        self._llava_available = True
                        log.info("Найдена vision-модель: %s", name)
                        return
            log.info("Vision-модель не найдена в Ollama")
        except Exception:
            log.warning("Не удалось проверить Ollama vision")

    # ─── Скриншот ─────────────────────────────────────────────

    def screenshot(self) -> Optional[bytes]:
        """Делает скриншот экрана. Возвращает PNG-байты."""
        try:
            import mss
            with mss.mss() as sct:
                monitor = sct.monitors[1]  # Основной монитор
                sct_img = sct.grab(monitor)
                from PIL import Image
                img = Image.frombytes("RGB", sct_img.size, sct_img.rgb)
                buf = io.BytesIO()
                img.save(buf, format="PNG")
                return buf.getvalue()
        except ImportError:
            pass

        # Fallback: macOS screencapture
        try:
            with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as f:
                tmp = f.name
            subprocess.run(["screencapture", "-x", tmp], capture_output=True, timeout=10)
            data = Path(tmp).read_bytes()
            Path(tmp).unlink(missing_ok=True)
            return data
        except Exception:
            return None

    # ─── Веб-камера ──────────────────────────────────────────

    def capture_camera(self, camera_id: int = 0) -> Optional[bytes]:
        """Захватывает кадр с веб-камеры."""
        try:
            import cv2
            cap = cv2.VideoCapture(camera_id)
            if not cap.isOpened():
                return None
            ret, frame = cap.read()
            cap.release()
            if not ret:
                return None
            import imutils
            frame = imutils.resize(frame, width=800)
            ret, buf = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, 85])
            return buf.tobytes()
        except ImportError:
            return None

    # ─── Распознавание лиц ───────────────────────────────────

    def detect_faces(self, image_bytes: bytes) -> list[dict]:
        """Находит лица на изображении."""
        try:
            import cv2
            import numpy as np
            nparr = np.frombuffer(image_bytes, np.uint8)
            img = cv2.imdecode(nparr, cv2.IMREAD_COLOR)
            gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)

            cascade = cv2.CascadeClassifier(
                cv2.data.haarcascades + "haarcascade_frontalface_default.xml"
            )
            faces = cascade.detectMultiScale(gray, 1.1, 5)
            return [{"x": int(x), "y": int(y), "w": int(w), "h": int(h)}
                    for (x, y, w, h) in faces]
        except ImportError:
            return []

    def describe_faces(self, image_bytes: bytes) -> str:
        """Пытается распознать лица (заглушка — требует модели)."""
        faces = self.detect_faces(image_bytes)
        if not faces:
            return "Никого не вижу."
        count = len(faces)
        txt = f"Вижу {count} человек"
        if count == 1:
            txt = "Вижу одного человека"
        return f"{txt}. Для распознавания нужна база лиц."

    # ─── Описание изображения через LLM ──────────────────────

    def describe(self, image_bytes: bytes, prompt: str = "Что на этом изображении? Опиши кратко.") -> str:
        """Отправляет изображение в vision-модель Ollama."""
        if not self._llava_available:
            return "Vision-модель не доступна. Установите llava: ollama pull llava"

        import requests
        import base64
        b64 = base64.b64encode(image_bytes).decode()

        try:
            resp = requests.post(
                f"{self.ollama_host}/api/generate",
                json={
                    "model": "llava",
                    "prompt": prompt,
                    "images": [b64],
                    "stream": False,
                },
                timeout=30,
            )
            data = resp.json()
            return data.get("response", "Не могу описать.")
        except Exception as exc:
            log.warning("Vision ошибка: %s", exc)
            return "Ошибка при анализе изображения."

    # ─── Композитный анализ ───────────────────────────────────

    def look_around(self, use_camera: bool = False) -> str:
        """Нора «осматривается»: скриншот + лица + описание."""
        img = self.screenshot()
        if not img:
            return "Не могу сделать скриншот."

        faces = self.detect_faces(img)
        face_text = f"Нашёл {len(faces)} лиц" if faces else "Никого не вижу"

        description = self.describe(img, "Опиши что видишь на экране одним-двумя предложениями.")
        return f"{face_text}. {description}"

    # ─── Frigate интеграция ───────────────────────────────────

    def frigate_query(self, frigate_host: str = "http://localhost:5000") -> str:
        """Запрашивает последние события с Frigate NVR."""
        try:
            import requests
            resp = requests.get(f"{frigate_host}/api/events", params={"limit": 5}, timeout=10)
            events = resp.json()
            if not events:
                return "Камеры не зафиксировали событий."
            lines = []
            for ev in events[:3]:
                label = ev.get("label", "объект")
                camera = ev.get("camera", "камера")
                score = ev.get("confidence", 0)
                lines.append(f"{camera}: обнаружен {label} (уверенность {score:.0%})")
            return "Последние события камер:\n" + "\n".join(lines)
        except Exception as exc:
            log.warning("Frigate ошибка: %s", exc)
            return "Не удалось подключиться к Frigate."
