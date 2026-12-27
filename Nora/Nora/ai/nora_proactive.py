"""Nora Proactive — проактивные действия и уведомления.

Нора сам решает, когда заговорить:
  - Приветствие в разное время суток
  - Напоминание о встречах
  - Предупреждение о погоде
  - Idle-детекция (пользователь молчит — предложить помощь)
  - «Режим хоста» (гости в доме — предложить экскурсию)
"""

import logging
import random
import time
from datetime import datetime
from typing import Optional

log = logging.getLogger(__name__)


class ProactiveEngine:
    """Двигатель проактивности. Решает, когда и что сказать."""

    def __init__(self, brain, speech=None):
        self.brain = brain
        self.speech = speech
        self._running = True
        self._last_greeting_date = None
        self._last_proactive = time.time()
        self._idle_minutes = 0
        self._user_last_active = time.time()
        self.cooldown = 600  # минимум 10 минут между проактивными

        # Фразы для разных контекстов
        self._greetings = {
            "morning": [
                "Доброе утро, сэр. Сегодня обещает быть продуктивным днём.",
                "С добрым утром! Кофе уже заваривается... шучу, я пока не умею.",
                "Утро доброе, сэр. Чем займёмся сегодня?",
            ],
            "afternoon": [
                "Добрый день. Как ваши дела?",
                "Хороший день, чтобы свернуть горы, сэр.",
            ],
            "evening": [
                "Добрый вечер. Как прошёл день?",
                "Вечер в хату, как говорят в... хотя нет, не буду.",
            ],
            "night": [
                "Сэр, уже поздно. Может, стоит отдохнуть?",
                "Поздний час. Если нужна помощь — я здесь.",
            ],
            "arrived": [
                "С возвращением, сэр! Чем могу помочь?",
                "Слышу шаги в прихожей. Добро пожаловать домой.",
            ],
        }

    # ─── Определение контекста ─────────────────────────────────

    def _get_time_of_day(self) -> str:
        h = datetime.now().hour
        if 5 <= h < 12:
            return "morning"
        if 12 <= h < 18:
            return "afternoon"
        if 18 <= h < 23:
            return "evening"
        return "night"

    def _should_greet(self) -> Optional[str]:
        """Проверяет, нужно ли поприветствовать."""
        now = datetime.now().date()
        if self._last_greeting_date == now:
            return None
        # Приветствуем только если пользователь уже был активен сегодня
        if self._user_last_active:
            self._last_greeting_date = now
            return self._get_time_of_day()
        return None

    def _should_proactive(self) -> bool:
        """Проверяет, прошёл ли cooldown."""
        if time.time() - self._last_proactive < self.cooldown:
            return False
        if not hasattr(self, '_enabled'):
            return False
        return True

    # ─── Генерация проактивного действия ──────────────────────

    def think(self, user_active: bool = False) -> Optional[str]:
        """Главный метод: вызывается каждый цикл.

        Args:
            user_active: был ли пользователь активен в последние секунды.

        Returns:
            str — фраза для озвучивания, или None.
        """
        if user_active:
            self._user_last_active = time.time()
            self._idle_minutes = 0
        else:
            idle_sec = time.time() - self._user_last_active
            self._idle_minutes = int(idle_sec / 60)

        # 1. Приветствие (раз в день)
        tod = self._should_greet()
        if tod and user_active:
            greeting = random.choice(self._greetings.get(tod, ["Здравствуйте, сэр."]))
            self._last_proactive = time.time()
            return greeting

        # 2. Idle-предложение (15+ минут бездействия)
        if self._idle_minutes >= 15 and self._idle_minutes % 15 == 0 and self._should_proactive():
            phrases = [
                "Сэр, вы уже некоторое время молчите. Вам что-нибудь нужно?",
                "Я рядом, если понадоблюсь.",
                "Если хотите, могу рассказать последние новости или включить музыку.",
            ]
            self._last_proactive = time.time()
            return random.choice(phrases)

        # 3. Время дня (если прошёл cooldown)
        if self._should_proactive() and user_active:
            h = datetime.now().hour
            if h == 12:
                self._last_proactive = time.time()
                return "Сэр, уже полдень. Не забудьте пообедать."
            if h == 18:
                self._last_proactive = time.time()
                return "Вечер на подходе. Есть планы на сегодня?"

        return None

    # ─── API ──────────────────────────────────────────────────

    def on_user_arrived(self):
        """Пользователь вернулся домой."""
        if self._should_proactive():
            phrase = random.choice(self._greetings["arrived"])
            self._last_proactive = time.time()
            return phrase
        return None

    def stop(self):
        self._running = False
