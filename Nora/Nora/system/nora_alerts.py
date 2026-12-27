"""Nora Alerts — система тревог: дым, вода, стекло, отключение."""

import json
import logging
import threading
import time
from pathlib import Path
from typing import Callable

log = logging.getLogger(__name__)

ALERTS_FILE = "alerts.json"


class Alert:
    WARNING = "warning"
    CRITICAL = "critical"
    INFO = "info"

    def __init__(self, kind: str, source: str, message: str,
                 severity: str = WARNING, ts: float = None):
        self.kind = kind
        self.source = source
        self.message = message
        self.severity = severity
        self.ts = ts or time.time()
        self.acknowledged = False
        self.id = f"alert-{int(self.ts)}-{hash(message) % 10000}"

    def to_dict(self) -> dict:
        return self.__dict__.copy()

    @classmethod
    def from_dict(cls, d: dict):
        a = cls(d["kind"], d["source"], d["message"],
                d.get("severity", "warning"), d.get("ts"))
        a.acknowledged = d.get("acknowledged", False)
        a.id = d.get("id", a.id)
        return a


class AlertEngine:
    def __init__(self, scheduler=None):
        self.alerts: list[Alert] = []
        self.callbacks: list[Callable] = []
        self._running = True
        self._scheduler = scheduler
        self._job = None
        self._thread = None
        self._load()

    def _load(self):
        p = Path(ALERTS_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.alerts = [Alert.from_dict(a) for a in data.get("active", [])]
            except Exception:
                pass

    def _save(self):
        Path(ALERTS_FILE).write_text(
            json.dumps({"active": [a.to_dict() for a in self.alerts if not a.acknowledged]},
                       ensure_ascii=False, indent=2))

    def raise_alert(self, kind: str, source: str, message: str, severity: str = "warning"):
        alert = Alert(kind, source, message, severity)
        self.alerts.append(alert)
        self._save()
        log.warning("🚨 %s [%s]: %s", source, severity, message)
        for cb in self.callbacks:
            try:
                cb(alert)
            except Exception:
                pass

    def acknowledge(self, alert_id: str) -> bool:
        for a in self.alerts:
            if a.id == alert_id:
                a.acknowledged = True
                self._save()
                return True
        return False

    def get_active(self) -> list[Alert]:
        return [a for a in self.alerts if not a.acknowledged]

    def get_recent(self, n: int = 10) -> list[Alert]:
        return list(self.alerts)[-n:]

    def get_summary(self) -> str:
        active = self.get_active()
        if not active:
            return "Нет активных тревог."
        lines = ["🚨 Активные тревоги:"]
        for a in active:
            lines.append(f"  {a.severity.upper():8s} | {a.source:15s} | {a.message}")
        return "\n".join(lines)

    # Тревога считается активной, пока не подтверждена и не старше этого срока
    STALE_AFTER = 3600.0  # секунд

    def _expire_stale(self):
        """Гасит старые неподтверждённые тревоги.

        Раньше фоновый цикл просто спал 30 секунд и ничего не делал:
        тревога от задымления висела в списке вечно, даже когда
        воздух давно рассеялся.
        """
        now = time.time()
        before = len(self.alerts)
        self.alerts = [a for a in self.alerts
                       if a.acknowledged or (now - a.ts) < self.STALE_AFTER]
        expired = before - len(self.alerts)
        if expired:
            self._save()
            log.info("Тревоги: снято устаревших — %d", expired)
        return expired

    def start(self, mqtt=None):
        if mqtt:
            for topic in ["nora/alert/smoke", "nora/alert/water",
                          "nora/alert/glass", "nora/alert/power"]:
                mqtt.subscribe(topic)

        if self._scheduler is not None:
            self._job = self._scheduler.every(60, self._expire_stale, name="alerts")
            return

        def _loop():
            while self._running:
                time.sleep(30)
                try:
                    self._expire_stale()
                except Exception:
                    log.exception("Сбой очистки тревог")
        self._thread = threading.Thread(target=_loop, daemon=True, name="nora-alerts")
        self._thread.start()

    def stop(self):
        self._running = False
        if self._job and self._scheduler is not None:
            self._scheduler.cancel(self._job)
            self._job = None
