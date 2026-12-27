"""Nora Atmosphere — атмосферные сценарии.

«дождь» → шум дождя + тёплый свет + аромадиффузор
«кафе» → лёгкий джаз, приглушённый свет, звук кофемашины
«библиотека» → тишина, лампа для чтения, звук страниц
«космос» → ambient, RGB-ленты синим, звёзды на потолок
«лес» → пение птиц, зелёный свет, свежий воздух
«камин» → треск огня, красный свет, тепло
"""

import logging
import random

log = logging.getLogger(__name__)

SCENES = {
    "дождь": {
        "emoji": "🌧️",
        "description": "Шум дождя, тёплый свет, уют",
        "light_temp": "2700K",
        "light_brightness": 30,
        "sound": "rain.mp3",
        "rgb": (60, 70, 100),
    },
    "кафе": {
        "emoji": "☕",
        "description": "Лёгкий джаз, приглушённый свет, аромат кофе",
        "light_temp": "3000K",
        "light_brightness": 40,
        "sound": "jazz.mp3",
        "rgb": (80, 60, 40),
    },
    "библиотека": {
        "emoji": "📚",
        "description": "Тишина, лампа для чтения, уютное кресло",
        "light_temp": "3500K",
        "light_brightness": 60,
        "sound": "pages.mp3",
        "rgb": (100, 90, 70),
    },
    "космос": {
        "emoji": "🌌",
        "description": "Эмбиент, синий свет, звёзды на потолке",
        "light_temp": "6500K",
        "light_brightness": 20,
        "sound": "space.mp3",
        "rgb": (10, 20, 80),
    },
    "лес": {
        "emoji": "🌲",
        "description": "Пение птиц, зелёный свет, свежий воздух",
        "light_temp": "4000K",
        "light_brightness": 50,
        "sound": "forest.mp3",
        "rgb": (40, 80, 30),
    },
    "камин": {
        "emoji": "🔥",
        "description": "Треск огня, красный свет, тепло",
        "light_temp": "2200K",
        "light_brightness": 25,
        "sound": "fireplace.mp3",
        "rgb": (90, 40, 20),
    },
    "океан": {
        "emoji": "🌊",
        "description": "Волны, голубой свет, бриз",
        "light_temp": "5000K",
        "light_brightness": 35,
        "sound": "ocean.mp3",
        "rgb": (20, 60, 90),
    },
    "звёздное небо": {
        "emoji": "✨",
        "description": "Тишина, мерцающие огоньки, глубокий синий",
        "light_temp": "3000K",
        "light_brightness": 15,
        "sound": "silence.mp3",
        "rgb": (5, 10, 50),
    },
}

_RESPONSES = {
    "дождь": [
        "Включаю дождь. Шум воды, тёплый свет, уютная атмосфера.",
        "Дождь пошёл... внутри. Расслабляйтесь, сэр.",
        "Создаю атмосферу дождя. Слышите? Это не настоящий дождь, но звук приятный.",
    ],
    "кафе": [
        "Открываю ваше любимое кафе. Джаз, кофе, уют.",
        "Режим кафе: приглушённый свет, хорошая музыка, аромат кофе... виртуально.",
        "Добро пожаловать в кафе. Сегодня в меню: уют и спокойствие.",
    ],
    "библиотека": [
        "Тишина. Лампы для чтения. Книги ждут. Приятного чтения, сэр.",
        "Библиотечный режим: ни звука, кроме шелеста страниц.",
        "Включаю режим читального зала. Сосредоточьтесь, сэр.",
    ],
    "космос": [
        "Запускаю космос. Звёзды, эмбиент, бесконечность.",
        "Мы в космосе, сэр. Посмотрите на звёзды. Они прекрасны.",
        "Космическая атмосфера активирована. Гравитация отключена. Шучу.",
    ],
    "лес": [
        "Переношу вас в лес. Птицы поют, воздух свеж. Красота.",
        "Зелёный шум и свет. Лесная атмосфера запущена.",
        "В лесу хорошо. Даже виртуальном. Наслаждайтесь, сэр.",
    ],
    "камин": [
        "Зажигаю камин. Треск дров, тёплый свет, уют.",
        "Камин горит. Согревайтесь, сэр. Хотя бы виртуально.",
        "Треск огня и красный свет. Идеальный вечер у камина.",
    ],
    "океан": [
        "Волны, бриз, бескрайняя гладь. Океанская атмосфера запущена.",
        "Шум прибоя успокаивает. Даже если вы далеко от моря.",
        "Океан. Слышите волны? Они навевают спокойствие.",
    ],
    "звёздное небо": [
        "Звёзды зажглись. Миллионы огней в ночном небе.",
        "Создаю звёздное небо. Загадайте желание.",
        "Тишина и звёзды. Лучшее, что можно предложить ночью.",
    ],
}


class AtmosphereEngine:
    def __init__(self):
        self.current_scene: str = None

    def activate(self, scene_name: str) -> str:
        scene_name = scene_name.lower().strip()
        if scene_name not in SCENES:
            return f"Атмосфера «{scene_name}» не найдена. Доступно: {', '.join(SCENES.keys())}"

        self.current_scene = scene_name
        scene = SCENES[scene_name]
        response = random.choice(_RESPONSES.get(scene_name, [scene["description"]]))

        # HA-команды (для интеграции с умным домом)
        ha_commands = []
        if scene.get("light_temp"):
            ha_commands.append(f"light/temperature/{scene['light_temp']}")
        if scene.get("light_brightness"):
            ha_commands.append(f"light/brightness/{scene['light_brightness']}")
        if scene.get("rgb"):
            ha_commands.append(f"light/rgb/{'_'.join(map(str, scene['rgb']))}")

        log.info("Атмосфера: %s — %s", scene_name, scene["description"])
        return response

    def list_scenes(self) -> str:
        lines = ["🎭 Атмосферные сценарии:"]
        for name, scene in SCENES.items():
            lines.append(f"  {scene['emoji']} {name.title()} — {scene['description']}")
        return "\n".join(lines)
