# Плагины Норы

Любой `.py`-файл в `plugins/` загружается автоматически при старте
(`system/nora_plugins.py → discover_plugins()`).

## Минимальный плагин

```python
# plugins/my_plugin.py

PLUGIN_INFO = {
    "name": "Мой плагин",
    "version": "1.0",
    "description": "Пример плагина",
}


def plugin_init():
    """Вызывается при загрузке (опционально)."""
    print("Плагин загружен!")


def register_skills(registry: dict):
    """Регистрирует навыки в глобальном SKILL_REGISTRY (опционально).

    Ключ = имя интента из NLU, значение = функция навыка.
    """
    registry["my_skill"] = skill_my


def skill_my(**kw):
    """Навык. Доступные kw: params, text, brain, personality, vision,
    reminders, presence, daily, context, automations, health, notes, ..."""
    return "Привет из плагина!"
```

## Как это работает

1. `discover_plugins()` сканирует `plugins/*.py` (файлы с `_` в начале игнорируются).
2. Модуль с переменной `PLUGIN_INFO` попадает в `PLUGIN_REGISTRY`.
3. `register_plugin_intents()` вызывает `register_skills(SKILL_REGISTRY)`, если он есть.
4. NLU определяет интент → Executor вызывает функцию навыка.

## Добавление своего интента

Интенты задаются в `core/nora_nlu.py` (список `patterns`). Для плагина
можно переиспользовать существующий интент (например `conversation` с
низкой уверенностью) или добавить паттерн:

```python
# core/nora_nlu.py, в список patterns:
("my_skill", r"(моя фраза|ещё фраза)"),
```

## Примеры готовых плагинов

- `plugins/sandbox/` — изолированная песочница для экспериментов
  (`system/nora_sandbox.py`)

## Отладка

- Логи загрузки: `logs/nora.log`, строки «Плагин загружен: …»
- Ошибка в плагине не роняет ядро — она логируется и плагин пропускается.
