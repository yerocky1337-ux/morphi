"""Nora Deps — контейнер зависимостей для Executor.

Раньше Executor.execute() принимал 30 keyword-аргументов, и каждый вызов
в nora_main.py передавал их вручную. Из-за этого в server_mode забыли
передать `food` — и режим MQTT падал с TypeError.

Теперь зависимости собираются один раз в main() и передаются объектом.
"""

from dataclasses import dataclass
from typing import Any


@dataclass
class Deps:
    """Все сервисы Норы, доступные навыкам.

    Поля по умолчанию None — модуль можно запускать в урезанном виде
    (например, только для тестов NLU или для mini-режима).
    """

    brain: Any = None
    personality: Any = None
    speech: Any = None
    vision: Any = None
    reminders: Any = None
    presence: Any = None
    daily: Any = None
    context: Any = None
    automations: Any = None
    health: Any = None
    profiles: Any = None
    guest: Any = None
    conditions: Any = None
    alerts: Any = None
    learning: Any = None
    followme: Any = None
    notes: Any = None
    alarms: Any = None
    atmosphere: Any = None
    patrol: Any = None
    eco: Any = None
    dreams: Any = None
    silence: Any = None
    food: Any = None
    music: Any = None
    calendar: Any = None
    emotion: Any = None
    extra: Any = None
    faces: Any = None
    roster: Any = None
    stream: Any = None
    cogito: Any = None
    memory: Any = None
    decide: Any = None

    # ─── Служебные (не передаются навыкам) ──────────────────────
    nlu: Any = None
    executor: Any = None
    proactive: Any = None
    scheduler: Any = None

    _HIDDEN_FROM_SKILLS = ("nlu", "executor", "proactive", "scheduler")

    def as_kwargs(self) -> dict:
        """Плоский dict для вызова навыка через **kwargs."""
        return {
            k: v for k, v in self.__dict__.items()
            if k != "brain" and k not in self._HIDDEN_FROM_SKILLS
        }

    def __contains__(self, name: str) -> bool:
        """'food' in deps — читаемая проверка наличия сервиса."""
        return getattr(self, name, None) is not None

    def get(self, name: str, default=None):
        return getattr(self, name, default)
