"""Nora Reminders — система напоминаний.

Возможности:
  - Напомнить через N минут/часов
  - Напомнить в определённое время
  - Ежедневные/еженедельные напоминания
  - Напоминания по местоположению (при входе в комнату)
  - Персистентность в reminders.json
  - Автоматическое уведомление при наступлении
"""

import json
import logging
import threading
import time
from datetime import datetime, timedelta
from pathlib import Path
from typing import Optional

log = logging.getLogger(__name__)


class Reminder:
    """Одно напоминание."""

    def __init__(self, text: str, remind_at: Optional[datetime] = None,
                 delay_minutes: Optional[int] = None,
                 repeat: Optional[str] = None,
                 room: Optional[str] = None,
                 reminder_id: Optional[str] = None):
        self.text = text
        self.remind_at = remind_at or (datetime.now() + timedelta(minutes=delay_minutes or 0))
        self.created_at = datetime.now()
        self.repeat = repeat  # None / "daily" / "weekly" / "hourly"
        self.room = room      # None — в любой комнате
        self.id = reminder_id or f"rem-{int(time.time())}-{hash(text) % 10000}"
        self.active = True
        self.last_fired: Optional[datetime] = None

    def due(self, current_room: Optional[str] = None) -> bool:
        if not self.active:
            return False
        now = datetime.now()
        if now < self.remind_at:
            return False
        if self.room and current_room and self.room != current_room:
            return False
        # Для повторяющихся — проверяем, что ещё не срабатывали сегодня/в этом часу
        if self.repeat and self.last_fired:
            if self.repeat == "daily" and self.last_fired.date() == now.date():
                return False
            if self.repeat == "hourly" and self.last_fired.hour == now.hour:
                return False
        return True

    def fire(self):
        self.last_fired = datetime.now()
        if self.repeat:
            # Пересчитываем следующее срабатывание
            if self.repeat == "daily":
                self.remind_at = datetime.now() + timedelta(days=1)
            elif self.repeat == "hourly":
                self.remind_at = datetime.now() + timedelta(hours=1)
            elif self.repeat == "weekly":
                self.remind_at = datetime.now() + timedelta(weeks=1)
            elif self.repeat == "once":
                self.active = False

    def to_dict(self) -> dict:
        return {
            "id": self.id,
            "text": self.text,
            "remind_at": self.remind_at.isoformat() if self.remind_at else None,
            "created_at": self.created_at.isoformat() if self.created_at else None,
            "repeat": self.repeat,
            "room": self.room,
            "active": self.active,
            "last_fired": self.last_fired.isoformat() if self.last_fired else None,
        }

    @classmethod
    def from_dict(cls, data: dict):
        r = cls(
            text=data["text"],
            remind_at=_parse_dt(data.get("remind_at")),
            repeat=data.get("repeat"),
            room=data.get("room"),
            reminder_id=data.get("id"),
        )
        r.active = data.get("active", True)
        r.last_fired = _parse_dt(data.get("last_fired"))
        r.created_at = _parse_dt(data.get("created_at")) or datetime.now()
        return r


# Текущая версия формата reminders.json
SCHEMA_VERSION = 2


def _parse_dt(value):
    """Разбирает дату, терпимо к старым форматам.

    В v1 напоминания хранились как "HH:MM" (без даты) — из-за этого
    напоминание на утро нельзя было отличить от вечернего, и миграцию
    пришлось делать вручную. Теперь такие записи читаются, но помечаются
    как требующие внимания.
    """
    if not value:
        return None
    if isinstance(value, datetime):
        return value
    try:
        return datetime.fromisoformat(value)
    except (TypeError, ValueError):
        pass

    # Старый формат: только время "HH:MM"
    try:
        hour, minute = (int(x) for x in str(value).split(":")[:2])
        today = datetime.now().replace(hour=hour, minute=minute, second=0, microsecond=0)
        if today <= datetime.now():
            today += timedelta(days=1)
        log.warning("Напоминание в старом формате «%s» → %s", value, today.isoformat())
        return today
    except (TypeError, ValueError):
        log.warning("Не удалось разобрать дату напоминания: %r", value)
        return None


class ReminderSystem:
    """Система управления напоминаниями."""

    def __init__(self, storage_file: str = "reminders.json"):
        self.storage = Path(storage_file)
        self.reminders: list[Reminder] = []
        self.callbacks: list = []
        self._running = True
        self._load()

    def _load(self):
        if not self.storage.exists():
            return
        try:
            data = json.loads(self.storage.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, OSError) as exc:
            log.warning("Повреждён %s: %s. Начинаю с пустого списка.", self.storage, exc)
            return

        # Миграция v1: голый список → объект со схемой
        if isinstance(data, list):
            log.info("Миграция %s → schema v%d", self.storage, SCHEMA_VERSION)
            items, version = data, SCHEMA_VERSION
        elif isinstance(data, dict):
            items = data.get("reminders", [])
            version = data.get("schema_version", 1)
        else:
            log.warning("Неожиданный формат %s: %s", self.storage, type(data))
            return

        loaded, broken = [], 0
        for item in items:
            if not isinstance(item, dict) or "text" not in item:
                broken += 1
                continue
            try:
                loaded.append(Reminder.from_dict(item))
            except Exception as exc:
                log.warning("Пропущено битое напоминание %r: %s", item, exc)
                broken += 1

        self.reminders = loaded
        if broken:
            log.warning("Пропущено напоминаний: %d", broken)
        log.info("Загружено %d напоминаний (схема v%s)", len(self.reminders), version)

    def save(self):
        data = {"schema_version": SCHEMA_VERSION,
                "reminders": [r.to_dict() for r in self.reminders]}
        # Атомарная запись: падение в середине не должно оставлять
        # обрезанный файл, из которого пропадут все напоминания.
        tmp = self.storage.with_name(self.storage.name + ".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        tmp.replace(self.storage)

    def add(self, text: str, **kwargs) -> Reminder:
        """Добавляет напоминание.

        Примеры:
          add("Встреча через 30 минут", delay_minutes=30)
          add("Забрать посылку", remind_at=datetime(2026, 9, 1, 14, 0))
          add("Утренняя медитация", repeat="daily", remind_at=time(hour=7))
          add("Проверить спальню", room="bedroom", delay_minutes=5)
        """
        r = Reminder(text=text, **kwargs)
        self.reminders.append(r)
        self.save()
        return r

    def cancel(self, reminder_id: str) -> bool:
        for r in self.reminders:
            if r.id == reminder_id:
                r.active = False
                self.save()
                return True
        return False

    def list_active(self) -> list[Reminder]:
        return [r for r in self.reminders if r.active]

    def check(self, current_room: Optional[str] = None) -> list[Reminder]:
        """Проверяет, какие напоминания должны сработать сейчас."""
        due_list = []
        for r in self.reminders:
            if r.due(current_room):
                due_list.append(r)
                r.fire()
        if due_list:
            self.save()
        return due_list

    def format_reminder(self, r: Reminder) -> str:
        """Форматирует напоминание для озвучивания."""
        prefix = ""
        if r.repeat == "daily":
            prefix = "Ежедневное напоминание: "
        elif r.repeat == "hourly":
            prefix = "Ежечасное напоминание: "
        return f"{prefix}Напоминаю: {r.text}"

    def add_from_nlu(self, text: str) -> Optional[Reminder]:
        """Создаёт напоминание из естественно-языковой команды.

        Пример: "напомни через 30 минут позвонить маме"
                "напомни завтра в 9 утра купить хлеб"
                "напоминай каждый день в 8 вечера принимать витамины"
        """
        import re
        t = text.lower()

        # repeat = daily
        if "каждый день" in t or "ежедневно" in t:
            time_match = re.search(r"в (\d{1,2})\s*(час|:)?(\d{0,2})?", t)
            if time_match:
                h = int(time_match.group(1))
                m = int(time_match.group(3) or 0)
                now = datetime.now()
                remind_at = now.replace(hour=h, minute=m, second=0)
                if remind_at < now:
                    remind_at += timedelta(days=1)
                text_clean = self._clean_text(t, ["напомни", "напоминай", "каждый день",
                                                   "ежедневно", f"в {h}", "час"])
                return self.add(text_clean, repeat="daily", remind_at=remind_at)

        # delay minutes
        delay_match = re.search(r"через (\d+)\s*(минут|минуту|мин|час|часа|часов)", t)
        if delay_match:
            val = int(delay_match.group(1))
            unit = delay_match.group(2)
            minutes = val * 60 if "час" in unit else val
            text_clean = self._clean_text(t, [f"через {val}", unit, "напомни"])
            return self.add(text_clean, delay_minutes=minutes)

        # absolute time
        time_match = re.search(r"(завтра|сегодня)\s*(?:в\s*)?(\d{1,2})[:.]?(\d{2})?", t)
        if time_match:
            day_offset = 1 if time_match.group(1) == "завтра" else 0
            h = int(time_match.group(2))
            m = int(time_match.group(3) or 0)
            remind_at = datetime.now().replace(hour=h, minute=m, second=0) + timedelta(days=day_offset)
            text_clean = self._clean_text(t, [time_match.group(1), f"в {h}", f":{m}" if m else "",
                                               "напомни"])
            return self.add(text_clean, remind_at=remind_at)

        # fallback: просто текст в будущее
        text_clean = self._clean_text(t, ["напомни", "напомнить"])
        return self.add(text_clean, delay_minutes=30)

    def _clean_text(self, text: str, remove_words: list[str]) -> str:
        t = text
        for w in remove_words:
            t = t.replace(w, "")
        t = t.strip().strip(",.!?").strip()
        if not t and "напомни" in text:
            return text.replace("напомни", "").strip()
        return t or text

    def stop(self):
        self._running = False


# ─── Фоновый поток проверки ────────────────────────────────────

class ReminderPoller:
    """Проверяет наступившие напоминания.

    Работает через общий Scheduler (core.nora_scheduler) — один поток
    на все фоновые задачи вместо отдельного потока с polling.
    Если scheduler не передан или не запущен, поднимает свой поток
    (так работают скрипты и тесты).
    """

    def __init__(self, reminder_system: ReminderSystem,
                 proactive_engine=None, callback=None, scheduler=None):
        self.rs = reminder_system
        self.proactive = proactive_engine
        self.callback = callback
        self._running = True
        self._scheduler = scheduler
        self._job = None
        self._thread = None

    def start(self):
        if self._scheduler is not None:
            self._job = self._scheduler.every(
                15, self._check_once, name="reminders")
            return
        # Fallback: собственный поток
        self._thread = threading.Thread(target=self._loop, daemon=True,
                                        name="nora-reminders")
        self._thread.start()

    def _check_once(self):
        """Одна проверка. Ошибки логируются, а не подавляются."""
        try:
            due = self.rs.check()
            for r in due:
                msg = self.rs.format_reminder(r)
                log.info("Напоминание: %s", msg)
                if self.callback:
                    self.callback(msg)
                if self.proactive:
                    pass  # можно передать в очередь
        except Exception as exc:
            # Раньше здесь был except: pass — сломанное напоминание
            # не давало никаких следов.
            log.exception("Сбой проверки напоминаний: %s", exc)

    def _loop(self):
        while self._running:
            self._check_once()
            time.sleep(15)  # проверяем каждые 15 секунд

    def stop(self):
        self._running = False
        if self._job and self._scheduler is not None:
            self._scheduler.cancel(self._job)
            self._job = None
