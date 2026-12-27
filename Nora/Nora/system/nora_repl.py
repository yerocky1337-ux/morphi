"""Nora REPL — продвинутый CLI: цвета, история, отладка."""

import logging
import os
import readline
from pathlib import Path

log = logging.getLogger(__name__)

HISTORY_FILE = ".nora_history"


class NoraREPL:
    """REPL-режим с историей, автодополнением, отладкой."""

    def __init__(self):
        self.debug_mode = False
        self.history_path = Path.home() / HISTORY_FILE
        self._setup_history()
        self._commands = [
            "время", "дата", "шутка", "факт", "совет", "история",
            "сон", "тренды", "диагностика", "команды",
            "привет", "пока", "спасибо",
            "свет", "уборка", "музыка", "кино", "игры",
            "где я", "что видишь",
            "ещё", "другую", "продолжи",
            "автоматизации", "напомни",
            "отладка", "выход", "help",
        ]

    def _setup_history(self):
        try:
            readline.read_history_file(self.history_path)
        except (FileNotFoundError, PermissionError):
            pass
        import atexit
        atexit.register(lambda: readline.write_history_file(self.history_path))

    def set_debug(self, enabled: bool):
        self.debug_mode = enabled
        log.info("REPL отладка: %s", "вкл" if enabled else "выкл")

    def format_prompt(self):
        return "\n→ "

    def print_response(self, response: str, mood: str = None, debug_info: str = None):
        if self.debug_mode and debug_info:
            print(f"  🐛 {debug_info}")
        mood_str = f" ({mood})" if mood else ""
        print(f"Нора{mood_str}: {response}")

    def print_intro(self, personality):
        os.system("clear" if os.name == "posix" else "cls")
        print("=" * 50)
        print("  НОРА — REPL-режим")
        print("  Команды: help, отладка, выход")
        print("=" * 50)
        print(personality.greet() if personality else "Нора запущен.")

    def print_help(self, skill_names: list[str] = None):
        print("📋 Доступные команды:")
        categories = {
            "📅 Время": ["сколько времени", "какое сегодня число", "дата"],
            "🎉 Развлечения": ["расскажи шутку", "интересный факт", "совет дня", "расскажи историю", "что тебе снилось"],
            "🧠 Память": ["запомни...", "что ты обо мне знаешь", "забудь..."],
            "🏠 Дом": ["включи свет", "уберись", "доброе утро", "спокойной ночи"],
            "🎬 Кoнтент": ["кино", "поиграть", "почитать", "музыка"],
            "🔧 Система": ["диагностика", "тренды", "статус", "автоматизации", "напомни"],
            "💡 Контекст": ["ещё", "другую", "продолжи", "что мы обсуждали"],
            "❔ Другое": ["привет", "как дела", "спасибо", "команды", "отладка"],
        }
        for cat, cmds in categories.items():
            print(f"  {cat}: {', '.join(cmds)}")
