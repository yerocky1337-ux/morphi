"""Household endpoints for the bundled mini_Nora server."""
from __future__ import annotations

import os
import secrets
import threading

from flask import Blueprint, jsonify, request

from home.nora_ha import HomeAssistant, HomeError, Settings
from home.nora_snapcast import AudioSettings, Snapcast
from home.nora_home_mqtt import HomeRelay
from home.nora_rooms import assign_rooms, read_rooms, room_light, room_status, voice_light


def register_home(app, env=None, factory=HomeAssistant, relay_factory=HomeRelay.configured, audio_factory=Snapcast):
    env = os.environ if env is None else env
    routes = Blueprint("nora_home", __name__, url_prefix="/home")
    lock = threading.Lock()
    relay = None
    audio_write = threading.Lock()

    @routes.errorhandler(HomeError)
    def failed(error):
        return jsonify(error=error.code), error.status

    def enabled():
        key = env.get("NORA_HOME_TOKEN", "")
        return 24 <= len(key) <= 512 and key.isascii() and key.isprintable() and not any(c.isspace() for c in key)

    @routes.before_request
    def require_home_token():
        key = env.get("NORA_HOME_TOKEN", "")
        if not enabled():
            raise HomeError("home_disabled", 503)
        supplied = request.headers.get("X-Nora-Home", "")
        if not secrets.compare_digest(key.encode(), supplied.encode()):
            raise HomeError("home_auth", 401)
        if request.headers.get("Origin"):
            raise HomeError("home_origin", 403)

    @routes.after_request
    def no_cache(response):
        response.headers["Cache-Control"] = "no-store"
        return response

    def connection():
        nonlocal relay
        if env.get("NORA_HOME_MQTT") != "1":
            return None
        with lock:
            if relay is None:
                relay = relay_factory(env)
                if relay is None:
                    raise HomeError("mqtt_offline", 503)
                relay.voice_allowed = voice_allowed
                relay.voice_handler = room_voice
        return relay

    def execute(service, body, still_current=None):
        service.validate(body)
        transport = connection()
        if transport is not None:
            transport.deliver(body)
        # A disconnect, another activation or a reassignment may have occurred
        # while waiting for the broker to deliver the approved command.
        if still_current is not None and not still_current():
            raise HomeError("voice_expired", 409)
        return service.action(body)

    def voice_allowed(room):
        if not enabled() or env.get("NORA_HOME_VOICE") != "1" or env.get("NORA_HOME_MQTT") != "1":
            return False
        settings = Settings.load(env)
        room_light(room, settings)
        return factory(settings).can_write()

    def room_voice(text, room, current):
        if not voice_allowed(room):
            return
        settings = Settings.load(env)
        execute(factory(settings), voice_light(text, room, settings), current)

    def start_mqtt():
        if enabled():
            try:
                connection()
            except HomeError:
                app.logger.warning("Home MQTT configuration unavailable")

    app.extensions["nora_start_home"] = start_mqtt

    @routes.get("/devices")
    def devices():
        rooms = read_rooms(env)
        sound = bool(env.get("NORA_SNAPCAST_URL", "").strip())
        audio_only = sound and any(r.get("speaker") for r in rooms.values()) and not any(
            env.get(k) for k in ("NORA_HA_URL", "NORA_HA_TOKEN", "NORA_HOME_LIGHTS")
        )
        result = [] if audio_only else factory(Settings.load(env)).devices()
        transport = None
        try:
            transport = connection()
            status = "disabled" if transport is None else ("online" if transport.ready.is_set() else "offline")
        except HomeError:
            status = "configuration"
        presence = transport.rooms(rooms) if transport else room_status(rooms, {}, 0)
        return jsonify(devices=assign_rooms(result, rooms), rooms=presence, mqtt=status, snapcast=sound)

    def speakers():
        return audio_factory(AudioSettings.load(env), read_rooms(env))

    @routes.get("/audio")
    def audio():
        return jsonify(speakers().snapshot())

    @routes.post("/audio")
    def set_audio():
        if not request.is_json or not request.content_length or request.content_length > 8192:
            raise HomeError("invalid_audio")
        if not audio_write.acquire(blocking=False):
            raise HomeError("audio_busy", 409)
        try:
            return jsonify(speakers().change(request.get_json(silent=True)))
        finally:
            audio_write.release()

    @routes.get("/state")
    def state():
        light = factory(Settings.load(env)).state(request.args.get("id"))
        return jsonify(device=assign_rooms([light], read_rooms(env))[0])

    @routes.post("/action")
    def action():
        if not request.is_json or not request.content_length or request.content_length > 2048:
            raise HomeError("invalid_action")
        body = request.get_json(silent=True)
        return jsonify(execute(factory(Settings.load(env)), body))

    app.register_blueprint(routes)
