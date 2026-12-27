"""Nora Timers — система множественных таймеров."""

import logging
import threading
import time
from typing import Optional, Callable

log = logging.getLogger(__name__)

TIMERS_FILE = "timers.json"


class Timer:
    def __init__(self, seconds: int, label: str = "таймер", timer_id: str = None):
        self.id = timer_id or f"timer-{int(time.time())}"
        self.seconds = seconds
        self.label = label
        self.remaining = seconds
        self.start_time = time.time()
        self.paused = False
        self.finished = False
        self._paused_at = 0

    def tick(self) -> bool:
        if self.paused or self.finished:
            return False
        elapsed = time.time() - self.start_time
        self.remaining = max(0, self.seconds - elapsed)
        if self.remaining <= 0:
            self.finished = True
            return True
        return False

    def pause(self):
        if not self.paused and not self.finished:
            self.paused = True
            self._paused_at = time.time()

    def resume(self):
        if self.paused:
            self.paused = False
            self.start_time += time.time() - self._paused_at

    def time_left_str(self) -> str:
        t = int(self.remaining)
        m, s = divmod(t, 60)
        h, m = divmod(m, 60)
        if h:
            return f"{h}ч {m}м {s}с"
        if m:
            return f"{m}м {s}с"
        return f"{s}с"

    def to_dict(self) -> dict:
        return {"id": self.id, "seconds": self.seconds, "label": self.label,
                "remaining": self.remaining, "paused": self.paused, "finished": self.finished}

    @classmethod
    def from_dict(cls, d: dict):
        t = cls(d["seconds"], d["label"], d["id"])
        t.remaining = d.get("remaining", d["seconds"])
        t.paused = d.get("paused", False)
        t.finished = d.get("finished", False)
        return t


class TimerEngine:
    def __init__(self, scheduler=None):
        self.timers: list[Timer] = []
        self.callbacks: list[Callable] = []
        self._running = True
        self._scheduler = scheduler
        self._job = None
        self._thread = None

    def add(self, seconds: int, label: str = "таймер") -> Timer:
        t = Timer(seconds, label)
        self.timers.append(t)
        log.info("Таймер: %s на %dс", label, seconds)
        return t

    def remove(self, timer_id: str) -> bool:
        for t in self.timers:
            if t.id == timer_id:
                self.timers.remove(t)
                return True
        return False

    def get(self, timer_id: str) -> Optional[Timer]:
        for t in self.timers:
            if t.id == timer_id:
                return t
        return None

    def list_active(self) -> list[Timer]:
        return [t for t in self.timers if not t.finished]

    def check(self) -> list[Timer]:
        finished = []
        for t in self.timers:
            if t.tick():
                finished.append(t)
                for cb in self.callbacks:
                    try:
                        cb(t)
                    except Exception as exc:
                        # Ошибка одного обработчика не должна
                        # лишать остальные права на срабатывание.
                        log.exception("Ошибка обработчика таймера %s: %s", t.id, exc)
        return finished

    def format_list(self) -> str:
        active = self.list_active()
        if not active:
            return "Нет активных таймеров."
        lines = ["⏱️ Таймеры:"]
        for t in active:
            status = "⏸️" if t.paused else "▶️"
            lines.append(f"  {status} {t.label}: {t.time_left_str()}")
        return "\n".join(lines)

    def create_from_nlu(self, text: str) -> Optional[Timer]:
        import re
        t = text.lower()
        # таймер на 10 минут
        m = re.search(r"(?:на\s*)?(\d+)\s*(минут|минуту|мин|секунд|сек|час|часа|часов)", t)
        if not m:
            return None
        val = int(m.group(1))
        unit = m.group(2)
        if "сек" in unit:
            seconds = val
        elif "мин" in unit:
            seconds = val * 60
        elif "час" in unit:
            seconds = val * 3600
        else:
            seconds = val * 60
        label = re.sub(r"(поставь|таймер|включи|напомни|запусти)\s*", "", t, flags=re.IGNORECASE)
        label = re.sub(r"\d+\s*(минут|минуту|мин|секунд|сек|час|часа|часов)", "", label).strip()
        label = re.sub(r"на\s+", "", label).strip()
        return self.add(seconds, label or "таймер")

    def start(self):
        """Запускает отсчёт.

        Через общий Scheduler — один поток вместо отдельного; без него
        (скрипты, тесты) поднимает собственный поток.
        """
        if self._scheduler is not None:
            self._job = self._scheduler.every(1, self.check, name="timers")
            return

        def _loop():
            while self._running:
                try:
                    self.check()
                except Exception as exc:
                    # Таймер — критичная функция; молчаливый pass
                    # делал его нерабочим без каких-либо следов.
                    log.exception("Сбой проверки таймеров: %s", exc)
                time.sleep(1)
        self._thread = threading.Thread(target=_loop, daemon=True, name="nora-timers")
        self._thread.start()

    def stop(self):
        self._running = False
        if self._job and self._scheduler is not None:
            self._scheduler.cancel(self._job)
            self._job = None
