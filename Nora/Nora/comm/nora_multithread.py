"""Nora Multithread — многопоточная обработка команд из разных комнат.

Позволяет:
  - Двум людям в разных комнатах обратиться одновременно — ответ в обе стороны
  - Каждый запрос обрабатывается в своём потоке
  - Ответы идут в правильную комнату (по MQTT топику или Snapcast-группе)
  - Запросы ставятся в очередь, не теряются
"""

import logging
import queue
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from typing import Callable, Optional
from dataclasses import dataclass, field

log = logging.getLogger(__name__)


@dataclass
class UserRequest:
    text: str
    room: str
    user: str = "unknown"
    lang: str = "ru"
    request_id: str = field(default_factory=lambda: str(uuid.uuid4())[:8])
    created: float = field(default_factory=time.time)


class MultiThreadNora:
    def __init__(self, max_workers: int = 4):
        self.executor = ThreadPoolExecutor(max_workers=max_workers)
        self.request_queue: queue.Queue = queue.Queue()
        self.responses: dict[str, dict] = {}
        self._handler: Optional[Callable] = None
        self._responder: Optional[Callable] = None
        self.room_sessions: dict[str, dict] = {}
        self._lock = threading.Lock()
        self._running = True

    def set_handler(self, handler: Callable):
        """Обрабатывает запрос, возвращает текст ответа."""
        self._handler = handler

    def set_responder(self, responder: Callable):
        """Отправляет ответ: responder(room, text)."""
        self._responder = responder

    def handle(self, text: str, room: str, user: str = "unknown", lang: str = "ru") -> str:
        """Основной вход: создаёт запрос и обрабатывает в пуле потоков."""
        req = UserRequest(text=text, room=room, user=user, lang=lang)
        log.info("Запрос [%s] из %s: %s", req.request_id, room, text[:50])

        future = self.executor.submit(self._process, req)
        try:
            return future.result()
        except Exception as exc:
            log.error("Ошибка обработки [%s]: %s", req.request_id, exc)
            return "Произошла ошибка при обработке запроса."

    def handle_async(self, text: str, room: str, user: str = "unknown", lang: str = "ru"):
        """Асинхронно: ответ пойдёт через responder."""
        req = UserRequest(text=text, room=room, user=user, lang=lang)
        self.executor.submit(self._process_async, req)

    def _process(self, req: UserRequest) -> str:
        if not self._handler:
            return "Обработчик не установлен."
        with self._lock:
            if req.room not in self.room_sessions:
                self.room_sessions[req.room] = {"count": 0, "last": None}
            self.room_sessions[req.room]["count"] += 1
            self.room_sessions[req.room]["last"] = req.text

        response = self._handler(req.text, room=req.room, user=req.user, lang=req.lang)
        with self._lock:
            self.responses[req.request_id] = {
                "response": response, "room": req.room, "user": req.user
            }
        return response

    def _process_async(self, req: UserRequest):
        try:
            response = self._process(req)
            if self._responder:
                self._responder(req.room, response)
        except Exception as exc:
            log.error("Async error [%s]: %s", req.request_id, exc)

    def get_response(self, request_id: str) -> Optional[dict]:
        with self._lock:
            return self.responses.get(request_id)

    def get_rooms_sessions(self) -> str:
        lines = ["🏠 Комнаты:"]
        with self._lock:
            for room, data in self.room_sessions.items():
                lines.append(f"  • {room}: {data['count']} запросов, последний: {data['last'][:40]}")
        return "\n".join(lines)

    def shutdown(self):
        self._running = False
        self.executor.shutdown(wait=False)
