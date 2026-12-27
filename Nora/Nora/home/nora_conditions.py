"""Nora Conditions — сценарии с условиями (если-то).

Каждый сценарий: если условие выполняется → выполнить действие.
Условия: время, температура, присутствие, день недели, освещённость.
"""

import json
import logging
from datetime import datetime
from pathlib import Path

log = logging.getLogger(__name__)

CONDITIONS_FILE = "conditions.json"

BUILTIN_CONDITIONS = [
    {
        "name": "Темно → шторы",
        "if": {"time_after": "20:00", "is_home": True},
        "then": "закрой шторы, включи свет",
        "enabled": False,
    },
    {
        "name": "Холодно → обогрев",
        "if": {"temperature_below": 18},
        "then": "включи обогрев",
        "enabled": False,
    },
    {
        "name": "Никого нет → эко",
        "if": {"nobody_home": True},
        "then": "энергосбережение",
        "enabled": True,
    },
    {
        "name": "Утро буднего дня",
        "if": {"time_after": "07:00", "time_before": "08:30", "days": "mon-fri"},
        "then": "доброе утро",
        "enabled": False,
    },
]


class ConditionEngine:
    def __init__(self):
        self.conditions: list[dict] = []
        self._load()

    def _load(self):
        p = Path(CONDITIONS_FILE)
        if p.exists():
            try:
                self.conditions = json.loads(p.read_text())
                return
            except Exception:
                pass
        self.conditions = list(BUILTIN_CONDITIONS)
        self.save()

    def save(self):
        Path(CONDITIONS_FILE).write_text(json.dumps(self.conditions, ensure_ascii=False, indent=2))

    def check_all(self, presence=None, temperature: float = None) -> list[str]:
        now = datetime.now()
        triggered = []

        for cond in self.conditions:
            if not cond.get("enabled", True):
                continue
            if self._evaluate(cond.get("if", {}), now, presence, temperature):
                triggered.append(cond["then"])
                log.info("Условие сработало: %s → %s", cond["name"], cond["then"])

        return triggered

    def _evaluate(self, if_clause: dict, now: datetime, presence, temperature: float) -> bool:
        for key, val in if_clause.items():
            if key == "time_after":
                h, m = map(int, val.split(":"))
                if now.hour < h or (now.hour == h and now.minute < m):
                    return False
            elif key == "time_before":
                h, m = map(int, val.split(":"))
                if now.hour > h or (now.hour == h and now.minute > m):
                    return False
            elif key == "days":
                if val == "mon-fri" and now.weekday() >= 5:
                    return False
                if val == "weekend" and now.weekday() < 5:
                    return False
            elif key == "is_home":
                if presence and not presence.is_home:
                    return False
            elif key == "nobody_home":
                if presence and presence.is_home:
                    return False
            elif key == "temperature_below":
                if temperature is not None and temperature >= val:
                    return False
        return True

    def add(self, name: str, if_clause: dict, then_action: str):
        self.conditions.append({"name": name, "if": if_clause, "then": then_action, "enabled": True})
        self.save()

    def list_conditions(self) -> str:
        lines = []
        for c in self.conditions:
            status = "✅" if c.get("enabled", True) else "⏸️"
            lines.append(f"  {status} {c['name']}: если {c['if']} → {c['then']}")
        return "Условия:\n" + "\n".join(lines) if lines else "Нет условий."
