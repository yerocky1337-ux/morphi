"""Nora Learning — обучение: пользователь + самогенерация команд."""

import json
import logging
from datetime import datetime
from pathlib import Path

log = logging.getLogger(__name__)

LEARNED_FILE = "learned_commands.json"
GENERATED_FILE = "generated_commands.json"

_GENERATIONS = {
    "time": {"trigger": "точное время", "action": "сколько времени"},
    "weather": {"trigger": "прогноз на сегодня", "action": "какая погода"},
    "joke": {"trigger": "пошути", "action": "расскажи шутку"},
    "smart_home_light": {"trigger": "включи весь свет", "action": "включи свет"},
    "search_internet": {"trigger": "поищи новости", "action": "найди в интернете новости"},
    "motivation": {"trigger": "подними настроение", "action": "нужна мотивация"},
    "clean_home": {"trigger": "генеральная уборка", "action": "уберись"},
    "focus_mode": {"trigger": "глубокая работа", "action": "режим фокус"},
}


class LearningEngine:
    def __init__(self, brain=None):
        self.brain = brain
        self.learned_commands: list[dict] = []
        self.generated_commands: list[dict] = []
        self.new_generated_today: list[dict] = []
        self._load()

    def _load(self):
        for fname, attr in [(LEARNED_FILE, "learned_commands"),
                           (GENERATED_FILE, "generated_commands")]:
            p = Path(fname)
            if p.exists():
                try:
                    setattr(self, attr, json.loads(p.read_text()))
                except Exception:
                    setattr(self, attr, [])

    def save_learned(self):
        Path(LEARNED_FILE).write_text(
            json.dumps(self.learned_commands, ensure_ascii=False, indent=2))

    def save_generated(self):
        Path(GENERATED_FILE).write_text(
            json.dumps(self.generated_commands, ensure_ascii=False, indent=2))

    def learn_command(self, trigger: str, action: str) -> str:
        trigger = trigger.lower().strip().strip(".,!")
        entry = {"trigger": trigger, "action": action,
                 "created": datetime.now().isoformat()}
        # Проверка дубликатов
        for existing in self.learned_commands + self.generated_commands:
            if existing["trigger"] == trigger:
                return f"Команда «{trigger}» уже существует."
        self.learned_commands.append(entry)
        self.save_learned()
        log.info("Обучено: '%s' → '%s'", trigger, action)
        return f"Запомнил: когда вы говорите «{trigger}», я делаю «{action}»."

    def check_learned(self, user_text: str):
        t = user_text.lower().strip()
        for cmd in self.learned_commands + self.generated_commands:
            if cmd["trigger"] in t:
                return cmd["action"]
        return None

    def list_learned(self) -> str:
        lines = []
        for label, cmds in [("Выученные", self.learned_commands),
                            ("Сгенерированные", self.generated_commands)]:
            if cmds:
                lines.append(f"📖 {label}:")
                for i, cmd in enumerate(cmds, 1):
                    lines.append(f"  {i}. «{cmd['trigger']}» → {cmd['action']}")
        return "\n".join(lines) if lines else "Нет выученных команд."

    def generate_from_frequent(self, frequent_intents: list[tuple[str, int]]):
        if not frequent_intents:
            return None
        top_intent = frequent_intents[0][0]
        if top_intent not in _GENERATIONS:
            return None
        new = dict(_GENERATIONS[top_intent])
        # Проверка дубликатов
        for existing in self.learned_commands + self.generated_commands:
            if existing["trigger"] == new["trigger"]:
                return None
        new["generated"] = True
        new["created"] = datetime.now().isoformat()
        self.generated_commands.append(new)
        self.new_generated_today.append(new)
        self.save_generated()
        log.info("Новая команда: %s → %s", new["trigger"], new["action"])
        return new

    def get_new_generated(self) -> list[dict]:
        return self.new_generated_today
