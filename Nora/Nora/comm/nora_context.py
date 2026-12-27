"""Nora Context — контекст беседы и сквозной диалог.

Нора запоминает:
  - О чём только что говорили (тема, последний интент)
  - Последний ответ (чтобы на «ещё» дать другой)
  - Настроение пользователя
  - Стек тем (возврат к предыдущей теме)
  - Контекстные подсказки (что можно сделать дальше)

Позволяет:
  - «Расскажи ещё» → продолжает тему
  - «Другую» → другой вариант того же
  - «Продолжи» → продолжает историю
  - «Вернись к тому» → возврат к предыдущей теме
"""

import json
import logging
import time
from collections import deque
from pathlib import Path
from typing import Optional

log = logging.getLogger(__name__)

CONTEXT_FILE = "context.json"


class ConversationContext:
    """Контекст текущего и предыдущих разговоров."""

    def __init__(self, max_history: int = 10):
        self.current_intent: Optional[str] = None
        self.current_topic: Optional[str] = None
        self.last_user_text: Optional[str] = None
        self.last_response: Optional[str] = None
        self.last_response_type: Optional[str] = None  # fact, story, advice, joke, thought
        self.last_response_pool_index: int = 0  # для прокрутки разных ответов
        self.user_mood: str = "neutral"
        self.conversation_start: float = time.time()
        self.turn_count: int = 0

        # Стек тем (для возврата)
        self.topic_stack: deque = deque(maxlen=5)

        # Связка: команда → ожидаемый следующий шаг
        self.expected_next: Optional[str] = None
        self.expected_prompt: Optional[str] = None

        # Последние N диалогов (для LLM контекста)
        self.recent_exchanges: deque = deque(maxlen=max_history)

        self._loaded = False

    # ─── Сохранение/загрузка ─────────────────────────────────

    def save(self):
        data = {
            "current_intent": self.current_intent,
            "current_topic": self.current_topic,
            "last_user_text": self.last_user_text,
            "last_response": self.last_response,
            "last_response_type": self.last_response_type,
            "user_mood": self.user_mood,
            "turn_count": self.turn_count,
            "conversation_start": self.conversation_start,
        }
        Path(CONTEXT_FILE).write_text(json.dumps(data, ensure_ascii=False, indent=2))

    def load(self):
        p = Path(CONTEXT_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.current_intent = data.get("current_intent")
                self.current_topic = data.get("current_topic")
                self.last_user_text = data.get("last_user_text")
                self.last_response = data.get("last_response")
                self.last_response_type = data.get("last_response_type")
                self.user_mood = data.get("user_mood", "neutral")
                self.turn_count = data.get("turn_count", 0)
                self.conversation_start = data.get("conversation_start", time.time())
                self._loaded = True
            except Exception:
                pass

    # ─── Обновление контекста после каждого оборота ──────────

    def update(self, user_text: str, intent: str, response: str,
               response_type: str = None):
        """Обновляет контекст после ответа."""

        # Сохраняем предыдущую тему в стек перед сменой
        if self.current_intent and self.current_intent != intent:
            self.topic_stack.append({
                "intent": self.current_intent,
                "topic": self.current_topic,
                "response": self.last_response,
            })

        self.last_user_text = user_text
        self.last_response = response
        self.last_response_type = response_type or intent
        self.current_intent = intent
        self.turn_count += 1

        # Определяем тему
        self.current_topic = self._extract_topic(user_text)

        # Сохраняем
        self.recent_exchanges.append({
            "user": user_text[:100],
            "assistant": response[:100],
            "intent": intent,
        })
        self.save()

    def _extract_topic(self, text: str) -> str:
        """Извлекает тему из текста."""
        # Простые правила
        topics = {
            "погода": "погода",
            "шут": "шутки",
            "анекдот": "шутки",
            "время": "время",
            "дата": "дата",
            "свет": "освещение",
            "музык": "музыка",
            "фильм": "кино",
            "игр": "игры",
            "книг": "чтение",
            "готов": "кулинария",
            "уборк": "уборка",
            "сон": "сны",
            "факт": "факты",
            "истори": "истории",
            "совет": "советы",
            "мотиваци": "мотивация",
            "устал": "отдых",
            "груст": "настроение",
        }
        t = text.lower()
        for keyword, topic in topics.items():
            if keyword in t:
                return topic
        return self.current_topic or "общее"

    # ─── API для команд «ещё», «другую», «продолжи» ──────────

    def get_next_in_series(self) -> Optional[str]:
        """Возвращает тип следующего ответа в серии."""
        if not self.last_response_type:
            return None

        series = {
            "joke": "joke",
            "fact": "interesting_fact",
            "advice": "daily_advice",
            "story": "tell_story",
            "thought": "tell_something",
            "interesting_fact": "interesting_fact",
            "daily_advice": "daily_advice",
            "tell_story": "tell_story",
            "tell_something": "tell_something",
            "dream": "dream",
            "motivation": "motivation",
            "good_job": "good_job",
        }
        return series.get(self.last_response_type, "tell_something")

    def expects_input(self, prompt: str) -> bool:
        """Проверяет, ждём ли мы ввод от пользователя."""
        if self.expected_next:
            return True
        return False

    def set_expectation(self, expected_intent: str, prompt: str = None):
        """Устанавливаем ожидание: после ответа пользователь должен сказать X."""
        self.expected_next = expected_intent
        self.expected_prompt = prompt

    def clear_expectation(self):
        self.expected_next = None
        self.expected_prompt = None

    def get_conversation_summary(self) -> str:
        """Краткая сводка для логов."""
        return (
            f"Тема: {self.current_topic or '—'} | "
            f"Интент: {self.current_intent or '—'} | "
            f"Оборотов: {self.turn_count} | "
            f"Настроение: {self.user_mood}"
        )

    def get_recent_context(self, n: int = 3) -> list[dict]:
        return list(self.recent_exchanges)[-n:]

    def recent(self, n: int = 6) -> list[dict]:
        """Последние N обменов репликами — для истории в LLM-промпте."""
        return list(self.recent_exchanges)[-n:]


# ─── Навык контекста ───────────────────────────────────────────

def cmd_what_we_talked(*, context=None, **kw):
    """Что мы обсуждали?"""
    if not context or not context.current_intent:
        return "Мы ещё ничего не обсуждали. Спросите что-нибудь!"
    return (
        f"Мы говорили о {context.current_topic or 'разном'}. "
        f"Последняя команда: {context.last_user_text}. "
        f"Я ответил: {context.last_response[:60]}..."
    )


def cmd_change_topic(*, context=None, **kw):
    """Сменить тему."""
    if context:
        context.topic_stack.append({
            "intent": context.current_intent,
            "topic": context.current_topic,
            "response": context.last_response,
        })
        context.current_topic = None
        context.current_intent = None
    return "Тема сброшена. О чём поговорим?"
