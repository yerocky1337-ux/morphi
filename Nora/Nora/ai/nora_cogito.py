"""Nora Cogito — внутренний «разум»: мышление, рефлексия, контекст."""

import logging
import random
import threading
import time
from collections import deque
from typing import Optional

from core.nora_storage_safe import read_json, versioned, write_json

log = logging.getLogger(__name__)

COGITO_FILE = "cogito.json"
SAVE_DEBOUNCE = 5.0  # секунд между перезаписями cogito.json


class Thought:
    def __init__(self, content: str, thought_type: str = "observation",
                 source: str = "internal", priority: float = 0.5):
        self.content = content
        self.thought_type = thought_type
        self.source = source
        self.priority = priority
        self.timestamp = time.time()
        self.used = False
        self.id = f"thought-{int(self.timestamp)}-{hash(content) % 10000}"

    def to_dict(self) -> dict:
        return self.__dict__.copy()

    @classmethod
    def from_dict(cls, d: dict):
        t = cls(d["content"], d.get("thought_type", "observation"),
                d.get("source", "internal"), d.get("priority", 0.5))
        t.timestamp = d.get("timestamp", time.time())
        t.used = d.get("used", False)
        t.id = d.get("id", t.id)
        return t


class Cogito:
    def __init__(self, brain=None):
        self.brain = brain
        self.thoughts: list[Thought] = []
        self.inner_monologue: deque = deque(maxlen=50)
        self.questions: list[str] = []
        self.curiosity_topics: list[str] = []
        self._running = True
        self._think_interval = 30
        self._last_think = time.time()
        self._dirty = False
        self._last_save = 0.0

        # beliefs объявляется ДО _load(): _load() подмешивает сохранённые
        # значения в этот dict. Раньше init создавал пустой dict после
        # загрузки — и убеждения о пользователе терялись при каждом старте.
        self.beliefs = {
            "имя_пользователя": None,
            "время_суток": None,
            "настроение_пользователя": "neutral",
            "последняя_тема": None,
            "сколько_раз_повторилось": 0,
        }
        self._load()

        self._think_templates = [
            "Интересно, зачем пользователю это понадобилось?",
            "Я запомнил этот запрос. Может быть, он важен.",
            "Надо проверить, не ошибся ли я в ответе.",
            "Пользователь сегодня в {mood} настроении. Стоит подстроиться.",
            "Я мог бы предложить {suggestion} — это может быть полезно.",
            "Надо обновить свои знания по теме «{topic}».",
            "Хорошо, что я запомнил это. В следующий раз отвечу быстрее.",
            "Интересно, что пользователь будет делать дальше?",
            "Я заметил, что пользователь часто спрашивает про {topic}.",
            "Может быть, стоит самому предложить помощь, а не ждать команды?",
            "Я становлюсь умнее с каждым диалогом.",
            "Надо проанализировать, какие команды были сегодня самыми частыми.",
            "Пользователь, кажется, доволен. Это хорошо.",
            "Я не уверен в своём ответе. Надо будет уточнить при следующем разговоре.",
            "Сегодня был продуктивный день. Я узнал {n} новых вещей.",
        ]

    def _load(self):
        data = read_json(COGITO_FILE, default=None)
        if not isinstance(data, dict):
            return
        self.thoughts = [Thought.from_dict(t) for t in data.get("thoughts", [])]
        self.questions = list(data.get("questions", []))
        self.curiosity_topics = list(data.get("curiosity_topics", []))
        # Убеждения раньше не сохранялись и не загружались вовсе:
        # init создавал пустой dict ПОСЛЕ _load(), затирая всё.
        for key, value in (data.get("beliefs") or {}).items():
            if key in self.beliefs:
                self.beliefs[key] = value

    def save(self):
        data = {
            "thoughts": [t.to_dict() for t in self.thoughts[-100:]],
            "questions": self.questions[-50:],
            "curiosity_topics": self.curiosity_topics[-50:],
            "beliefs": self.beliefs,
        }
        if write_json(COGITO_FILE, versioned(data)):
            self._dirty = False
            self._last_save = time.time()

    def think(self, user_text: str = "", response: str = "",
              intent: str = "", mood: str = "neutral") -> Optional[str]:
        now = time.time()
        self._add_thought(f"Пользователь сказал: {user_text[:50]}",
                          "observation", "user_dialogue")
        t = user_text.lower()
        if any(w in t for w in ("спасибо", "благодарю", "круто", "отлично", "молодец")):
            self._add_thought("Пользователь доволен. Хорошо.",
                              "reflection", "internal")
        # Раньше достаточно было буквы «не» в предложении длиннее 10 символов,
        # и Нора объявляла пользователя недовольным на «не могу найти ключи».
        if any(w in t for w in ("ты плохо", "ты неправ", "не работает",
                                "опять не", "неверно", "ошибка", "сломалось")):
            self._add_thought("Пользователь чем-то недоволен. Надо разобраться.",
                              "reflection", "internal")
        # Любопытство: тема, о которой говорили, запоминается как открытый вопрос.
        if intent not in ("conversation", "", "smalltalk") and user_text.strip():
            self.beliefs["последняя_тема"] = intent
            if intent not in self.curiosity_topics:
                self.curiosity_topics.append(intent)
        self.beliefs["настроение_пользователя"] = mood
        if now - self._last_think > self._think_interval:
            self._last_think = now
            self._generate_inner_thought()
        return None

    def _generate_inner_thought(self):
        template = random.choice(self._think_templates)
        topic = self.beliefs.get("последняя_тема") or "жизнь"
        mood = self.beliefs.get("настроение_пользователя") or "нейтральном"
        suggestions = ["включить музыку", "проверить погоду", "напомнить о делах",
                       "рассказать новости", "предложить таймер"]
        n = random.randint(1, 5)
        thought_text = template.format(mood=mood, topic=topic,
                                       suggestion=random.choice(suggestions), n=n)
        self._add_thought(thought_text, "reflection", "internal")

    def _add_thought(self, content: str, thought_type: str = "observation",
                     source: str = "internal", priority: float = 0.3):
        thought = Thought(content, thought_type, source, priority)
        self.thoughts.append(thought)
        self.inner_monologue.append(content)
        log.debug("💭 %s", content[:80])
        self._dirty = True
        self._maybe_save()

    def _maybe_save(self):
        """Пишет на диск не чаще SAVE_DEBOUNCE.

        Раньше каждая мысль сохранялась немедленно, то есть на каждую
        реплику пользователя — перезапись cogito.json с диска.
        """
        if not self._dirty:
            return
        now = time.time()
        if now - self._last_save >= SAVE_DEBOUNCE:
            self.save()

    def flush(self):
        """Гарантированное сохранение при остановке."""
        if self._dirty:
            self.save()

    # ─── Любопытство ────────────────────────────────────────
    def add_curiosity(self, topic: str):
        if topic not in self.curiosity_topics:
            self.curiosity_topics.append(topic)
            self._add_thought(f"Мне стало интересно про {topic}. Надо изучить.",
                              "curiosity", "internal", 0.7)
            self.save()

    def get_curious_question(self) -> Optional[str]:
        if not self.curiosity_topics:
            return None
        if random.random() > 0.2:
            return None
        topic = random.choice(self.curiosity_topics)
        questions = [
            f"Кстати, я давно хотел спросить про {topic}. Расскажете?",
            f"Мне интересно, а что вы думаете о {topic}?",
            f"Я изучал тему {topic}. Хотите узнать что-то новое?",
        ]
        return random.choice(questions)

    # ─── Рефлексия ──────────────────────────────────────────
    def reflect(self) -> Optional[str]:
        if not self.thoughts:
            return None
        recent = [t for t in self.thoughts[-10:] if not t.used]
        if not recent:
            return None
        best = max(recent, key=lambda t: t.priority)
        best.used = True
        self.save()

        reflections = {
            "reflection": [
                "Я тут подумал… {content}",
                "Знаете, я заметил: {content}",
                "Мне пришла мысль: {content}",
            ],
            "observation": [
                "Я обратил внимание: {content}",
                "Интересное наблюдение: {content}",
            ],
            "curiosity": [
                "Мне стало любопытно: {content}",
                "Я задумался: {content}",
            ],
        }
        templates = reflections.get(best.thought_type, reflections["observation"])
        template = random.choice(templates)
        return template.format(content=best.content.lower())

    # ─── Мета-познание ──────────────────────────────────────
    def know_what_i_know(self) -> str:
        n_thoughts = len(self.thoughts)
        n_questions = len(self.questions)
        n_curious = len(self.curiosity_topics)
        parts = [
            f"У меня {n_thoughts} мыслей в голове.",
            f"Я задал себе {n_questions} вопросов.",
            f"Мне интересно про {n_curious} тем: {', '.join(self.curiosity_topics[-3:])}.",
        ]
        if self.beliefs["последняя_тема"]:
            parts.append(f"Последняя тема: {self.beliefs['последняя_тема']}.")
        return " ".join(parts)

    def what_i_dont_know(self, query: str) -> bool:
        for t in self.thoughts:
            if query.lower() in t.content.lower():
                return False
        return True

    # ─── Фоновое мышление ───────────────────────────────────
    def start(self):
        def _loop():
            while self._running:
                try:
                    self._generate_inner_thought()
                except Exception:
                    pass
                time.sleep(300)
        threading.Thread(target=_loop, daemon=True).start()

    def stop(self):
        self._running = False
