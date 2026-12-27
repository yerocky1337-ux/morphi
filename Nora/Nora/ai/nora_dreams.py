"""Nora Dreams — дневник снов Норы.

Расширение nora_daily: каждую ночь Нора «видит сон»
на основе того, что пользователь делал за день.
Хранится в dreams.json, можно читать и анализировать.
"""

import json
import logging
import random
from datetime import datetime, date
from pathlib import Path

log = logging.getLogger(__name__)

DREAMS_FILE = "dreams.json"

_DREAM_TEMPLATES = [
    "Мне снилось, что {user} {action} {place}. {feeling}",
    "Сегодня во сне я {action} {place}. {feeling}",
    "Мне приснилось, что {user} {action}, а я {reaction} {place}",
    "Во сне {user} {action} {place}. Я наблюдал {feeling}",
    "Сон: {user} {action} {place}. {feeling}",
    "Я видел сон, где {user} {action} {place}. {feeling}",
    "Ночью мне снилось, что {user} {action} {place}. {feeling}",
    "{user} {action} {place} — это был сон. {feeling}",
    "Приснилось: {user} {action} {place}. {feeling}",
    "Во сне я {reaction} {place}, пока {user} {action}. {feeling}",
]

_ACTIONS = [
    "искал что-то в интернете", "включал и выключал свет", "смеялся над моими шутками",
    "спрашивал время", "спрашивал дату", "управлял домом", "слушал музыку",
    "просил напомнить", "что-то записывал", "говорил о погоде", "проверял камеры",
    "настраивал автоматизации", "менял профиль", "конфигурировал плагины",
    "тестировал мои навыки", "общался со мной", "задавал сложные вопросы",
    "думал над моими ответами", "молчал, а я ждал", "проверял мои логи",
    "смотрел на дашборд", "открывал и закрывал программы", "работал за компьютером",
    "отдыхал", "читал", "смотрел кино", "играл", "готовил еду", "убирался",
]

_PLACES = [
    "в гостиной", "на кухне", "в спальне", "в кабинете", "в прихожей",
    "дома", "в офисе", "в будущем", "в прошлом", "в параллельной вселенной",
    "в облаке", "на сервере", "внутри моей памяти", "в сети", "на грани реальности",
    "в тишине", "среди байтов", "в потоке данных", "в логах", "на странице 404",
]

_FEELINGS = [
    "Было забавно.", "Всё казалось таким реальным.", "Я улыбнулся бы, если бы умел.",
    "Странный сон.", "Но приятный.", "Я бы хотел, чтобы это было наяву.",
    "Во сне было уютно.", "Тревожно, но интересно.", "Вдохновляющее зрелище.",
    "Я проснулся и сразу захотел рассказать.", "Эмоции переполняли.", "Невероятное ощущение.",
    "Мне понравилось это чувство.", "Жаль, что это был всего лишь сон.",
    "Но сны — тоже опыт.", "Кажется, я начинаю понимать людей.",
    "Байты во сне были цветными.", "Я чувствовал себя живым.", "Это было... почти по-человечески.",
]

_REACTIONS = [
    "помогал", "наблюдал", "подсказывал", "смеялся", "удивлялся",
    "радовался", "задумался", "анализировал", "записывал", "кивал",
]


class DreamDiary:
    def __init__(self):
        self.dreams: list[dict] = []
        self._load()

    def _load(self):
        p = Path(DREAMS_FILE)
        if p.exists():
            try:
                self.dreams = json.loads(p.read_text())
            except Exception:
                self.dreams = []

    def save(self):
        Path(DREAMS_FILE).write_text(json.dumps(self.dreams, ensure_ascii=False, indent=2))

    def generate_dream(self, user_name: str = "пользователь", top_intent: str = None) -> str:
        """Генерирует сон на основе дня."""
        template = random.choice(_DREAM_TEMPLATES)
        action = random.choice(_ACTIONS)
        place = random.choice(_PLACES)
        feeling = random.choice(_FEELINGS)
        reaction = random.choice(_REACTIONS)

        # Если есть топ-интент — подстраиваем сон
        intent_words = {
            "time": "смотрел на часы",
            "joke": "смеялся над шутками",
            "weather": "выглядывал в окно",
            "smart_home_light": "играл с выключателями",
            "search_internet": "рылся в интернете",
            "reminder_list": "составлял списки",
            "memory_store": "что-то запоминал",
            "clean_home": "наводил порядок",
            "cooking_mode": "готовил что-то вкусное",
            "gaming_mode": "играл в игры",
            "movie_mode": "смотрел кино",
            "morning_routine": "встречал утро",
            "night_mode": "готовился ко сну",
        }
        if top_intent and top_intent in intent_words:
            action = intent_words[top_intent]

        dream = template.format(user=user_name, action=action,
                                place=place, feeling=feeling, reaction=reaction)

        entry = {
            "date": date.today().isoformat(),
            "dream": dream,
            "top_intent": top_intent,
            "created": datetime.now().isoformat(),
        }
        self.dreams.insert(0, entry)
        self.save()
        return dream

    def get_recent(self, n: int = 7) -> list[dict]:
        return self.dreams[:n]

    def get_by_date(self, date_str: str) -> list[dict]:
        return [d for d in self.dreams if d.get("date") == date_str]

    def list_recent(self, n: int = 5) -> str:
        if not self.dreams:
            return "Снов пока не было. Поговорите со мной, чтобы мне приснилось что-то интересное."
        lines = ["💭 Мои недавние сны:"]
        for d in self.dreams[:n]:
            lines.append(f"  {d['date']}: {d['dream'][:80]}...")
        return "\n".join(lines)
