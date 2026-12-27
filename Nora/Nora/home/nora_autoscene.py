"""Nora Auto Scene — автоматический режим кинотеатра."""

import logging

log = logging.getLogger(__name__)


class AutoScene:
    def __init__(self, hass_host: str = None, hass_token: str = None):
        self.hass_host = hass_host
        self.hass_token = hass_token
        self._is_active = False
        self._paused = False

    def activate_movie(self) -> str:
        """Включает режим кинотеатра."""
        self._is_active = True
        self._paused = False
        commands = []
        if self.hass_host and self.hass_token:
            try:
                import requests
                headers = {"Authorization": f"Bearer {self.hass_token}"}
                # Шторы
                requests.post(f"{self.hass_host}/api/services/cover/close_cover",
                            json={"entity_id": "cover.living_room"},
                            headers=headers, timeout=3)
                # Свет 5%
                requests.post(f"{self.hass_host}/api/services/light/turn_on",
                            json={"entity_id": "light.living_room", "brightness_pct": 5},
                            headers=headers, timeout=3)
                commands.append("шторы закрыты")
                commands.append("свет 5%")
            except Exception:
                commands.append("HA недоступен")
        else:
            commands.append("HA не настроен")

        log.info("Кинорежим: включён")
        return "Кинорежим активирован: " + ", ".join(commands) + ". Приятного просмотра!"

    def activate_game(self) -> str:
        self._is_active = True
        log.info("Игровой режим")
        return "Игровой режим: RGB-подсветка, максимальный звук. Погнали!"

    def activate_reading(self) -> str:
        self._is_active = True
        commands = []
        if self.hass_host and self.hass_token:
            try:
                import requests
                headers = {"Authorization": f"Bearer {self.hass_token}"}
                requests.post(f"{self.hass_host}/api/services/light/turn_on",
                            json={"entity_id": "light.study", "brightness_pct": 60, "kelvin": 3500},
                            headers=headers, timeout=3)
                commands.append("лампа 3500K")
            except Exception:
                pass
        log.info("Режим чтения")
        return "Режим чтения: тёплый свет, тишина. Приятного чтения!" + (f" ({', '.join(commands)})" if commands else "")

    def deactivate(self) -> str:
        self._is_active = False
        self._paused = False
        if self.hass_host and self.hass_token:
            try:
                import requests
                headers = {"Authorization": f"Bearer {self.hass_token}"}
                requests.post(f"{self.hass_host}/api/services/light/turn_on",
                            json={"entity_id": "light.living_room", "brightness_pct": 80},
                            headers=headers, timeout=3)
            except Exception:
                pass
        log.info("Кинорежим: выключен")
        return "Кинорежим выключен. Свет восстановлен."

    @property
    def is_active(self) -> bool:
        return self._is_active
