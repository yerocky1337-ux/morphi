"""Nora Decide — система принятия решений, целей и планирования.

Нора может:
  — Ставить себе цели («изучить привычку пользователя вставать в 7 утра»)
  — Планировать шаги для достижения целей
  — Принимать решения на основе приоритетов
  — Оценивать свои действия (что сработало, что нет)
"""

import json
import logging
import random
import time
from pathlib import Path
from typing import Optional

from core.nora_storage_safe import versioned, write_json

log = logging.getLogger(__name__)

GOALS_FILE = "goals.json"


class Goal:
    def __init__(self, description: str, priority: float = 0.5,
                 goal_type: str = "learn", goal_id: str = None):
        self.id = goal_id or f"goal-{int(time.time())}"
        self.description = description
        self.priority = priority
        self.goal_type = goal_type  # learn, observe, automate, improve
        self.created = time.time()
        self.status = "active"  # active, in_progress, completed, abandoned
        self.progress = 0.0
        self.steps: list[str] = []
        self.result: Optional[str] = None

    def to_dict(self) -> dict:
        return self.__dict__.copy()

    @classmethod
    def from_dict(cls, d: dict):
        g = cls(d["description"], d.get("priority", 0.5),
                d.get("goal_type", "learn"), d.get("id"))
        g.created = d.get("created", time.time())
        g.status = d.get("status", "active")
        g.progress = d.get("progress", 0.0)
        g.steps = d.get("steps", [])
        g.result = d.get("result")
        return g


class DecisionEngine:
    def __init__(self, cogito=None, memory=None):
        self.cogito = cogito
        self.memory = memory
        self.goals: list[Goal] = []
        self._load()

    def _load(self):
        p = Path(GOALS_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.goals = [Goal.from_dict(g) for g in data.get("goals", [])]
            except Exception:
                pass

    def save(self):
        write_json(GOALS_FILE, versioned({"goals": [g.to_dict() for g in self.goals]}))

    # ─── Постановка целей ──────────────────────────────────
    def set_goal(self, description: str, priority: float = 0.5,
                 goal_type: str = "learn") -> Goal:
        g = Goal(description, priority, goal_type)
        if goal_type == "learn":
            g.steps = ["собрать данные", "проанализировать", "сделать вывод"]
        elif goal_type == "observe":
            g.steps = ["наблюдать 7 дней", "записать паттерны", "предложить улучшение"]
        elif goal_type == "automate":
            g.steps = ["понять задачу", "написать сценарий", "протестировать"]
        else:
            g.steps = ["определить задачу", "выполнить", "оценить результат"]
        self.goals.append(g)
        self.save()
        log.info("🎯 Новая цель: %s (приоритет %.1f)", description, priority)
        return g

    def auto_set_goals(self, frequent_intents: list = None):
        """Нора сам ставит себе цели на основе активности."""
        if not frequent_intents:
            return

        top_intent = frequent_intents[0][0] if frequent_intents else None
        if not top_intent:
            return

        auto_goals = {
            "time": "Научиться предсказывать, когда пользователь спросит время, и отвечать быстрее",
            "weather": "Запомнить предпочтения пользователя по погоде",
            "joke": "Собрать коллекцию шуток и запоминать, какие нравятся больше",
            "smart_home_light": "Выучить сценарии освещения по времени суток",
            "morning_routine": "Оптимизировать утреннюю рутину под пользователя",
        }

        if top_intent in auto_goals:
            existing = [g for g in self.goals if g.status == "active" and top_intent in g.description.lower()]
            if not existing:
                self.set_goal(auto_goals[top_intent], 0.4, "learn")

    # ─── Выполнение ─────────────────────────────────────────
    def get_active_goals(self) -> list[Goal]:
        return [g for g in self.goals if g.status in ("active", "in_progress")]

    def complete_goal(self, goal_id: str, result: str):
        for g in self.goals:
            if g.id == goal_id:
                g.status = "completed"
                g.progress = 1.0
                g.result = result
                self.save()
                log.info("✅ Цель выполнена: %s — %s", g.description, result)
                return True
        return False

    def next_step(self) -> Optional[Goal]:
        """Возвращает цель, над которой нужно работать сейчас."""
        active = self.get_active_goals()
        if not active:
            return None
        active.sort(key=lambda g: g.priority, reverse=True)
        return active[0]

    # ─── Планирование ───────────────────────────────────────
    def plan_today(self) -> list[str]:
        """План на день: что делать."""
        plan = []
        for g in self.get_active_goals():
            plan.append(f"Цель: {g.description} (прогресс: {int(g.progress * 100)}%)")
            if g.steps:
                plan.append(f"  Следующий шаг: {g.steps[0]}")
        if not plan:
            plan.append("На сегодня целей нет. Наблюдаю и учусь.")
        return plan

    def format_plan(self) -> str:
        steps = self.plan_today()
        return "План на сегодня:\n" + "\n".join(steps)

    # ─── Принятие решений ───────────────────────────────────
    def decide(self, options: list[str], context: str = "") -> str:
        """Принимает решение на основе целей и приоритетов."""
        if not options:
            return "Нет вариантов для выбора."
        active = self.get_active_goals()
        if active:
            top = active[0]
            for option in options:
                if top.description.lower() in option.lower():
                    return option
        return random.choice(options)

    def evaluate(self, action: str, success: bool):
        """Оценивает, сработало ли действие."""
        log.info("Оценка: %s — %s", action, "✅ успех" if success else "❌ неудача")
        if success and self.cogito:
            self.cogito._add_thought(f"Действие «{action}» сработало. Запомню.",
                                     "reflection", "internal", 0.6)
        elif not success and self.cogito:
            self.cogito._add_thought(f"Действие «{action}» не сработало. Надо искать другой подход.",
                                     "reflection", "internal", 0.7)
