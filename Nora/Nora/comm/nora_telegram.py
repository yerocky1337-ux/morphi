"""Nora Telegram — удалённое управление через Telegram-бота.

Работает через long polling (без открытия портов, без VPN):
  pip install python-telegram-bot
  @BotFather → новый бот → токен → TELEGRAM_BOT_TOKEN в config.py

Примеры сообщений:
  «свет» → включить свет
  «статус» → отчёт о состоянии систем
  «камера спальня» → последний кадр с камеры
  «какие команды» → список команд
"""

from collections import deque
import logging
import threading
import time
from typing import Optional, Callable

log = logging.getLogger(__name__)

# Allowlist по умолчанию — из конфига/.env (TELEGRAM_ALLOWED_IDS=123,456).
# Пустой список отключает команды.
try:
    from core import config as _config
    CHAT_WHITELIST = list(getattr(_config, "TELEGRAM_ALLOWED_IDS", []))
except Exception:
    CHAT_WHITELIST = []


class TelegramBot:
    def __init__(self, token: str, allowed_ids: list = None, owner_id: Optional[int] = None):
        self.token = token
        self.allowed_ids = allowed_ids if allowed_ids is not None else CHAT_WHITELIST
        self.owner_id = owner_id
        self._commands = deque()
        self._callback: Optional[Callable] = None
        self._running = True
        self._last_update_id = 0
        self._available = False
        self._check_dependency()

    def _authorized(self, msg):
        sender = getattr(getattr(msg, "from_user", None), "id", None)
        return (type(sender) is int and sender > 0 and sender == msg.chat_id
                and sender == self.owner_id and sender in self.allowed_ids)

    def _allow_command(self):
        now = time.monotonic()
        while self._commands and self._commands[0] <= now - 60:
            self._commands.popleft()
        if len(self._commands) >= 30:
            return False
        self._commands.append(now)
        return True

    def _check_dependency(self):
        import importlib.util
        self._available = importlib.util.find_spec("telegram") is not None
        if not self._available:
            log.warning("python-telegram-bot не установлен. pip install python-telegram-bot")

    def set_callback(self, cb: Callable):
        """Функция, получающая (text) от пользователя."""
        self._callback = cb

    def _send(self, chat_id: int, text: str):
        try:
            import telegram
            bot = telegram.Bot(token=self.token)
            bot.send_message(chat_id=chat_id, text=text)
        except Exception:
            log.error("Telegram send error")

    def _poll_loop(self):
        if not self._available:
            log.warning("Telegram-бот не запущен (нет зависимости)")
            return

        import telegram
        try:
            bot = telegram.Bot(token=self.token)
            log.info("Telegram-бот запущен. Ищу обновления...")
            while self._running:
                try:
                    updates = bot.get_updates(offset=self._last_update_id + 1, timeout=30)
                    for upd in updates:
                        self._last_update_id = upd.update_id
                        msg = upd.message
                        if not msg or not msg.text:
                            continue
                        chat_id = msg.chat_id
                        text = msg.text.strip()

                        if not self._authorized(msg):
                            log.warning("Telegram: доступ запрещён")
                            continue
                        if not self._allow_command():
                            log.warning("Telegram: превышен лимит команд")
                            continue
                        if self._callback:
                            try:
                                response = self._callback(text, chat_id)
                                if response:
                                    self._send(chat_id, str(response))
                            except Exception:
                                log.error("Telegram callback error")
                                self._send(chat_id, "Не удалось выполнить команду.")

                except Exception:
                    log.warning("Telegram poll error")
                    time.sleep(5)
        except Exception:
            log.error("Telegram init error")

    def start(self):
        if not self.owner_id or self.owner_id not in self.allowed_ids:
            log.warning("Telegram отключён: укажите TELEGRAM_OWNER_ID в TELEGRAM_ALLOWED_IDS")
            return
        threading.Thread(target=self._poll_loop, daemon=True).start()

    def stop(self):
        self._running = False
