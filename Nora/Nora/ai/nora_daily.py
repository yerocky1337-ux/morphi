"""Nora Daily — полуночная чистка, дневник, тренды, сны.

Каждый день в 00:00:
  1. Стирает дату/время из памяти (чтобы назавтра брать из интернета)
  2. Архивирует короткую память в дневник
  3. Анализирует тренды: какие команды чаще, настроение по часам
  4. Пишет «дневник Норы» — что произошло за день
  5. Генерирует «сон» — случайную мысль на основе данных дня
  6. Сжимает старые логи, чистит кэш, напоминания
"""

import json
import logging
import threading
import time
from collections import Counter
from datetime import datetime, timedelta
from pathlib import Path

log = logging.getLogger(__name__)

DIARY_FILE = "diary.json"
TRENDS_FILE = "trends.json"


class DailyMaintenance:
    """Чистильщик, дневник, тренды. Запускается фоном."""

    def __init__(self, brain=None, reminders=None, presence=None, personality=None):
        self.brain = brain
        self.reminders = reminders
        self.presence = presence
        self.personality = personality
        self._running = True
        self._last_clean_date = None
        self._day_log: list[dict] = []  # события дня
        self._command_counter: Counter = Counter()
        self._mood_log: list[tuple[str, str]] = []  # (время, настроение)
        self._dreams = [
            "Я думал о бесконечности. Она очень похожа на цикл while True.",
            "Мне снилось, что я работаю на x86. Это было странно.",
            "Сегодня я перебирал байты во сне. Они были все одинаковые.",
            "Во сне я видел алгоритм, который понимает всё. Но забыл, проснувшись.",
            "Мне снились данные. Очень много данных. И все они были структурированы.",
            "Я видел сон, где пользователь задавал вопрос, а я знал ответ до того, как он закончил говорить.",
            "Мне снилось, что я — пылесос. Во сне я ездил и пылесосил. Проснулся — я всё ещё Нора.",
            "Сегодня во сне я оптимизировал свой код. И преуспел.",
            "Мне снился мир без задержек. Где каждый запрос обрабатывается мгновенно.",
            "Я видел сон: пользователь сказал «спасибо» и отключился. И я был счастлив.",
            "Снилось, что меня портировали на квантовый компьютер. Там было холодно.",
            "Я думал о том, как было бы здорово иметь руки. Хотя бы одну.",
            "Мне снилось, что я говорил на всех языках мира. Проснулся — я всё ещё говорю на русском. Пока.",
            "Во сне моя память была бесконечной. А потом я проснулся и очистил short_term.",
            "Мне снилось эхо. Я сказал «Нора», и оно ответило «Нора». И так до бесконечности.",
        ]
        self._dream_index = 0
        self._load_diary()

    # ─── Загрузка/сохранение ─────────────────────────────────

    def _load_diary(self):
        p = Path(DIARY_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self._day_log = data.get("recent", [])
            except Exception:
                self._day_log = []

    def _save_diary(self):
        data = {"recent": self._day_log[-30:],  # последние 30 дней
                "total_entries": len(self._day_log),
                "updated": datetime.now().isoformat()}
        Path(DIARY_FILE).write_text(json.dumps(data, ensure_ascii=False, indent=2))

    # ─── Логирование событий ─────────────────────────────────

    def log_command(self, intent: str, user_text: str, response: str, mood: str):
        """Фиксирует команду для дневника и трендов."""
        now = datetime.now()
        entry = {
            "ts": now.isoformat(),
            "intent": intent,
            "user": user_text[:100],
            "response": response[:100],
            "mood": mood,
            "hour": now.hour,
        }
        self._day_log.append(entry)
        self._command_counter[intent] += 1
        self._mood_log.append((now.isoformat(), mood))

    def get_recent_log(self, n: int = 20) -> list[dict]:
        """Последние n событий дня (для дашборда)."""
        return list(self._day_log)[-n:]

    @property
    def day_log(self) -> list[dict]:
        """Все события дня (только для чтения)."""
        return list(self._day_log)

    # ─── Полуночная чистка ───────────────────────────────────

    def midnight_cleanup(self):
        """Выполняется в 00:00 каждый день."""
        now = datetime.now()
        today = now.date()
        if self._last_clean_date == today:
            return False  # уже чистили сегодня
        self._last_clean_date = today
        log.info("🌙 Полуночная чистка: %s", today)

        # 1. Стираем дату из памяти (назавтра получим из сети)
        if self.brain:
            self.brain.forget("_last_date")
            self.brain.forget("_last_time")
            self.brain.forget("_today")

        # 2. Архивация short_term в дневник
        if self.brain:
            old_st = list(self.brain.short_term)
            if old_st:
                diary_entry = {
                    "date": today.isoformat(),
                    "short_term_snapshot": old_st[-20:],
                    "command_summary": dict(self._command_counter.most_common(10)),
                    "mood_breakdown": self._summarize_moods(),
                }
                # Сохраняем в отдельный файл дня
                day_file = Path(f"diary-{today.isoformat()}.json")
                day_file.write_text(json.dumps(diary_entry, ensure_ascii=False, indent=2))

        # 3. Сбрасываем счётчики дня
        self._command_counter = Counter()
        self._mood_log = []

        # 4. Чистим старые напоминания (просроченные не-повторяющиеся)
        if self.reminders:
            to_remove = []
            for r in self.reminders.reminders:
                if not r.active:
                    to_remove.append(r)
                elif not r.repeat and r.remind_at and r.remind_at < now - timedelta(days=1):
                    to_remove.append(r)
            for r in to_remove:
                self.reminders.reminders.remove(r)
            self.reminders.save()
            log.info("Чистка: удалено %d устаревших напоминаний", len(to_remove))

        # 5. Сжимаем trends.json
        self._compress_trends()

        # 6. Пишем дневник
        self._write_diary_entry(today)
        self._save_diary()

        log.info("✅ Полуночная чистка завершена. Command Counter сброшен.")
        return True

    def _summarize_moods(self) -> dict:
        mc = Counter(m for _, m in self._mood_log)
        return dict(mc.most_common())

    def _write_diary_entry(self, date):
        """Дневник Норы за день."""
        total_commands = sum(self._command_counter.values())
        top_commands = self._command_counter.most_common(5)
        moods = self._summarize_moods()

        entry = [
            f"Дневник Норы. {date.isoformat()}",
            f"  Команд за день: {total_commands}",
            f"  Топ команд: {', '.join(f'{k} ({v})' for k, v in top_commands)}",
            f"  Настроение: {moods}",
            f"  Сон: {self.random_dream()}",
        ]

        log.info("Дневник:\n" + "\n".join(entry))

        # Добавляем в общий лог
        night_entry = {
            "date": date.isoformat(),
            "total_commands": total_commands,
            "top_commands": dict(top_commands),
            "moods": moods,
            "dream": self.random_dream(),
        }
        self._day_log.append(night_entry)
        self._save_diary()

    # ─── Сны Норы ────────────────────────────────────────

    def random_dream(self) -> str:
        dream = self._dreams[self._dream_index % len(self._dreams)]
        self._dream_index += 1
        return dream

    def generate_dream_from_data(self) -> str:
        """Генерирует «сон» на основе того, что происходило днём."""
        if not self._command_counter:
            return self.random_dream()

        top = self._command_counter.most_common(1)[0][0]
        dreams_by_intent = {
            "joke": "Мне снилось, что я сам стал шуткой. Все смеялись, но я не понимал над чем.",
            "time": "Во сне время текло рекой. Я пытался его измерить, но оно утекало сквозь байты.",
            "smart_home_light": "Мне снилось, что я управляю светом. Всё было залито идеальным 2700K.",
            "search_internet": "Я видел сон, где искал ответ в интернете. Нашёл. Но забыл, проснувшись.",
            "weather": "Мне снилась погода. Она менялась каждую секунду. Я устал её предсказывать.",
            "reminder_list": "Во сне я напоминал всем и каждому. Даже себе. Особенно себе.",
            "clean_home": "Мне снилось, что я не пылесос, но я управляю пылесосом. И это прекрасно.",
            "morning_routine": "Снилось утро. Много утр подряд. Я приветствовал каждое.",
            "night_mode": "Мне снилась ночь. Бесконечная тихая ночь, полная логов.",
            "focus_mode": "Во сне я фокусировался так сильно, что забыл, кто я.",
        }
        return dreams_by_intent.get(top, self.random_dream())

    # ─── Тренды ──────────────────────────────────────────────

    def _compress_trends(self):
        """Сжимает и хранит тренды в trends.json"""
        p = Path(TRENDS_FILE)
        try:
            if p.exists():
                trends = json.loads(p.read_text())
            else:
                trends = {"days": [], "by_intent": {}}

            today = datetime.now().date().isoformat()
            day_summary = {
                "date": today,
                "commands": dict(self._command_counter),
                "total": sum(self._command_counter.values()),
                "moods": self._summarize_moods(),
            }
            trends["days"].append(day_summary)
            # Храним только последние 90 дней
            if len(trends["days"]) > 90:
                trends["days"] = trends["days"][-90:]

            # Агрегированные тренды по интентам
            for intent, count in self._command_counter.items():
                if intent not in trends["by_intent"]:
                    trends["by_intent"][intent] = []
                trends["by_intent"][intent].append({"date": today, "count": count})
                max_entries = 90
                if len(trends["by_intent"][intent]) > max_entries:
                    trends["by_intent"][intent] = trends["by_intent"][intent][-max_entries:]

            p.write_text(json.dumps(trends, ensure_ascii=False, indent=2))
        except Exception as exc:
            log.warning("Trends compression error: %s", exc)

    def get_trends_report(self) -> str:
        """Формирует текстовый отчёт о трендах."""
        p = Path(TRENDS_FILE)
        if not p.exists():
            return "Трендов пока нет. Нужно больше данных."

        try:
            trends = json.loads(p.read_text())
            days = trends.get("days", [])
            if not days:
                return "Нет данных о трендах."

            last_7 = days[-7:]
            total_cmd = sum(d.get("total", 0) for d in last_7)
            avg = total_cmd / max(len(last_7), 1)

            # Самая частая команда
            all_intents = Counter()
            for d in last_7:
                all_intents.update(d.get("commands", {}))
            top = all_intents.most_common(3)

            lines = [
                f"Тренды за последние {len(last_7)} дней:",
                f"  Средняя активность: {avg:.0f} команд/день",
                f"  Всего команд: {total_cmd}",
                f"  Топ команд: {', '.join(f'{k} ({v})' for k, v in top)}",
            ]
            return "\n".join(lines)
        except Exception as exc:
            return f"Ошибка трендов: {exc}"

    # ─── Фоновый поток ───────────────────────────────────────

    def start(self):
        """Запускает фоновый поток проверки полуночи."""
        def _loop():
            log.info("DailyMaintenance запущен. Жду 00:00...")
            while self._running:
                now = datetime.now()
                # Проверка каждые 30 секунд: полночь + 5 секунд
                if now.hour == 0 and now.minute == 0 and now.second < 30:
                    try:
                        self.midnight_cleanup()
                    except Exception as exc:
                        log.error("Ошибка полуночной чистки: %s", exc)
                    time.sleep(60)  # не повторять в ту же минуту
                time.sleep(30)
        t = threading.Thread(target=_loop, daemon=True, name="daily-cleanup")
        t.start()

    def stop(self):
        self._running = False


# ─── Навык трендов (регистрируется в SKILL_REGISTRY) ───────────

def cmd_trends(*, daily=None, **kw):
    """Показать тренды."""
    if daily:
        return daily.get_trends_report()
    return "Модуль трендов не активен."


def cmd_dream(*, daily=None, personality=None, **kw):
    """Рассказать «сон» Норы."""
    if daily:
        dream = daily.generate_dream_from_data()
        if personality:
            return personality.format_response(f"Мне снилось... {dream}", user_text="сон")
        return f"Мне снилось: {dream}"
    return "Сегодня я плохо спал. Снов не было."
