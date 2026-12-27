"""Nora Scheduler — единый планировщик фоновых задач.

Зачем: модулиhealth/alerts/alarms/timers/backup/telegram держали каждый
свой поток с `while True: time.sleep(N)`. Это шесть потоков, 86 400
пробуждений в сутки ради таймера с периодом в минуту, и каждая задача
живёт по своим правилам — их нельзя остановить, нельзя посмотреть,
нельзя перезапустить.

Здесь одна очередь задач и один поток, который спит до ближайшего
срабатывания (`Event.wait(timeout)`), а не «будись каждые 15 секунд».

Особенность: задача, которая сама занимает дольше своего интервала,
не должна накапливать отложенные запуски. Поэтому после выполнения
следующее срабатывание считается от текущего момента, а не от
предыдущего плана.
"""

import logging
import threading
import time
from dataclasses import dataclass, field
from typing import Callable, Optional

log = logging.getLogger(__name__)


@dataclass(order=True)
class Job:
    """Задача планировщика. Сортируется по next_run."""
    next_run: float
    name: str = field(compare=False)
    func: Callable = field(compare=False)
    interval: float = field(compare=False)
    args: tuple = field(compare=False, default_factory=tuple)
    kwargs: dict = field(compare=False, default_factory=dict)
    on_error: Optional[Callable] = field(compare=False, default=None)
    error_count: int = field(compare=False, default=0)
    last_error: Optional[str] = field(compare=False, default=None)

    def reschedule(self, now: float):
        """Следующее срабатывание — от now, без накопления долга.

        Если задача выполнялась дольше интервала, «от предыдущего плана»
        привело бы к пачке мгновенных повторов подряд.
        """
        self.next_run = now + self.interval


class Scheduler:
    """Один поток на все фоновые задачи Норы."""

    def __init__(self, name: str = "nora-scheduler"):
        self.name = name
        self._jobs: list[Job] = []
        self._lock = threading.RLock()
        self._wake = threading.Event()
        self._thread: Optional[threading.Thread] = None
        self._running = False
        self._started_at = time.time()

    # ─── Регистрация ──────────────────────────────────────────

    def every(self, seconds: float, func: Callable, name: str = None,
              args: tuple = (), kwargs: dict = None,
              on_error: Callable = None) -> Job:
        """Регистрирует задачу с интервалом в секундах."""
        if seconds <= 0:
            raise ValueError("Интервал должен быть положительным")

        job = Job(
            next_run=time.time() + seconds,
            name=name or getattr(func, "__name__", repr(func)),
            func=func,
            interval=float(seconds),
            args=args,
            kwargs=kwargs or {},
            on_error=on_error,
        )
        with self._lock:
            self._jobs.append(job)
            self._jobs.sort()
        self._wake.set()
        return job

    def every_minute(self, func, name=None, **kw) -> Job:
        return self.every(60, func, name=name, **kw)

    def every_hour(self, func, name=None, **kw) -> Job:
        return self.every(3600, func, name=name, **kw)

    def every_day(self, func, name=None, **kw) -> Job:
        return self.every(86400, func, name=name, **kw)

    def cancel(self, job: Job):
        """Снимает задачу. Если job не передана — снимает все с таким именем."""
        with self._lock:
            if job is None:
                return
            if job in self._jobs:
                self._jobs.remove(job)
            else:
                self._jobs = [j for j in self._jobs if j.name != job.name]
            if not self._jobs:
                self._wake.set()

    def cancel_named(self, name: str) -> int:
        with self._lock:
            before = len(self._jobs)
            self._jobs = [j for j in self._jobs if j.name != name]
            return before - len(self._jobs)

    # ─── Жизненный цикл ───────────────────────────────────────

    def start(self, run_immediately: bool = False):
        if self._running:
            return
        if run_immediately:
            with self._lock:
                for job in self._jobs:
                    job.next_run = time.time()
        self._running = True
        self._thread = threading.Thread(target=self._loop, name=self.name, daemon=True)
        self._thread.start()
        log.info("Планировщик запущен: %d задач", len(self._jobs))

    def stop(self, timeout: float = 5.0):
        """Останавливает поток. Уже выполняющаяся задача доедет до конца."""
        self._running = False
        self._wake.set()
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=timeout)
        log.info("Планировщик остановлен")

    def _loop(self):
        while self._running:
            with self._lock:
                if not self._jobs:
                    timeout = 5.0
                    due = None
                else:
                    now = time.time()
                    due = self._jobs[0] if self._jobs[0].next_run <= now else None
                    if due is not None:
                        self._jobs.remove(due)
                    else:
                        timeout = max(0.05, self._jobs[0].next_run - now)

            if due is not None:
                self._run_job(due)
                continue

            # Спим до ближайшего срабатывания, а не фиксированный интервал
            self._wake.wait(timeout=timeout)
            self._wake.clear()

    def _run_job(self, job: Job):
        started = time.time()
        try:
            job.func(*job.args, **job.kwargs)
        except Exception as exc:
            job.error_count += 1
            job.last_error = f"{type(exc).__name__}: {exc}"
            log.error("Задача %s упала (%d): %s", job.name, job.error_count, exc,
                      exc_info=True)
            if job.on_error:
                try:
                    job.on_error(exc)
                except Exception:
                    log.exception("Обработчик ошибки задачи %s тоже упал", job.name)
        else:
            if job.error_count:
                log.info("Задача %s восстановилась после %d ошибок",
                         job.name, job.error_count)
            job.error_count = 0
            job.last_error = None
        finally:
            elapsed = time.time() - started
            if elapsed > job.interval:
                log.warning("Задача %s заняла %.1f с при интервале %.1f с — "
                            "следующий запуск сдвинут", job.name, elapsed, job.interval)
            job.reschedule(time.time())

        with self._lock:
            self._jobs.append(job)
            self._jobs.sort()

    # ─── Диагностика ──────────────────────────────────────────

    def status(self) -> str:
        with self._lock:
            jobs = list(self._jobs)
        uptime = int(time.time() - self._started_at)
        lines = [f"⏱ Планировщик: {len(jobs)} задач, аптайм {uptime} с, "
                 f"поток {'работает' if self._running else 'остановлен'}"]
        for job in sorted(jobs, key=lambda j: j.next_run):
            left = max(0, job.next_run - time.time())
            err = f" ❌ {job.last_error}" if job.last_error else ""
            lines.append(f"   • {job.name}: через {left:.0f} с "
                         f"(интервал {job.interval:.0f} с){err}")
        return "\n".join(lines)

    def jobs(self) -> list[Job]:
        with self._lock:
            return list(self._jobs)


# Глобальный планировщик — один на процесс.
scheduler = Scheduler()
