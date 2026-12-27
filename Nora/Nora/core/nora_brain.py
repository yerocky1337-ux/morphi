"""Nora Brain — память фактов, обучение, персонализация.

Запись на диск дебаунсится: раньше save() вызывался на каждый факт,
то есть brain.json перезаписывался дважды на каждую реплику.
Теперь изменения попадают в память сразу, а на диск сбрасываются
не чаще раза в SAVE_DEBOUNCE секунд и гарантированно при выходе
(flush регистрируется в core.nora_main.run_shutdown_hooks).
"""

import json
import logging
import threading
import time
from datetime import datetime
from pathlib import Path

from core.nora_storage_safe import versioned, write_json

log = logging.getLogger(__name__)

SCHEMA_VERSION = 2
SAVE_DEBOUNCE = 5.0  # секунд между сбросами на диск


class Brain:
    """Хранит факты о пользователе, его предпочтения,
    историю диалогов и самообучается на основе взаимодействий."""

    def __init__(self, brain_file: str = "brain.json", max_items: int = 500):
        self.brain_file = Path(brain_file)
        self.max_items = max_items
        self.facts: dict = {}
        self.short_term: list[dict] = []
        self._lock = threading.RLock()
        self._dirty = False
        self._last_save = 0.0
        self._timer: threading.Timer | None = None
        self._load()

    # ─── Загрузка / Сохранение ────────────────────────────────

    def _load(self):
        if not self.brain_file.exists():
            return
        try:
            data = json.loads(self.brain_file.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, OSError) as exc:
            log.warning("Повреждён %s: %s. Создаю новый.", self.brain_file, exc)
            return

        try:
            facts = data.get("facts", {})
            history = data.get("short_term", [])
        except AttributeError:
            log.warning("Неожиданный формат %s: %s", self.brain_file, type(data))
            return

        # Миграция v1 → v2: факты хранились как {"ключ": значение},
        # теперь как {"ключ": {"value": ..., "ts": ...}}
        if facts and not all(isinstance(v, dict) for v in facts.values()):
            facts = {k: {"value": v, "ts": datetime.now().isoformat()}
                     for k, v in facts.items()}
            log.info("Миграция brain.json → schema v%d (%d фактов)", SCHEMA_VERSION, len(facts))

        self.facts = facts
        self.short_term = [h for h in history if isinstance(h, dict)]

    def _write(self):
        data = {"facts": self.facts,
                "short_term": self.short_term}
        # Атомарная запись: пишем во временный файл и подменяем — иначе
        # падение в середине write оставляет обрезанный brain.json.
        if write_json(self.brain_file, versioned(data, SCHEMA_VERSION)):
            self._dirty = False
            self._last_save = time.time()
        else:
            # Запись не удалась — оставляем _dirty, чтобы flush повторил позже.
            log.error("brain.json не записан, повторю при следующем flush()")

    def save(self):
        """Немедленный сброс на диск (с отменой отложенного)."""
        with self._lock:
            self._cancel_timer()
            self._write()

    def flush(self):
        """Гарантированный сброс, если есть несохранённые изменения."""
        with self._lock:
            self._cancel_timer()
            if self._dirty:
                try:
                    self._write()
                except OSError as exc:
                    log.error("Не удалось сохранить %s: %s", self.brain_file, exc)

    def _schedule_save(self):
        """Откладывает запись на SAVE_DEBOUNCE секунд (последний вызов побеждает)."""
        with self._lock:
            self._dirty = True
            self._cancel_timer()
            self._timer = threading.Timer(SAVE_DEBOUNCE, self.flush)
            self._timer.daemon = True
            self._timer.start()

    def _cancel_timer(self):
        if self._timer is not None:
            self._timer.cancel()
            self._timer = None

    # ─── Факты ─────────────────────────────────────────────────

    def remember(self, key: str, value):
        """Явное запоминание (команда пользователя) — пишем сразу."""
        with self._lock:
            self._store(key, value)
            self._write()

    def forget(self, key: str):
        with self._lock:
            self.facts.pop(key, None)
            self._write()

    def _store(self, key: str, value):
        """Запоминание без записи на диск (вызывающий решает, когда писать)."""
        self.facts[key] = {"value": value, "ts": datetime.now().isoformat()}
        if len(self.facts) > self.max_items:
            # .get("ts", "") — записи из старых файлов могут быть
            # без метки времени, и min() по ним падал с KeyError.
            oldest = min(self.facts, key=lambda k: self.facts[k].get("ts", ""))
            del self.facts[oldest]

    def recall(self, key: str):
        entry = self.facts.get(key)
        if entry is None:
            return None
        # Совместимость со старым форматом, где было голое значение
        return entry.get("value") if isinstance(entry, dict) else entry

    def learn_from_conversation(self, user_text: str, assistant_text: str):
        """Извлекает факты из диалога простыми правилами.

        Горячий путь: раньше на каждую реплику brain.json перезаписывался
        дважды (плюс ещё раз в конце). Теперь — один отложенный сброс.
        """
        with self._lock:
            self.short_term.append({
                "user": user_text, "assistant": assistant_text,
                "ts": datetime.now().isoformat()
            })
            if len(self.short_term) > self.max_items:
                self.short_term = self.short_term[-self.max_items:]

            # Эвристики внутри того же лока (RLock реентрантен)
            lowered = user_text.lower()
            if "меня зовут" in lowered:
                name = lowered.split("меня зовут")[-1].strip().strip(".,!")
                if name:
                    self._store("name", name.title())
            if "моё имя" in lowered:
                name = lowered.split("моё имя")[-1].strip().strip(".,!")
                if name:
                    self._store("name", name.title())
            if ("мне" in lowered or "я" in lowered) and "лет" in lowered:
                import re
                ages = re.findall(r"\d+", user_text)
                if ages:
                    self._store("age", int(ages[0]))

        self._schedule_save()

    # ─── Поиск по памяти ──────────────────────────────────────

    def search_facts(self, query: str) -> list[tuple[str, str]]:
        """Возвращает список (ключ, значение) по частичному совпадению."""
        q = query.lower()
        return [(k, self._value(v)) for k, v in self.facts.items() if q in k.lower()]

    @staticmethod
    def _value(entry):
        return entry.get("value") if isinstance(entry, dict) else entry

    def get_all_facts(self) -> dict:
        """Все факты вместе с метаданными: {ключ: {"value": …, "ts": …}}.

        Именно этот формат ожидают навыки, дашборд и REST. Для значений
        без метаданных есть get_fact_values().
        """
        return {k: v for k, v in self.facts.items()}

    def get_fact_values(self) -> dict:
        """Только значения фактов: {ключ: "значение"}."""
        return {k: self._value(v) for k, v in self.facts.items()}

    def context_for_prompt(self) -> str:
        """Собирает контекст для вставки в промпт LLM."""
        if not self.facts:
            return ""
        parts = ["Вот что я знаю о пользователе:"]
        for k, v in self.facts.items():
            parts.append(f"  {k}: {self._value(v)}")
        return "\n".join(parts)

    def recent_history(self, n: int = 5) -> list[dict]:
        return self.short_term[-n:]
