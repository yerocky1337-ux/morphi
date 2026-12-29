"""Nora REST — HTTP API для сторонних приложений.

Даёт доступ к Норе по REST/WebSocket:
  Требуется Authorization: Bearer <DASHBOARD_TOKEN> для всех маршрутов.
Встраивается в веб-дашборд Flask (порт 5000/8000) как Blueprint,
или работает standalone на 8124.
"""

from collections import deque
import hmac
import os
import time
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


def _local_guard(token):
    recent = deque()
    lock = threading.Lock()
    expected = ("Bearer " + token).encode()

    def guard():
        with lock:
            now = time.monotonic()
            while recent and recent[0] <= now - 60:
                recent.popleft()
            if len(recent) >= 120:
                return jsonify(error="rate limit"), 429, {"Retry-After": "60"}
            recent.append(now)
        if (request.remote_addr not in ("127.0.0.1", "::1")
                or request.host.split(":")[0].lower() not in ("127.0.0.1", "localhost")
                or request.headers.get("Origin", request.host_url.rstrip("/")) != request.host_url.rstrip("/")):
            log.warning("REST: rejected peer, host or origin")
            return jsonify(error="forbidden"), 403
        if not hmac.compare_digest(request.headers.get("Authorization", "").encode(), expected):
            log.warning("REST: authentication denied")
            return jsonify(error="unauthorized"), 401
        if request.headers.get("Transfer-Encoding") or (request.content_length or 0) > 65536:
            return jsonify(error="request too large"), 413

    return guard


def create_rest_blueprint(nora=None) -> object:
    """Создаёт Blueprint с REST-эндпоинтами.

    nora — объект с методами: nlu, executor, brain, memory, automation.
    """
    if not _FLASK:
        return None

    token = os.environ.get("DASHBOARD_TOKEN", "").strip()
    if not token:
        log.error("REST disabled: DASHBOARD_TOKEN required")
        return None
    bp = Blueprint("nora_rest", __name__, url_prefix="/api/nora")
    bp.before_request(_local_guard(token))
    j = nora

    @bp.route("/command", methods=["POST", "GET"])
    def command():
        """Принимает {'text': '...', 'room': '...'} — выполняет команду."""
        if request.method == "POST":
            data = request.get_json(silent=True) or {}
            if not isinstance(data, dict):
                return jsonify({"error": "invalid command"}), 400
            text = data.get("text", "")
            room = data.get("room", "api")
        else:
            text = request.args.get("text", "")
            room = request.args.get("room", "api")
        if not isinstance(text, str) or not isinstance(room, str):
            return jsonify({"error": "invalid command"}), 400
        if not text:
            return jsonify({"error": "no text"}), 400
        try:
            result = j.execute_command(text, room)
            return jsonify({"text": text, "response": result})
        except Exception:
            return jsonify({"error": "command failed"}), 500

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
        from werkzeug.serving import WSGIRequestHandler

        class PrivateRequestHandler(WSGIRequestHandler):
            def log_request(self, code="-", size="-"):
                # Never include the raw URL, query string or headers.
                self.log("info", "REST status=%s bytes=%s", code, size)

        app = Flask("nora-rest", static_folder=None)
        app.config["MAX_CONTENT_LENGTH"] = 65536
        bp = create_rest_blueprint(self.nora)
        if bp is None:
            return
        app.register_blueprint(bp)

        @app.before_request
        def protect_other_routes():
            if request.blueprint != bp.name:
                return guard()

        guard = _local_guard(os.environ["DASHBOARD_TOKEN"].strip())
        @app.route("/")
        def index():
            return "<pre>Nora REST API\nPOST /api/nora/command</pre>"
        self._app = app

        def _run():
            log.info("REST API: http://localhost:%d", self.port)
            app.run(host="127.0.0.1", port=self.port, debug=False, use_reloader=False,
                    request_handler=PrivateRequestHandler)
        threading.Thread(target=_run, daemon=True).start()
