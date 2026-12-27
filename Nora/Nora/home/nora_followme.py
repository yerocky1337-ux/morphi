"""Nora Follow-me — автоматический свет по комнатам."""

import logging
from typing import Optional

log = logging.getLogger(__name__)


class FollowMe:
    """Включает свет в той комнате, где пользователь, выключает в покинутой."""

    def __init__(self, presence=None):
        self.presence = presence
        self._previous_room: Optional[str] = None
        self._enabled = True
        self.cooldown = 30  # секунд между переключениями

    def tick(self) -> Optional[str]:
        """Проверяет, нужно ли переключить свет.

        Returns:
            str — команда для HA, или None
        """
        if not self._enabled or not self.presence:
            return None

        room, conf = self.presence.determine_room()
        if not room or conf < 0.6:
            return None

        if room != self._previous_room:
            old = self._previous_room
            self._previous_room = room
            log.info("Follow-me: %s → %s", old, room)
            commands = []
            if old:
                commands.append(f"light/{old}/off")
            commands.append(f"light/{room}/on")
            return " | ".join(commands)

        return None
