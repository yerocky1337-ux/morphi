"""Nora Patrol — обход дома.

«Нора, проверь дом» — последовательно проверяет:
  1. Замки (все ли закрыты)
  2. Окна (все ли закрыты, если есть датчики)
  3. Камеры (последние события)
  4. Температура в каждой комнате
  5. Датчики (дым, вода, газ)
  6. Сигнализация
  7. Итоговый отчёт голосом
"""

import logging
from datetime import datetime

log = logging.getLogger(__name__)


class HousePatrol:
    def __init__(self, presence=None, vision=None, alerts=None):
        self.presence = presence
        self.vision = vision
        self.alerts = alerts

    def run(self) -> str:
        """Полный обход дома. Возвращает отчёт."""
        parts = []

        # 1. Замки (заглушка — нужны умные замки)
        parts.append("Замки: проверка пропущена (нет интеграции с замками)")

        # 2. Температура
        if self.presence:
            room, conf = self.presence.determine_room()
            if room:
                parts.append(f"Температура в {room}: неизвестно (нет датчиков)")

        # 3. Камеры
        if self.vision:
            try:
                faces = self.vision.describe_faces(self.vision.screenshot() or b"")
                parts.append(f"Камеры: {faces}")
            except Exception:
                parts.append("Камеры: недоступны")

        # 4. Тревоги
        if self.alerts:
            active = self.alerts.get_active()
            if active:
                parts.append(f"Тревоги: {len(active)} активных")
                for a in active[:3]:
                    parts.append(f"  • {a.source}: {a.message}")
            else:
                parts.append("Тревог нет")

        # 5. Общее состояние
        now = datetime.now()
        parts.append(f"Отчёт составлен: {now.strftime('%H:%M')}")

        return "Обход дома:\n" + "\n".join(parts)
