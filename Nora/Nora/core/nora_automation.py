"""Nora Automation — встроенный планировщик сценарной автоматизации.

Позволяет Норе выполнять действия по расписанию без Home Assistant:
  - «Каждый день в 8:00 включай свет на кухне»
  - «По будням в 7:30 говори доброе утро»
  - «Если я дома после 20:00, включи свет в гостиной»
  - «Каждую пятницу в 18:00 напоминай про вывоз мусора»
  - «Через 2 часа выключи свет»
  - «Повторяй каждые 30 минут: пей воду»

Хранится в automations.json, выполняется фоновым потоком.
"""

import json
import logging
import threading
import time
from datetime import datetime, timedelta
from pathlib import Path
from typing import Optional, Callable

log = logging.getLogger(__name__)

AUTOMATION_FILE = "automations.json"


class Automation:
    """Одна автоматизация."""

    def __init__(self, trigger: str, action: str, params: dict = None,
                 auto_id: str = None, enabled: bool = True):
        self.id = auto_id or f"auto-{int(time.time())}-{hash(trigger) % 10000}"
        self.trigger = trigger   # "daily:08:00", "interval:30", "weekdays:07:30", "once:2026-09-01T14:00"
        self.action = action     # текст команды или название навыка
        self.params = params or {}
        self.enabled = enabled
        self.last_fired: Optional[datetime] = None
        self.next_fire: Optional[datetime] = None
        self.created_at = datetime.now()
        self.fire_count = 0

    def check(self, now: datetime = None) -> bool:
        """Проверяет, пора ли выполнять."""
        if not self.enabled:
            return False
        now = now or datetime.now()
        return self._check_trigger(now)

    def _check_trigger(self, now: datetime) -> bool:
        parts = self.trigger.split(":", 1)
        trigger_type = parts[0]

        if trigger_type == "daily":
            # daily:08:00
            _, hour, minute = self.trigger.split(":")
            h, m = int(hour), int(minute)
            if self.last_fired and self.last_fired.date() == now.date():
                return False
            if now.hour == h and now.minute == m:
                self.next_fire = now.replace(hour=h, minute=m, second=0) + timedelta(days=1)
                return True

        elif trigger_type in ("weekdays", "workdays"):
            # weekdays:07:30
            _, hour, minute = self.trigger.split(":")
            h, m = int(hour), int(minute)
            if now.weekday() >= 5:  # сб, вс
                return False
            if self.last_fired and self.last_fired.date() == now.date():
                return False
            if now.hour == h and now.minute == m:
                self.next_fire = now + timedelta(days=1)
                return True

        elif trigger_type == "weekends":
            # weekends:09:00
            _, hour, minute = self.trigger.split(":")
            h, m = int(hour), int(minute)
            if now.weekday() < 5:  # пн-пт
                return False
            if self.last_fired and self.last_fired.date() == now.date():
                return False
            if now.hour == h and now.minute == m:
                self.next_fire = now + timedelta(days=1)
                return True

        elif trigger_type == "interval":
            # interval:30  (минут)
            minutes = int(parts[1])
            if self.last_fired:
                elapsed = (now - self.last_fired).total_seconds() / 60
                if elapsed < minutes:
                    return False
            self.last_fired = now
            self.next_fire = now + timedelta(minutes=minutes)
            return True

        elif trigger_type == "once":
            # once:2026-09-01T14:00
            target = datetime.fromisoformat(parts[1])
            if now >= target and (not self.last_fired or self.last_fired < target):
                self.enabled = False  # одноразовое
                return True

        elif trigger_type == "hourly":
            # hourly:15 (в 15 минут каждого часа)
            minute = int(parts[1])
            if now.minute == minute:
                if self.last_fired and self.last_fired.hour == now.hour:
                    return False
                self.next_fire = now + timedelta(hours=1)
                return True

        # time-of-day диапазон
        elif trigger_type == "sunset":
            h, m = 18, 0  # упрощённо
            if self.last_fired and self.last_fired.date() == now.date():
                return False
            if now.hour == h and now.minute == m:
                self.next_fire = now + timedelta(days=1)
                return True

        return False

    def fire(self):
        """Отмечает срабатывание."""
        self.last_fired = datetime.now()
        self.fire_count += 1

    def to_dict(self) -> dict:
        return {
            "id": self.id,
            "trigger": self.trigger,
            "action": self.action,
            "params": self.params,
            "enabled": self.enabled,
            "last_fired": self.last_fired.isoformat() if self.last_fired else None,
            "next_fire": self.next_fire.isoformat() if self.next_fire else None,
            "created_at": self.created_at.isoformat() if self.created_at else None,
            "fire_count": self.fire_count,
        }

    @classmethod
    def from_dict(cls, data: dict):
        a = cls(
            trigger=data["trigger"],
            action=data["action"],
            params=data.get("params"),
            auto_id=data.get("id"),
            enabled=data.get("enabled", True),
        )
        if data.get("last_fired"):
            a.last_fired = datetime.fromisoformat(data["last_fired"])
        if data.get("next_fire"):
            a.next_fire = datetime.fromisoformat(data["next_fire"])
        if data.get("created_at"):
            a.created_at = datetime.fromisoformat(data["created_at"])
        a.fire_count = data.get("fire_count", 0)
        return a

    def __repr__(self):
        return f"<Automation {self.trigger} → {self.action[:30]}>"


class AutomationEngine:
    """Двигатель автоматизаций."""

    def __init__(self, storage_file: str = AUTOMATION_FILE):
        self.storage = Path(storage_file)
        self.automations: list[Automation] = []
        self._running = True
        self._callback: Optional[Callable] = None
        self._load()

    def set_callback(self, callback: Callable):
        """Функция, вызываемая при срабатывании автоматизации."""
        self._callback = callback

    def _load(self):
        p = Path(self.storage)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.automations = [Automation.from_dict(a) for a in data]
                now = datetime.now()
                for a in self.automations:
                    if a.trigger.startswith("interval:") and a.last_fired is None:
                        a.last_fired = now
                log.info("Загружено %d автоматизаций", len(self.automations))
            except Exception:
                self.automations = []
        else:
            self.automations = [
                Automation("daily:08:00", "доброе утро",
                          params={"auto_generated": True}, auto_id="auto-builtin-morning"),
                Automation("weekends:09:00", "доброе утро",
                          params={"auto_generated": True}, auto_id="auto-builtin-weekend"),
                Automation("interval:120", "напомни выпить воды",
                          params={"auto_generated": True}, auto_id="auto-builtin-water"),
            ]
            self.save()

    def save(self):
        data = [a.to_dict() for a in self.automations]
        self.storage.write_text(json.dumps(data, ensure_ascii=False, indent=2))

    def add(self, trigger: str, action: str, params: dict = None) -> Automation:
        """Добавить новую автоматизацию."""
        a = Automation(trigger, action, params)
        # Устанавливаем last_fired = now, чтобы интервалы не срабатывали сразу
        a.last_fired = datetime.now()
        # Для daily/weekdays — проверяем, не прошло ли уже время сегодня
        if trigger.startswith("daily:") or trigger.startswith("weekdays:") or trigger.startswith("weekends:"):
            parts = trigger.split(":")
            h, m = int(parts[1]), int(parts[2])
            now = datetime.now()
            if now.hour > h or (now.hour == h and now.minute >= m):
                # Время уже прошло сегодня — следующее срабатывание завтра
                a.last_fired = datetime.now()  # блокируем сегодня
        self.automations.append(a)
        self.save()
        log.info("Добавлена автоматизация: %s → %s", trigger, action)
        return a

    def remove(self, auto_id: str) -> bool:
        for a in self.automations:
            if a.id == auto_id:
                self.automations.remove(a)
                self.save()
                return True
        return False

    def toggle(self, auto_id: str) -> Optional[bool]:
        for a in self.automations:
            if a.id == auto_id:
                a.enabled = not a.enabled
                self.save()
                return a.enabled
        return None

    def list_active(self) -> list[Automation]:
        return [a for a in self.automations if a.enabled]

    def check(self) -> list[Automation]:
        """Проверяет, какие автоматизации должны сработать сейчас."""
        now = datetime.now()
        due = []
        for a in self.automations:
            if a.check(now):
                due.append(a)
                a.fire()
        if due:
            self.save()
        return due

    def create_from_nlu(self, text: str) -> Optional[Automation]:
        """Создаёт автоматизацию из естественного языка."""
        t = text.lower()

        # «каждый день в 8:00 делай X»
        import re
        m = re.search(r"(каждый день|ежедневно|daily)\s+(?:в\s*)?(\d{1,2}):?(\d{2})?\s*(?:делай|включай|говори|запускай)?\s*(.*)", t)
        if m:
            hour = m.group(2)
            minute = m.group(3) or "00"
            action = m.group(4) or "доброе утро"
            return self.add(f"daily:{hour}:{minute}", action.strip())

        # «по будням в 7:30 говори доброе утро»
        m = re.search(r"(по будням|будни|рабочие дни)\s+(?:в\s*)?(\d{1,2}):?(\d{2})?\s*(.*)", t)
        if m:
            hour = m.group(2)
            minute = m.group(3) or "00"
            action = m.group(4) or "доброе утро"
            return self.add(f"weekdays:{hour}:{minute}", action.strip())

        # «по выходным в 9:00»
        m = re.search(r"(по выходным|выходные|weekend)\s+(?:в\s*)?(\d{1,2}):?(\d{2})?\s*(.*)", t)
        if m:
            hour = m.group(2)
            minute = m.group(3) or "00"
            action = m.group(4) or "доброе утро"
            return self.add(f"weekends:{hour}:{minute}", action.strip())

        # «каждые N минут»
        m = re.search(r"(каждые|каждую|каждый|interval)\s+(\d+)\s*(минут|минуту|мин|час|часа)\s*(.*)", t)
        if m:
            val = int(m.group(2))
            unit = m.group(3)
            minutes = val * 60 if "час" in unit else val
            action = m.group(4) or "напоминание"
            return self.add(f"interval:{minutes}", action.strip())

        # «завтра в 14:00»
        m = re.search(r"(завтра|сегодня)\s+(?:в\s*)?(\d{1,2}):?(\d{2})?\s*(.*)", t)
        if m:
            day_offset = 1 if m.group(1) == "завтра" else 0
            hour = m.group(2)
            minute = m.group(3) or "00"
            action = m.group(4) or "дело"
            target = (datetime.now() + timedelta(days=day_offset)).replace(
                hour=int(hour), minute=int(minute), second=0)
            return self.add(f"once:{target.isoformat()}", action.strip())

        return None

    def format_list(self) -> str:
        if not self.automations:
            return "Нет автоматизаций."
        lines = []
        for a in self.automations:
            status = "✅" if a.enabled else "⏸️"
            next_time = a.next_fire.strftime("%H:%M") if a.next_fire else "—"
            lines.append(f"{status} [{a.id[:8]}] {a.trigger} → {a.action[:40]} (след: {next_time})")
        return "Автоматизации:\n" + "\n".join(lines)

    def start(self):
        """Запускает фоновый поток проверки автоматизаций."""
        def _loop():
            log.info("AutomationEngine запущен. Жду срабатываний...")
            while self._running:
                try:
                    due = self.check()
                    for a in due:
                        log.info("Автоматизация сработала: %s → %s", a.trigger, a.action)
                        if self._callback:
                            self._callback(a)
                except Exception as exc:
                    log.warning("Ошибка автоматизации: %s", exc)
                time.sleep(30)  # проверка каждые 30 секунд
        t = threading.Thread(target=_loop, daemon=True, name="automation-engine")
        t.start()

    def stop(self):
        self._running = False


# ─── Навыки для executor ───────────────────────────────────────

def cmd_automation_add(*, text="", automations=None, **kw):
    if not automations:
        return "Система автоматизаций не активна."
    a = automations.create_from_nlu(text)
    if a:
        return f"Создал автоматизацию: {a.trigger} → {a.action}."
    return "Не распознал. Формат: «каждый день в 8:00 делай доброе утро»."


def cmd_automation_list(*, automations=None, **kw):
    if not automations:
        return "Система автоматизаций не активна."
    return automations.format_list()


def cmd_automation_remove(*, text="", automations=None, **kw):
    if not automations:
        return "Система автоматизаций не активна."
    t = text.lower()
    for a in automations.automations:
        if a.id[:8] in t:
            automations.remove(a.id)
            return f"Удалил автоматизацию {a.action}."
    return "Укажите ID автоматизации. Используйте «список автоматизаций»."
