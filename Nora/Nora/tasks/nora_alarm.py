"""Nora Alarm — умный будильник.

«разбуди меня в 7:30»
«разбуди в 7:30, если дождь — в 8:00»
«будильник на завтра в 6:00»
«отмени будильник»
«какие будильники»
"""

import json
import logging
import threading
import time
from datetime import datetime, timedelta
from pathlib import Path
from typing import Optional, Callable

log = logging.getLogger(__name__)

ALARMS_FILE = "alarms.json"
ALARM_SCHEMA_VERSION = 2


class Alarm:
    def __init__(self, hour: int, minute: int, text: str = "будильник",
                 repeat: str = None, weather_delay: bool = False,
                 alarm_id: str = None):
        self.id = alarm_id or f"alarm-{int(time.time())}"
        self.hour = hour
        self.minute = minute
        self.text = text
        self.repeat = repeat  # None / "daily" / "weekdays"
        self.weather_delay = weather_delay  # если дождь → +30 мин
        self.enabled = True
        self.last_fired: Optional[str] = None
        self.created = datetime.now().isoformat()

    def get_next_fire(self, now: datetime = None) -> datetime:
        now = now or datetime.now()
        target = now.replace(hour=self.hour, minute=self.minute, second=0, microsecond=0)
        if target <= now:
            target += timedelta(days=1)
        if self.repeat == "weekdays":
            while target.weekday() >= 5:
                target += timedelta(days=1)
        return target

    def to_dict(self) -> dict:
        return self.__dict__.copy()

    @classmethod
    def from_dict(cls, d: dict):
        return cls(d["hour"], d["minute"], d.get("text", "будильник"),
                   d.get("repeat"), d.get("weather_delay", False), d.get("id"))


class AlarmEngine:
    def __init__(self, scheduler=None):
        self.alarms: list[Alarm] = []
        self.callbacks: list[Callable] = []
        self._running = True
        self._scheduler = scheduler
        self._job = None
        self._thread = None
        self._load()

    def _load(self):
        p = Path(ALARMS_FILE)
        if not p.exists():
            return
        try:
            data = json.loads(p.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, OSError) as exc:
            # Раньше здесь был голый except: list(self.alarms) = [] —
            # один битый байт в файле молча уничтожал все будильники.
            log.warning("Повреждён %s: %s. Начинаю с пустого списка.", p, exc)
            return

        if isinstance(data, list):          # v1: голый список
            items, version = data, 1
        elif isinstance(data, dict):        # v2: объект со схемой
            items = data.get("alarms", [])
            version = data.get("schema_version", 2)
        else:
            log.warning("Неожиданный формат %s: %s", p, type(data))
            return

        loaded, broken = [], 0
        for item in items:
            try:
                loaded.append(Alarm.from_dict(item))
            except Exception as exc:
                log.warning("Пропущен битый будильник %r: %s", item, exc)
                broken += 1

        self.alarms = loaded
        if broken:
            log.warning("Пропущено будильников: %d", broken)
        log.info("Загружено будильников: %d (схема v%s)", len(self.alarms), version)

    def save(self):
        data = {"schema_version": ALARM_SCHEMA_VERSION,
                "alarms": [a.to_dict() for a in self.alarms]}
        # Атомарная запись через .tmp: падение в середине не стирает будильники
        tmp = Path(ALARMS_FILE + ".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        tmp.replace(ALARMS_FILE)

    def add(self, hour: int, minute: int, text: str = "будильник",
            repeat: str = None, weather_delay: bool = False) -> Alarm:
        a = Alarm(hour, minute, text, repeat, weather_delay)
        self.alarms.append(a)
        self.save()
        return a

    def remove(self, alarm_id: str) -> bool:
        for a in self.alarms:
            if a.id == alarm_id:
                self.alarms.remove(a)
                self.save()
                return True
        return False

    def check(self) -> list[Alarm]:
        now = datetime.now()
        triggered = []
        for a in self.alarms:
            if not a.enabled:
                continue
            if a.last_fired:
                last = datetime.fromisoformat(a.last_fired)
                if last.date() == now.date() and a.repeat is None:
                    continue
                if last.date() == now.date() and a.repeat == "daily":
                    continue
            target = now.replace(hour=a.hour, minute=a.minute, second=0, microsecond=0)
            if now >= target and (now - target).total_seconds() < 120:
                triggered.append(a)
                a.last_fired = now.isoformat()
                self.save()
        return triggered

    def list_alarms(self) -> str:
        if not self.alarms:
            return "Нет будильников."
        lines = ["⏰ Будильники:"]
        for a in self.alarms:
            status = "✅" if a.enabled else "⏸️"
            repeat = {"daily": "ежедн.", "weekdays": "будни"}.get(a.repeat, "")
            wd = "🌧️" if a.weather_delay else ""
            lines.append(f"  {status} {a.hour:02d}:{a.minute:02d} {repeat} {wd}— {a.text}")
        return "\n".join(lines)

    def create_from_nlu(self, text: str) -> Optional[Alarm]:
        import re
        m = re.search(r"(?:в\s*)?(\d{1,2})[:.]?(\d{2})", text)
        if not m:
            return None
        h, m = int(m.group(1)), int(m.group(2) or 0)
        repeat = "daily" if "каждый день" in text else "weekdays" if "будни" in text else None
        weather_delay = "если дожд" in text or "если погод" in text
        # Убираем из текста всё, кроме самого названия
        clean = re.sub(r"разбуди\s+меня\s*", "", text, flags=re.IGNORECASE)
        clean = re.sub(r"будильник\s*", "", clean, flags=re.IGNORECASE)
        clean = re.sub(r"на\s+завтра\s*", "", clean, flags=re.IGNORECASE)
        clean = re.sub(r"в\s+\d{1,2}[:.]?\d{0,2}\s*", "", clean, flags=re.IGNORECASE)
        clean = re.sub(r"если.*", "", clean).strip()
        return self.add(h, m, clean or "будильник", repeat, weather_delay)

    def _check_once(self):
        """Одна проверка будильников."""
        try:
            for a in self.check():
                for cb in self.callbacks:
                    try:
                        cb(a)
                    except Exception as exc:
                        log.exception("Ошибка обработчика будильника %s: %s", a.id, exc)
        except Exception as exc:
            # Молча глотать нельзя: будильник — критичная функция,
            # ошибка здесь делает его молчаливо нерабочим.
            log.exception("Сбой проверки будильников: %s", exc)

    def start(self):
        """Запускает фоновую проверку через общий Scheduler либо свой поток."""
        if self._scheduler is not None:
            self._job = self._scheduler.every(15, self._check_once, name="alarms")
            return

        def _loop():
            while self._running:
                self._check_once()
                time.sleep(15)
        self._thread = threading.Thread(target=_loop, daemon=True, name="nora-alarm")
        self._thread.start()

    def stop(self):
        self._running = False
        if self._job and self._scheduler is not None:
            self._scheduler.cancel(self._job)
            self._job = None
