"""
Нора — голосовой ассистент. Точка входа.

Запуск:  python3 main.py
Команды в консоли: стоп, выход, статус.
"""

import datetime
import os
import sys
import threading

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from brain import Brain  # noqa: E402

WAKE_WORDS = ("нора", "норы", "дзверс", "норе")
EXIT_WORDS = ("выход", "quit", "exit", "пока нора", "отбой")


class Nora:
    def __init__(self):
        self.brain = Brain()
        self.awake = True  # в консоли всегда на связи
        self.running = True

    # ---------- разбор ----------

    def is_wake(self, text):
        low = text.lower()
        return any(w in low for w in WAKE_WORDS)

    def strip_wake(self, text):
        out = text
        for w in WAKE_WORDS:
            out = out.lower().replace(w, "")
        return out.strip(" ,.!?")

    # ---------- цикл ----------

    def run(self):
        print()
        print("  ╔══════════════════════════════════════╗")
        print("  ║        N O R A         v 2 . 0       ║")
        print("  ║   голосовой ассистент — онлайн       ║")
        print("  ╚══════════════════════════════════════╝")
        print()
        now = datetime.datetime.now()
        greet = ("Доброе утро" if 5 <= now.hour < 12 else
                 "Добрый день" if 12 <= now.hour < 18 else
                 "Добрый вечер" if 18 <= now.hour < 23 else
                 "Рад бдить в столь поздний час")
        self.brain.speak(f"{greet}, {self.brain.user}. Я на связи.")
        print("  Скажите «Нора» или наберите команду. «выход» — покинуть.\n")

        while self.running:
            try:
                text = input("  вы › ").strip()
            except (EOFError, KeyboardInterrupt):
                print()
                self.running = False
                break
            if not text:
                continue
            self.handle(text)

        self.brain.speak("Отключаюсь. До связи, сэр.")
        print("  Нора отключился.")

    def handle(self, text):
        low = text.lower()

        if any(w in low for w in EXIT_WORDS):
            self.running = False
            return
        if low in ("стоп", "прекрати", "молчи"):
            self.brain.voice.stop_speaking()
            print("  нора › прервано.")
            return
        if low == "статус":
            v = self.brain.voice
            print(f"  нора › микрофон: {'OK' if (v.microphone or v._sd_available) else 'НЕТ'}"
                  f" | динамики: {'OK' if v.speaker else 'тихий режим'}"
                  f" | mic_enabled: {self.brain.mic_enabled}")
            return

        command = self.strip_wake(text) if self.is_wake(text) else text
        if not command:
            self.brain.speak("Я весь внимание, сэр.")
            return

        answer = self.brain.process(command)
        if answer:
            print(f"  нора › {answer}")
            self.brain.speak(answer)
        else:
            print("  нора › ...")


if __name__ == "__main__":
    Nora().run()
