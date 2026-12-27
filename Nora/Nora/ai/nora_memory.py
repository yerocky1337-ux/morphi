"""Nora Memory — долговременная память с обобщениями и важностью.

Отличие от Brain (факты):
  — Многолетнее хранение диалогов и событий
  — Обобщения: Нора сам делает выводы из разговоров
  — Важность: что-то хранить вечно, что-то забывать через месяц
  — Связи: темы, люди, места, привычки
"""

import json
import logging
import re
import time
from datetime import datetime
from pathlib import Path

from core.nora_storage_safe import versioned, write_json

log = logging.getLogger(__name__)

MEMORY_FILE = "longterm_memory.json"


class MemoryItem:
    def __init__(self, content: str, memory_type: str = "event",
                 importance: float = 0.5, tags: list = None,
                 created: float = None):
        self.content = content
        self.memory_type = memory_type  # event, fact, preference, generalization, connection
        self.importance = importance
        self.tags = tags or []
        self.created = created or time.time()
        self.last_accessed = self.created
        self.access_count = 0
        self.decay = 0.0

    def to_dict(self) -> dict:
        return self.__dict__.copy()

    @classmethod
    def from_dict(cls, d: dict):
        m = cls(d["content"], d.get("memory_type", "event"),
                d.get("importance", 0.5), d.get("tags", []), d.get("created"))
        m.last_accessed = d.get("last_accessed", m.created)
        m.access_count = d.get("access_count", 0)
        m.decay = d.get("decay", 0.0)
        return m


class LongTermMemory:
    def __init__(self):
        self.items: list[MemoryItem] = []
        self.generalizations: list[str] = []
        self._load()

    def _load(self):
        p = Path(MEMORY_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.items = [MemoryItem.from_dict(i) for i in data.get("items", [])]
                self.generalizations = data.get("generalizations", [])
            except Exception:
                pass

    def save(self):
        data = {
            "items": [i.to_dict() for i in self.items[-500:]],
            "generalizations": self.generalizations[-100:],
        }
        write_json(MEMORY_FILE, versioned(data))

    # ─── Запись ─────────────────────────────────────────────
    def remember(self, content: str, memory_type: str = "event",
                 importance: float = 0.5, tags: list = None) -> MemoryItem:
        item = MemoryItem(content, memory_type, importance, tags)
        self.items.append(item)
        self.save()
        return item

    def remember_dialogue(self, user_text: str, response: str):
        """Запоминает диалог и пытается сделать обобщения."""
        now = datetime.now()
        day = now.strftime("%d.%m")

        summary = f"[{day}] Пользователь: {user_text[:60]}. Нора: {response[:60]}"
        importance = 0.3
        if any(w in user_text.lower() for w in ["люблю", "ненавижу", "хочу", "мечта", "важно"]):
            importance = 0.7
        self.remember(summary, "event", importance,
                      tags=["dialogue", day])

        self._try_generalize(user_text)

    def _try_generalize(self, text: str):
        """Извлекает предпочтения и дела как обобщения."""
        t = text.lower()

        patterns = {
            "любит пользователь": r"(люблю|нравится|обожаю)\s+([а-яёa-z0-9\s]+)",
            "не нравится": r"(не люблю|ненавижу|не нравится)\s+([а-яёa-z0-9\s]+)",
            "хотел бы": r"(хочу|хотел бы|мечтаю)\s+([а-яёa-z0-9\s]+)",
            "привычка": r"(обычно|всегда|каждый день)\s+([а-яёa-z0-9\s]+)",
        }

        for label, pattern in patterns.items():
            m = re.search(pattern, t)
            if m and m.group(2):
                generalization = f"{label}: {m.group(2).strip()[:60]}"
                if generalization not in self.generalizations:
                    self.generalizations.append(generalization)
                    self.save()
                    log.info("🧠 Обобщение: %s", generalization)

    # ─── Поиск ──────────────────────────────────────────────
    def search(self, query: str, limit: int = 5) -> list[MemoryItem]:
        q = query.lower()
        results = [i for i in self.items if q in i.content.lower()]
        results.sort(key=lambda i: i.importance, reverse=True)
        for r in results[:limit]:
            r.access_count += 1
            r.last_accessed = time.time()
        self.save()
        return results[:limit]

    def get_recent(self, n: int = 10) -> list[MemoryItem]:
        return list(self.items[-n:])

    def get_important(self, min_importance: float = 0.6) -> list[MemoryItem]:
        return [i for i in self.items if i.importance >= min_importance]

    # ─── Отчёты ─────────────────────────────────────────────
    def summarize(self) -> str:
        total = len(self.items)
        facts = [i for i in self.items if i.memory_type == "fact"]
        prefs = self.generalizations
        important = self.get_important(0.7)

        parts = [
            f"Долговременная память: {total} записей.",
            f"Фактов: {len(facts)}.",
            f"Обобщений (что я понял о вас): {len(prefs)}.",
            f"Важных воспоминаний: {len(important)}.",
        ]
        if prefs:
            parts.append("Что я знаю о вас:")
            parts.extend(f"  • {g}" for g in prefs[-5:])
        return "\n".join(parts)

    def format_search(self, query: str) -> str:
        # Пустой запрос («что я говорил?») — показываем последние записи,
        # иначе пользователь получит бессмысленное «не помню по запросу «»».
        if not query.strip():
            recent = self.get_recent(5)
            if not recent:
                return "Пока нечего вспоминать — мы почти не общались."
            # Дата уже есть в самом тексте записи ("[28.09] Пользователь: …"),
            # повторный префикс давал вид "[28.09] [28.09] Пользователь:".
            lines = ["Вот что я помню из последнего:"]
            lines += [f"  • {r.content}" for r in reversed(recent)]
            return "\n".join(lines)

        results = self.search(query, 5)
        if not results:
            return f"Ничего не помню по запросу «{query}»."
        lines = [f"Вот что я помню про «{query}»:"]
        for r in results:
            lines.append(f"  • {r.content}")
        return "\n".join(lines)

    # ─── Забывание ──────────────────────────────────────────
    def forget_old(self, days: int = 90, max_items: int = 400):
        """Забывает старые неважные воспоминания."""
        cutoff = time.time() - days * 86400
        before = len(self.items)
        self.items = [i for i in self.items
                      if i.importance >= 0.5 or i.created >= cutoff]
        if len(self.items) > max_items:
            self.items = self.items[-max_items:]
        removed = before - len(self.items)
        if removed:
            log.info("Забыл %d неважных воспоминаний", removed)
            self.save()
        return removed
