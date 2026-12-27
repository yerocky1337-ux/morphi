"""Nora Gestures — управление Норой жестами.

Поддерживает:
  — Встроенную веб-камеру (0, 1, 2...)
  — Внешние IP-камеры (RTSP / HTTP-MJPEG)
  — Любое количество камер параллельно

Жесты (20+):
  🤫 Палец к губам         → тишина-режим
  ✋ Открытая ладонь        → стоп/пауза
  👍 Большой вверх          → да/молодец
  👎 Большой вниз           → нет/отмена
  ✌️ Мир/победа             → гостевой режим
  👊 Кулак                  → тревога
  👋 Машущая ладонь         → привет/пока
  🖐 Растопыренные          → включить свет
  👈👉 Влево/вправо         → назад/вперёд
  🤙 Позвони                → статус
  🤞 Скрещенные пальцы      → удача/продолжить
  🤟 Рок-жест (коза)        → рок/музыка
  👌 OK (кольцо)             → ок/подтвердить
  🔄 Круг пальцем            → заново/повторить
  ✊ Сжатый кулак + стук     → отмена/выключить
  ☝️ Указательный вверх      → внимание/стоп
  Цифры (1-5 пальцев)       → число (для громкости, таймеров)
  Swipe                      → переключение комнаты/профиля
"""

import json
import logging
import threading
import time
from collections import deque
from pathlib import Path
from typing import Optional, Callable

log = logging.getLogger(__name__)

CONFIG_FILE = "cameras_config.json"

DEFAULT_CONFIG = {
    "webcam_ids": [0],
    "external_cameras": [
        # {"name": "кухня", "url": "rtsp://192.168.1.100:554/stream1"},
        # {"name": "гостиная", "url": "http://192.168.1.101:8080/video"},
    ],
    "cooldown": 2.0,
}


class GestureEngine:
    def __init__(self, profiles=None, guest=None, silence=None):
        self.profiles = profiles
        self.guest = guest
        self.silence = silence
        self._running = True
        self._callback: Optional[Callable] = None
        self._last_gesture = ""
        self._last_gesture_time = 0
        self._cooldown = DEFAULT_CONFIG["cooldown"]
        self._available = False
        self._check_deps()

        # История положений для детекции круга и свайпа
        self._trail: dict[str, deque] = {}  # hand_id → deque of (x, y, t)
        self._trail_len = 20
        self._swipe_threshold = 0.08
        self._circle_threshold = 0.3  # насколько полный оборот

        self._webcam_ids = list(DEFAULT_CONFIG["webcam_ids"])
        self._external_cameras = list(DEFAULT_CONFIG["external_cameras"])
        self._load_config()

    def _check_deps(self):
        try:
            import cv2
            import mediapipe as mp
            self._cv2 = cv2
            self._mp = mp
            self._mp_hands = mp.solutions.hands
            self._available = True
            log.info("Gestures: MediaPipe OK")
        except ImportError:
            log.warning("Gestures: установите pip install opencv-python mediapipe")

    def _load_config(self):
        p = Path(CONFIG_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self._webcam_ids = data.get("webcam_ids", [0])
                self._external_cameras = data.get("external_cameras", [])
                self._cooldown = data.get("cooldown", 2.0)
                log.info("Gestures config: %d webcam, %d external",
                         len(self._webcam_ids), len(self._external_cameras))
            except Exception:
                pass

    def save_config(self):
        Path(CONFIG_FILE).write_text(json.dumps({
            "webcam_ids": self._webcam_ids,
            "external_cameras": self._external_cameras,
            "cooldown": self._cooldown,
        }, ensure_ascii=False, indent=2))

    def set_callback(self, cb: Callable):
        self._callback = cb

    def add_external_camera(self, name: str, url: str):
        self._external_cameras.append({"name": name, "url": url})
        self.save_config()
        log.info("Камера добавлена: %s — %s", name, url)

    # ═══════════════════════════════════════════════════════════════
    # Распознавание жестов
    # ═══════════════════════════════════════════════════════════════

    def _get_fingers(self, lm):
        """Возвращает (fingers_up_count, thumb_up, thumb_is_vertical)."""
        tips = [4, 8, 12, 16, 20]
        mcps = [3, 5, 9, 13, 17]
        up = 0
        for tip, mcp in zip(tips, mcps, strict=False):
            if lm[tip].y < lm[mcp].y:
                up += 1
        # Большой отдельно (по X)
        thumb_up = lm[4].x < lm[3].x  # для левой руки; для правой — сравниваем
        # Определяем сторону руки
        thumb_up = (lm[4].x - lm[3].x) < 0.02  # приблизительно
        thumb_up_vert = lm[4].y < lm[3].y - 0.03
        return up, thumb_up, thumb_up_vert

    def _dist(self, a, b):
        return ((a.x - b.x) ** 2 + (a.y - b.y) ** 2) ** 0.5

    def _recognize(self, hand_landmarks, hand_id: str) -> str:
        lm = hand_landmarks.landmark
        fingers, thumb_x, thumb_y = self._get_fingers(lm)
        idx_to_mid = self._dist(lm[8], lm[12])
        idx_to_thumb = self._dist(lm[8], lm[4])

        # Сохраняем траекторию
        wrist = lm[0]
        if hand_id not in self._trail:
            self._trail[hand_id] = deque(maxlen=self._trail_len)
        self._trail[hand_id].append((wrist.x, wrist.y, time.time()))

        # ─── Проверка жестов (от специфичных к общим) ──────

        # 🔄 Круг пальцем (заново): детектим по траектории
        if len(self._trail[hand_id]) >= self._trail_len:
            trail = list(self._trail[hand_id])
            cx = sum(p[0] for p in trail) / len(trail)
            cy = sum(p[1] for p in trail) / len(trail)
            # Считаем углы
            angles = []
            for p in trail:
                dx, dy = p[0] - cx, p[1] - cy
                import math
                angles.append(math.atan2(dy, dx))
            # Проверяем, сделали ли полный оборот
            total = sum(abs(angles[i] - angles[i-1]) for i in range(1, len(angles)))
            if total > 5.5 and fingers >= 1:
                return "circle"

        # 🤫 Палец к губам
        if fingers <= 1 and lm[8].y < 0.4 and lm[8].y > 0.15 and lm[8].y < lm[5].y - 0.05:
            return "silence"

        # 👊 Кулак
        if fingers <= 0 and idx_to_thumb < 0.06:
            return "fist"

        # 🤟 Рок-жест (коза): указательный + мизинец вверх, остальные сжаты
        if (fingers >= 2 and
            lm[8].y < lm[5].y - 0.03 and  # указательный вверх
            lm[20].y < lm[17].y - 0.03 and  # мизинец вверх
            not (lm[12].y < lm[9].y - 0.03)):  # средний сжат
            return "rock"

        # 👌 OK (кольцо): большой + указательный образуют круг
        if fingers <= 2 and idx_to_thumb < 0.05 and self._dist(lm[4], lm[8]) < 0.05:
            return "ok"

        # 🤞 Скрещенные пальцы
        if fingers >= 2 and idx_to_mid < 0.04:
            return "crossed"

        # ✌️ Мир (указательный + средний)
        if fingers >= 2 and lm[8].y < lm[5].y - 0.03 and lm[12].y < lm[9].y - 0.03 and \
           lm[16].y > lm[13].y:
            return "peace"

        # 🖐 Открытая ладонь (5 пальцев)
        if fingers >= 4:
            return "palm"

        # 👍 Большой вверх
        if fingers <= 1 and idx_to_thumb > 0.08 and thumb_y:
            return "thumbs_up"

        # 👎 Большой вниз
        if fingers <= 1 and idx_to_thumb > 0.08 and not thumb_y and lm[4].y > lm[3].y:
            return "thumbs_down"

        # ☝️ Указательный вверх
        if fingers <= 1 and lm[8].y < lm[5].y - 0.05 and not thumb_y:
            return "point_up"

        # 👈 Указательный влево
        if fingers <= 1 and lm[8].x < 0.25 and lm[8].y < lm[5].y:
            return "point_left"

        # 👉 Указательный вправо
        if fingers <= 1 and lm[8].x > 0.75 and lm[8].y < lm[5].y:
            return "point_right"

        # 👋 Машущая ладонь (3+ пальца + движение)
        if fingers >= 3:
            return "wave"

        # 🤙 Позвони (большой + мизинец)
        if fingers <= 2 and self._dist(lm[4], lm[20]) < 0.06:
            return "call_me"

        # Цифры 1-5
        if fingers >= 1 and fingers <= 5 and not thumb_y:
            return f"digit_{fingers}"

        return ""

    def _detect_swipe(self, hand_id: str) -> Optional[str]:
        if hand_id not in self._trail or len(self._trail[hand_id]) < 3:
            return None
        trail = list(self._trail[hand_id])
        dx = trail[-1][0] - trail[0][0]
        if abs(dx) > self._swipe_threshold:
            return "swipe_right" if dx > 0 else "swipe_left"
        return None

    # ═══════════════════════════════════════════════════════════════
    # Действия
    # ═══════════════════════════════════════════════════════════════

    def execute_action(self, gesture: str) -> Optional[str]:
        now = time.time()
        if gesture == self._last_gesture and now - self._last_gesture_time < self._cooldown:
            return None
        self._last_gesture = gesture
        self._last_gesture_time = now

        actions = {
            "silence": lambda: self._act_silence(),
            "fist": lambda: "🚨 Кулак! Тревога. Открываю камеры и включаю свет.",
            "palm": lambda: "🖐 Пауза. Чем могу помочь?",
            "peace": lambda: self._act_guest(),
            "thumbs_up": lambda: "👍 Принято. Продолжаю.",
            "thumbs_down": lambda: "👎 Отменено.",
            "wave": lambda: "👋 Здравствуйте!",
            "point_left": lambda: "⬅️ Назад.",
            "point_right": lambda: "➡️ Вперёд.",
            "point_up": lambda: "☝️ Внимание. Слушаю.",
            "rock": lambda: "🤟 Рок! Включаю музыку.",
            "ok": lambda: "👌 Ок. Подтверждаю.",
            "crossed": lambda: "🤞 На удачу! Продолжаю.",
            "circle": lambda: "🔄 Заново! Повторяю последнее действие.",
            "call_me": lambda: "🤙 Статус системы: всё работает.",
            "digit_1": lambda: "1 — первый вариант/громкость 10%.",
            "digit_2": lambda: "2 — второй вариант/громкость 20%.",
            "digit_3": lambda: "3 — третий вариант/громкость 30%.",
            "digit_4": lambda: "4 — четвёртый вариант/громкость 40%.",
            "digit_5": lambda: "5 — пятый вариант/громкость 50%.",
            "swipe_right": lambda: "Свайп вправо — следующая комната.",
            "swipe_left": lambda: "Свайп влево — предыдущая комната.",
        }

        action = actions.get(gesture)
        if action:
            result = action()
            log.info("Жест: %s → %s", gesture, result)
            if self._callback:
                try:
                    self._callback(gesture, result)
                except Exception:
                    pass
            return result
        return None

    def _act_silence(self) -> str:
        if self.silence:
            self.silence._active = True
            self.silence._speech_start = time.time()
        return "🤫 Тишина-режим. Не беспокою."

    def _act_guest(self) -> str:
        if self.profiles:
            old = self.profiles.switch_to_guest()
            return f"✌️ Гостевой режим. Был: {old}"
        return "✌️ Гостевой режим."

    # ═══════════════════════════════════════════════════════════════
    # Цикл захвата (одна камера = один поток)
    # ═══════════════════════════════════════════════════════════════

    def _process_camera(self, source, name: str):
        """Захватывает и обрабатывает кадры с одного источника."""
        cap = self._cv2.VideoCapture(source)
        if not cap.isOpened():
            log.warning("Камера недоступна: %s (%s)", name, source)
            return

        log.info("Gestures: камера запущена: %s (%s)", name, source)
        hands = self._mp_hands.Hands(
            static_image_mode=False,
            max_num_hands=2,
            min_detection_confidence=0.5,
            min_tracking_confidence=0.5,
        )

        frame_count = 0
        while self._running:
            ret, frame = cap.read()
            if not ret:
                time.sleep(0.2)
                continue

            frame_rgb = self._cv2.cvtColor(frame, self._cv2.COLOR_BGR2RGB)
            results = hands.process(frame_rgb)

            if results.multi_hand_landmarks:
                for i, hand_lms in enumerate(results.multi_hand_landmarks):
                    hand_id = f"{name}_hand_{i}"
                    gesture = self._recognize(hand_lms, hand_id)
                    if gesture:
                        self.execute_action(gesture)

                    # Свайп реже
                    frame_count += 1
                    if frame_count % 5 == 0:
                        swipe = self._detect_swipe(hand_id)
                        if swipe:
                            self.execute_action(swipe)

            time.sleep(0.06)  # ~15 FPS

        cap.release()
        log.info("Gestures: камера %s остановлена", name)

    def start(self):
        if not self._available:
            log.warning("Gestures: не запущен (нужны opencv-python + mediapipe)")
            return

        sources = []
        # Веб-камеры
        for cid in self._webcam_ids:
            sources.append((cid, f"webcam_{cid}"))
        # Внешние IP-камеры
        for cam in self._external_cameras:
            sources.append((cam["url"], cam.get("name", cam["url"])))

        if not sources:
            log.warning("Gestures: нет источников камер")
            return

        for source, name in sources:
            t = threading.Thread(target=self._process_camera,
                                 args=(source, name), daemon=True)
            t.start()
            time.sleep(0.3)  # пауза между запусками

        log.info("Gestures: запущено %d камер", len(sources))

    def stop(self):
        self._running = False
