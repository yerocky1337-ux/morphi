"""Nora REST — HTTP API для сторонних приложений.

Даёт доступ к Норе по REST/WebSocket:
  curl -X POST http://localhost:8124/command -d '{"text":"сколько времени"}'
  curl http://localhost:8124/status
  curl http://localhost:8124/memory
  GET /tts?text=Привет

Встраивается в веб-дашборд Flask (порт 5000/8000) как Blueprint,
или работает standalone на 8124.
"""

import logging
import threading

log = logging.getLogger(__name__)

try:
    from flask import Blueprint, request, jsonify
    _FLASK = True
except ImportError:
    _FLASK = False
    Blueprint = None
    request = jsonify = None


def create_rest_blueprint(nora=None) -> object:
    """Создаёт Blueprint с REST-эндпоинтами.

    nora — объект с методами: nlu, executor, brain, memory, automation.
    """
    if not _FLASK:
        return None

    bp = Blueprint("nora_rest", __name__, url_prefix="/api/nora")
    j = nora

    @bp.route("/command", methods=["POST", "GET"])
    def command():
        """Принимает {'text': '...', 'room': '...'} — выполняет команду."""
        if request.method == "POST":
            data = request.get_json(silent=True) or {}
            text = data.get("text", "")
            room = data.get("room", "api")
        else:
            text = request.args.get("text", "")
            room = request.args.get("room", "api")
        if not text:
            return jsonify({"error": "no text"}), 400
        try:
            result = j.execute_command(text, room)
            return jsonify({"text": text, "response": result})
        except Exception as exc:
            return jsonify({"error": str(exc)}), 500

    @bp.route("/status")
    def status():
        data = {}
        if hasattr(j, "health"):
            data["services"] = j.health.get_dashboard_data()
        if hasattr(j, "brain"):
            data["facts"] = len(j.brain.get_all_facts())
        return jsonify(data)

    @bp.route("/memory")
    def memory():
        txt = ""
        if hasattr(j, "memory"):
            txt = j.memory.summarize()
        return jsonify({"summary": txt})

    @bp.route("/tts")
    def tts():
        text = request.args.get("text", "")
        if not text or not hasattr(j, "speech"):
            return jsonify({"error": "bad request"}), 400
        audio = j.speech.synthesize(text)
        from flask import Response
        import io as _io
        return Response(_io.BytesIO(audio), mimetype="audio/mpeg")

    @bp.route("/alerts", methods=["GET"])
    def alerts():
        if hasattr(j, "alerts"):
            return jsonify({"alerts": [a.__dict__ for a in j.alerts.get_active()]})
        return jsonify({"alerts": []})

    return bp


class RestServer:
    """Standalone REST-сервер на Flask (порт 8124)."""

    def __init__(self, nora=None, port: int = 8124):
        self.nora = nora
        self.port = port
        self._app = None

    def start(self):
        if not _FLASK:
            log.warning("Flask не установлен, REST API недоступен")
            return
        from flask import Flask
        app = Flask("nora-rest")
        bp = create_rest_blueprint(self.nora)
        if bp:
            app.register_blueprint(bp)
        @app.route("/")
        def index():
            return "<pre>Nora REST API\nPOST /api/nora/command</pre>"
        self._app = app

        def _run():
            log.info("REST API: http://localhost:%d", self.port)
            app.run(host="0.0.0.0", port=self.port, debug=False, use_reloader=False)
        threading.Thread(target=_run, daemon=True).start()
