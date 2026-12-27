"""Пример плагина Норы: статут двига.

Показывает контракт плагина:
  - PLUGIN_INFO обязателен (иначе плагин отклоняется);
  - навыки регистрируются через register_skills;
  - каждый навык выполняется в изоляции — исключение внутри него
    не приведёт к «Произошла ошибка при выполнении команды» у пользователя.
"""

PLUGIN_INFO = {
    "name": "Статус двига",
    "version": "1.0",
    "description": "Диагностика автомобиля: масло, шины, двигатель",
    "nora_api": 2,
    "intents": ["car_oil", "car_tires"],
}


def _oil(**kwargs):
    return "Масло: замена через 1200 км. Уровень в норме."


def _tires(**kwargs):
    raise RuntimeError("датчик давления не отвечает")  # демонстрация изоляции


def register_skills(registry: dict):
    registry["car_oil"] = _oil
    registry["car_tires"] = _tires
