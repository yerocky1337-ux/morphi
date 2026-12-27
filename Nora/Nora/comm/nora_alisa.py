"""Nora Alisa — интеграция с Яндекс Алисой и Салют (Sber).

Навык Алисы: https://dialogs.yandex.ru — создайте навык «Nora».
Даёт Алисе: «Алиса, спроси у Норы...» → WEBHOOK на наш REST.

Также Салют (Sber): SmartApp SDK (TEXT_ACTION).
"""

import logging
import threading

log = logging.getLogger(__name__)


class AlisaSkill:
    """Обработчик webhook-запросов от Яндекс Диалогов."""

    def __init__(self, nora=None):
        self.nora = nora
        self.allowed_tokens = []  # OAuth, если нужна защита

    def handle(self, request_json: dict) -> dict:
        """Обрабатывает POST от Алисы. Возвращает ответ для Алисы."""
        request = request_json.get("request", {})
        text = request.get("command") or request.get("original_utterance", "")
        session = request_json.get("session", {})
        user_id = session.get("user_id", "alisa")
        log.debug("Алиса: запрос от %s: %s", user_id, text)

        # Выполняем команду Норы
        response_text = "Извините, ядро Норы недоступно."
        if self.nora and hasattr(self.nora, "execute_command"):
            try:
                response_text = self.nora.execute_command(text, "alisa")
            except Exception as exc:
                log.error("Alisa handle: %s", exc)
                response_text = "Произошла ошибка."

        return {
            "version": request_json.get("version", "1.0"),
            "session": session,
            "response": {
                "text": response_text,
                "tts": response_text,
                "end_session": False,
            },
        }

    def as_flask_handler(self):
        """Возвращает Flask handler-функцию."""
        def handler():
            from flask import request, jsonify
            data = request.get_json(silent=True) or {}
            resp = self.handle(data)
            return jsonify(resp)
        return handler


class SalutSkill:
    """Обработчик SmartApp для Сбера (Салют)."""

    def __init__(self, nora=None):
        self.nora = nora

    def handle(self, request_json: dict) -> dict:
        payload = request_json.get("payload", {})
        intent = payload.get("intent", {})
        slots = intent.get("slots", {})
        command = slots.get("command", {})
        text = command.get("value", "") if isinstance(command, dict) else str(command)

        response_text = "Ядро Норы недоступно."
        if self.nora and hasattr(self.nora, "execute_command"):
            try:
                response_text = self.nora.execute_command(text, "salut")
            except Exception as exc:
                log.error("Salut handle: %s", exc)

        return {
            "payload": {
                "pronounceText": response_text,
                "items": [{"bubble": {"text": response_text}}],
            }
        }


def run_skill_server(nora, port: int = 8123):
    """Запускает Flask-сервер для навыков (Алиса + Салют)."""
    try:
        from flask import Flask, request, jsonify
    except ImportError:
        log.warning("Flask не установлен")
        return

    app = Flask("nora-skills")
    alisa = AlisaSkill(nora)
    salut = SalutSkill(nora)

    @app.route("/alisa", methods=["POST"])
    def alisa_endpoint():
        return jsonify(alisa.handle(request.get_json(silent=True) or {}))

    @app.route("/salut", methods=["POST"])
    def salut_endpoint():
        return jsonify(salut.handle(request.get_json(silent=True) or {}))

    def _run():
        log.info("Навыки (Алиса/Салют): http://localhost:%d", port)
        app.run(host="0.0.0.0", port=port, debug=False, use_reloader=False)
    threading.Thread(target=_run, daemon=True).start()
