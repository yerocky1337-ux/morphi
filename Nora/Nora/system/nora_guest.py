"""Nora Guest — гостевой режим с ограничениями.

Ограничения гостевого режима:
  - Камеры: не показывает, не упоминает, не отправляет снимки
  - Замки: не управляет, не показывает статус
  - Сигнализация: не отключает, не показывает код
  - История: не показывает предыдущие разговоры и личные факты
  - Напоминания: не показывает чужие
  - Громкость: ограничена max_volume
"""

import logging

log = logging.getLogger(__name__)


class GuestMode:
    def __init__(self, profiles=None):
        self.profiles = profiles

    @property
    def is_active(self) -> bool:
        if self.profiles:
            prof = self.profiles.get_profile()
            return prof.get("guest_mode", False)
        return False

    def can_show_cameras(self) -> bool:
        if self.profiles:
            return self.profiles.get_profile().get("allow_cameras", False)
        return True

    def can_control_locks(self) -> bool:
        if self.profiles:
            return self.profiles.get_profile().get("allow_locks", False)
        return True

    def can_show_history(self) -> bool:
        if self.profiles:
            return self.profiles.get_profile().get("allow_history", False)
        return True

    def can_trigger_alarms(self) -> bool:
        if self.profiles:
            return self.profiles.get_profile().get("allow_alarms", False)
        return True

    def max_volume(self) -> int:
        if self.profiles:
            return self.profiles.get_profile().get("max_volume", 100)
        return 100

    def filter_response(self, intent: str, response: str) -> str:
        if not self.is_active:
            return response

        camera_intents = {"look_at_screen", "who_is_there", "show_camera"}
        lock_intents = {"lock_door", "unlock_door", "door_status"}
        history_intents = {"memory_ask", "reminder_list", "context_what", "what_we_talked"}

        if intent in camera_intents and not self.can_show_cameras():
            return "Извините, камеры недоступны в текущем режиме."
        if intent in lock_intents and not self.can_control_locks():
            return "Управление замками временно недоступно."
        if intent in history_intents and not self.can_show_history():
            return "Эта информация временно недоступна."

        return response
