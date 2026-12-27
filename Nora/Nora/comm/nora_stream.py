"""Nora Stream — голосовой веб-ввод и озвучка ответов.

Работает через расширение веб-дашборда:
  — Кнопка 🎤 в браузере: запись с микрофона → WebSocket на сервер
  — Сервер распознаёт (Whisper) → NLU → ответ
  — Ответ озвучивается и возвращается в браузер (UserMedia/play)

Также: чтение вслух (TTS любого текста) с регулировкой скорости.
"""

import base64
import logging
import time

log = logging.getLogger(__name__)


class StreamService:
    """Обработка аудио с браузера: STT + NLU + TTS."""

    def __init__(self, speech=None, nlu=None, executor=None,
                 personality=None, cogito=None):
        self.speech = speech
        self.nlu = nlu
        self.executor = executor
        self.personality = personality
        self.cogito = cogito
        self.sessions = {}
        self._last_activity = {}

    def handle_audio_b64(self, audio_b64: str, session_id: str = "web",
                         room: str = "web") -> dict:
        """Принимает base64 WAV из браузера, возвращает {text, response, audio_b64}."""
        try:
            audio_bytes = base64.b64decode(audio_b64)
        except Exception as exc:
            return {"error": f"bad audio: {exc}"}

        # Распознаём речь
        text = ""
        if self.speech and self.speech.stt_model:
            try:
                text = self.speech.transcribe_bytes(audio_bytes)
            except Exception as exc:
                log.warning("STT: %s", exc)
        if not text:
            return {"text": "", "response": "Не удалось распознать речь.",
                    "audio_b64": ""}

        # NLU + Executor
        nlu_result = self.nlu.parse(text) if self.nlu else {"intent": "conversation", "confidence": 0}
        response = self.executor.execute(
            nlu_result, user_text=text,
            personality=self.personality,
        ) if self.executor else "Ядро недоступно"

        if self.cogito:
            self.cogito.think(text, response, nlu_result.get("intent", ""))

        # Озвучиваем ответ
        audio_b64 = ""
        if self.speech:
            try:
                audio = self.speech.synthesize(response)
                audio_b64 = base64.b64encode(audio).decode()
            except Exception as exc:
                log.warning("TTS: %s", exc)

        self.sessions[session_id] = {
            "text": text, "response": response, "ts": time.time()
        }
        return {"text": text, "response": response, "audio_b64": audio_b64}


def synthesize_text(speech, text: str) -> str:
    """Синтезирует текст в base64-аудио (для чтения вслух)."""
    if not speech:
        return ""
    try:
        audio = speech.synthesize(text)
        return base64.b64encode(audio).decode()
    except Exception as exc:
        log.warning("TTS text: %s", exc)
        return ""
