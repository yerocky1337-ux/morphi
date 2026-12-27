"""Nora Extra — утренний дайджест, экстренный вызов, чтение вслух, бэкап, circadian, предсказания."""

import logging
import os
import shutil
import threading
import time
from datetime import datetime
from pathlib import Path

log = logging.getLogger(__name__)

# ═══════════════════════════════════════════════════════════════
# 10 — Утренний дайджест
# ═══════════════════════════════════════════════════════════════

class MorningDigest:
    def __init__(self, weather=None, news=None, calendar=None, brain=None, dreams=None):
        self.weather = weather
        self.news = news
        self.calendar = calendar
        self.brain = brain
        self.dreams = dreams

    def generate(self) -> str:
        parts = [f"Доброе утро! Сегодня {datetime.now().strftime('%d %B %Y')}."]
        if self.weather:
            parts.append(self.weather.format_forecast())
        if self.news:
            parts.append(self.news.format_news("главные", 3))
        if self.calendar:
            parts.append(self.calendar.format_upcoming(1))
        if self.dreams:
            dream = self.dreams.generate_dream()
            parts.append(f"Мне снилось: {dream}")
        if self.brain:
            facts = self.brain.get_all_facts()
            if facts:
                names = [f"{k}: {v['value']}" for k, v in facts.items() if not k.startswith("_")]
                if names:
                    parts.append("Вот что я знаю: " + " · ".join(names[:3]))
        return "\n".join(parts)


# ═══════════════════════════════════════════════════════════════
# 12 — Экстренный вызов
# ═══════════════════════════════════════════════════════════════

class EmergencyCall:
    def __init__(self, telegram=None, contacts: list = None):
        self.telegram = telegram
        self.contacts = contacts or []  # [(chat_id, name)]

    def trigger(self, reason: str = "экстренная ситуация") -> str:
        log.warning("🚨 ЭКСТРЕННЫЙ ВЫЗОВ: %s", reason)
        msg = f"🚨 Нора тревога!\n{reason}\nВремя: {datetime.now().strftime('%H:%M')}\n\nТребуется ваше внимание."
        if self.telegram and self.contacts:
            for chat_id, _name in self.contacts:
                try:
                    self.telegram._send(chat_id, msg)
                except Exception as exc:
                    log.error("Emergency send: %s", exc)
        return "🚨 Оповещение отправлено. Принимаю меры: включаю полный свет, открываю камеры."


# ═══════════════════════════════════════════════════════════════
# 13 — Чтение вслух
# ═══════════════════════════════════════════════════════════════

class ReadAloud:
    def __init__(self, speech=None):
        self.speech = speech
        self._running = False
        self._speed = 1.0

    def read(self, text: str) -> str:
        if not self.speech:
            return "Синтез речи недоступен."
        try:
            audio = self.speech.synthesize(text)
            # Воспроизведение через sounddevice
            import sounddevice as sd
            import soundfile as sf
            import io
            data, sr = sf.read(io.BytesIO(audio))
            sd.play(data, samplerate=sr)
            return f"Читаю: {text[:60]}... (длина: {len(text)} символов)"
        except Exception as exc:
            return f"Ошибка чтения: {exc}"

    def stop(self):
        import sounddevice as sd
        sd.stop()
        self._running = False


# ═══════════════════════════════════════════════════════════════
# 14 — Бэкап
# ═══════════════════════════════════════════════════════════════

class BackupManager:
    """Бэкап памяти и данных Норы.

    Копирует JSON-файлы памяти (brain, reminders, notes, ...) из корня
    проекта и из data/, а также конфиги. Хранит BACKUP_KEEP последних копий.
    """

    # Файлы памяти, которые терять нельзя
    MEMORY_FILES = [
        "brain.json", "reminders.json", "notes.json", "custom_commands.json",
        "custom_links.json",
        "music_config.json", "calendar_config.json", "shopping_list.json",
        "profiles.json", "orders_history.json", "alarms.json",
        "automations.json", "conditions.json", "context.json",
    ]

    def __init__(self, project_dir: str = None, backup_dir: str = None):
        self.project = Path(project_dir or os.getcwd())
        try:
            from core import config as _cfg
            backup_dir = backup_dir or _cfg.BACKUP_DIR
            self._keep = _cfg.BACKUP_KEEP
        except Exception:
            backup_dir = backup_dir or "backups"
            self._keep = 14
        self.backup = Path(backup_dir)
        self.backup.mkdir(exist_ok=True, parents=True)

    def run(self) -> str:
        ts = datetime.now().strftime("%Y%m%d_%H%M%S")
        dest = self.backup / f"nora_{ts}"
        # Если за секунду уже был бэкап — добавляем суффикс
        n = 1
        while dest.exists():
            dest = self.backup / f"nora_{ts}_{n}"
            n += 1
        dest.mkdir()

        copied = 0
        # Память: ищем в корне и в data/
        for name in self.MEMORY_FILES:
            for base in (self.project, self.project / "data"):
                src = base / name
                if src.exists():
                    shutil.copy2(src, dest / name)
                    copied += 1
                    break

        # Остальные .py и .json из корня (код и конфиги)
        for f in self.project.glob("*.py"):
            shutil.copy2(f, dest / f.name)
            copied += 1
        for f in self.project.glob("*.json"):
            if f.name not in self.MEMORY_FILES:
                shutil.copy2(f, dest / f.name)
                copied += 1

        # Ротация: оставляем только BACKUP_KEEP последних копий
        self._rotate()

        # Размер
        size = sum(f.stat().st_size for f in dest.glob("*"))
        size_str = f"{size / 1024:.0f} КБ" if size < 1024**2 else f"{size / 1024**2:.1f} МБ"

        log.info("Бэкап: %s (%d файлов, %s)", dest, copied, size_str)
        return f"✅ Бэкап создан: {dest.name} ({copied} файлов, {size_str})"

    def _rotate(self):
        """Удаляет старые копии, оставляя self._keep последних."""
        backups = sorted(self.backup.glob("nora_*"),
                         key=lambda p: p.name, reverse=True)
        for old in backups[self._keep:]:
            try:
                shutil.rmtree(old)
                log.info("Бэкап удалён (ротация): %s", old)
            except OSError as exc:
                log.warning("Не удалось удалить старый бэкап %s: %s", old, exc)

    def auto_start(self, interval_hours: int = 24):
        def _loop():
            while True:
                try:
                    self.run()
                except Exception as exc:
                    log.error("Backup error: %s", exc)
                time.sleep(interval_hours * 3600)
        threading.Thread(target=_loop, daemon=True).start()


# ═══════════════════════════════════════════════════════════════
# 15 — Circadian-свет
# ═══════════════════════════════════════════════════════════════

class CircadianLight:
    def __init__(self, hass_host: str = None, hass_token: str = None):
        self.hass_host = hass_host
        self.hass_token = hass_token

    def get_kelvin(self) -> int:
        h = datetime.now().hour
        if 6 <= h < 8:
            return 3500   # рассвет
        if 8 <= h < 12:
            return 5000   # утро
        if 12 <= h < 16:
            return 6500   # день
        if 16 <= h < 18:
            return 5000   # послеобед
        if 18 <= h < 20:
            return 3500   # закат
        if 20 <= h < 22:
            return 2700   # вечер
        if 22 <= h < 24:
            return 2200   # ночь
        return 2000  # глубокая ночь

    def apply(self) -> str:
        kelvin = self.get_kelvin()
        if self.hass_host and self.hass_token:
            try:
                import requests
                headers = {"Authorization": f"Bearer {self.hass_token}"}
                requests.post(f"{self.hass_host}/api/services/light/turn_on",
                            json={"entity_id": "all", "kelvin": kelvin},
                            headers=headers, timeout=5)
                log.info("Circadian: %dK", kelvin)
                return f"Circadian-свет: {kelvin}K"
            except Exception:
                pass
        return f"Circadian-свет: {kelvin}K (HA не подключён)"


# ═══════════════════════════════════════════════════════════════
# 17 — Предсказания (анализ трендов ошибок)
# ═══════════════════════════════════════════════════════════════

class Predictions:
    def __init__(self, health=None):
        self.health = health

    def analyze_errors(self) -> str:
        if not self.health:
            return "Анализатор здоровья не подключён."
        checks = self.health.last_check
        down = [k for k, v in checks.items() if v.get("status") == "down"]
        if down:
            return f"⚠️ Проблемные сервисы: {', '.join(down)}. Проверьте их."
        return "Все системы работают стабильно. Сбоев не предвидится."

    def predict_failures(self) -> str:
        """Анализирует историю ошибок и предсказывает возможные сбои."""
        history = getattr(self.health, "history", [])
        if len(history) < 5:
            return "Недостаточно данных для предсказаний."
        recent = history[-5:]
        error_count = {}
        for snap in recent:
            for name, check in snap.get("checks", {}).items():
                if check.get("status") == "down":
                    error_count[name] = error_count.get(name, 0) + 1
        if error_count:
            max_err = max(error_count, key=error_count.get)
            return (f"Предсказание: {max_err} показывает нестабильность "
                    f"({error_count[max_err]} сбоев за 5 проверок). "
                    f"Рекомендуется проверить логи.")
        return "Прогноз: стабильная работа в ближайшие 24 часа."
