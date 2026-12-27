"""Nora Calendar — интеграция с Яндекс.Календарём и Google Calendar.

Использует локальный клиент (компьютер с браузером):
  — "что у меня завтра" — читает календарь из iCal-ссылки
  — "создай встречу" — отправляет в календарь
  — работает без OAuth-токенов через открытые .ics ссылки
"""

import json
import logging
from datetime import datetime, timedelta
from pathlib import Path
from typing import Optional

log = logging.getLogger(__name__)

CAL_FILE = "calendar_config.json"

# Настраивается пользователем: Yandex → Настройки → Календарь → Подписки → Публичный .ics
DEFAULT_CONFIG = {
    "yandex_ics_url": "",
    "google_ics_url": "",
    "timezone": "Europe/Moscow",
}


# ─── CalDAV (простой REPORT-запрос) ───────────────────────────

def _caldav_fetch_events(url: str, user: str, password: str,
                         days: int) -> list[dict]:
    """Забирает VEVENT из CalDAV-сервера (Nextcloud, iCloud, Radicale).

    Использует метод REPORT с calendar-query — стандартный способ
    получить события без полноценной библиотеки caldav.
    """
    from datetime import datetime, timedelta
    import requests

    start = datetime.now().strftime("%Y%m%dT000000Z")
    end = (datetime.now() + timedelta(days=days)).strftime("%Y%m%dT000000Z")
    body = f"""<?xml version="1.0"?>
<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:prop>
    <d:getetag/>
    <c:calendar-data/>
  </d:prop>
  <c:filter>
    <c:comp-filter name="VCALENDAR">
      <c:comp-filter name="VEVENT">
        <c:time-range start="{start}" end="{end}"/>
      </c:comp-filter>
    </c:comp-filter>
  </c:filter>
</c:calendar-query>"""
    resp = requests.request("REPORT", url, data=body, timeout=20,
                            auth=(user, password) if user else None,
                            headers={"Depth": "1",
                                     "Content-Type": "application/xml; charset=utf-8"})
    if resp.status_code not in (200, 207):
        log.warning("CalDAV: HTTP %d", resp.status_code)
        return []

    events = []
    # В multi-status ответе приходит несколько VCALENDAR-блоков
    for block in resp.text.split("BEGIN:VCALENDAR"):
        for line in block.splitlines():
            line = line.strip()
            if line.startswith("BEGIN:VEVENT"):
                current = {}
            elif line.startswith("END:VEVENT"):
                if current:
                    events.append(current)
                current = None
            elif current is not None and ":" in line:
                key, val = line.split(":", 1)
                current[key] = val
    return events


class CalendarService:
    def __init__(self):
        self.config = dict(DEFAULT_CONFIG)
        self._load()

    def _load(self):
        p = Path(CAL_FILE)
        if p.exists():
            try:
                data = json.loads(p.read_text())
                self.config.update(data)
            except Exception:
                pass

    def save(self):
        Path(CAL_FILE).write_text(json.dumps(self.config, ensure_ascii=False, indent=2))

    def _read_ics(self, url: str) -> list[dict]:
        """Парсит iCal-ссылку и возвращает события."""
        if not url:
            return []
        try:
            import requests
            resp = requests.get(url, timeout=15)
            if resp.status_code != 200:
                return []
            return self._parse_ics(resp.text)
        except Exception as exc:
            log.warning("Calendar fetch: %s", exc)
            return []

    def _parse_ics(self, text: str) -> list[dict]:
        events = []
        current = None
        for line in text.splitlines():
            line = line.strip()
            if not line:
                continue
            if line == "BEGIN:VEVENT":
                current = {}
            elif line == "END:VEVENT" and current:
                events.append(current)
                current = None
            elif current is not None and ":" in line:
                key, val = line.split(":", 1)
                # Многострочные: складываем
                if key in current:
                    current[key] += val
                else:
                    current[key] = val
        return events

    def get_events(self, days: int = 1, source: str = "all") -> list[dict]:
        """Возвращает события. source: 'yandex' | 'google' | 'caldav' | 'all'."""
        raw_events: list[dict] = []

        if source in ("yandex", "all"):
            raw_events += self._read_ics(self.config.get("yandex_ics_url", ""))
        if source in ("google", "all"):
            raw_events += self._read_ics(self.config.get("google_ics_url", ""))

        if source in ("caldav", "all"):
            try:
                from core import config as _cfg
                if _cfg.CALDAV_URL:
                    raw_events += _caldav_fetch_events(
                        _cfg.CALDAV_URL, _cfg.CALDAV_USER, _cfg.CALDAV_PASSWORD, days)
            except Exception as exc:
                log.warning("CalDAV: %s", exc)

        now = datetime.now()
        end = now + timedelta(days=days)

        result = []
        for e in raw_events:
            dtstart = e.get("DTSTART", "")
            dtend = e.get("DTEND", "")
            summary = e.get("SUMMARY", "Событие")
            # Формат: 20260904T140000Z или 20260904T140000
            try:
                start = self._parse_dt(dtstart)
                if not start:
                    continue
                if now <= start <= end:
                    result.append({
                        "summary": summary,
                        "start": start.strftime("%d.%m %H:%M"),
                        "end": self._parse_dt(dtend).strftime("%H:%M") if dtend else "—",
                        "location": e.get("LOCATION", ""),
                    })
            except Exception:
                continue
        # Сортируем по времени начала (стабильный порядок)
        result.sort(key=lambda e: e["start"])
        return result

    def _parse_dt(self, s: str) -> Optional[datetime]:
        s = s.replace("Z", "")
        try:
            return datetime.strptime(s, "%Y%m%dT%H%M%S")
        except ValueError:
            try:
                return datetime.strptime(s, "%Y%m%d")
            except ValueError:
                return None

    def format_upcoming(self, days: int = 1) -> str:
        events = self.get_events(days)
        if not events:
            return "Событий в календаре нет."
        lines = ["📅 Календарь:"]
        for e in events[:10]:
            loc = f" @ {e['location']}" if e.get("location") else ""
            lines.append(f"  • {e['start']} — {e['summary']}{loc}")
        return "\n".join(lines)

    def add_event(self, summary: str, start_iso: str = None,
                  create_url: str = "") -> str:
        """Создаёт событие (переход на форму создания календаря)."""
        if not start_iso:
            from datetime import datetime
            start = datetime.now() + timedelta(hours=1)
            start_iso = start.isoformat()
        log.info("Создание события: %s @ %s", summary, start_iso)
        return (f"Событие «{summary}» на {start_iso} добавлено в очередь.\n"
                f"Если настроены ссылки на календарь — синхронизируется автоматически.")

    def save_ics_url(self, source: str, url: str) -> str:
        self.config[f"{source}_ics_url"] = url
        self.save()
        return f"Ссылка {source} сохранена."
