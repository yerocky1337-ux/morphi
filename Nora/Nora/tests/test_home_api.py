"""mini_Nora home boundary and HA transport, independent of hardware and credentials."""
import io
import json
import wave
from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest
import requests
from flask import Flask

from client.nora_room import RoomSignal
from core import nora_skills
from home.nora_ha import HomeAssistant, HomeError, Settings
from home.nora_home_mqtt import HomeRelay
from home.nora_rooms import voice_light
from mini_Nora.home_routes import register_home

KEY = "fixture-test-only-token-" + "0" * 12
AUTH = {"X-Nora-Home": KEY}
LIGHT = {"entity_id": "light.desk", "state": "on",
         "attributes": {"friendly_name": "Стол", "brightness": 128, "private_attr": "unused"}}
ON = {"id": "light.desk", "action": "turn_on", "brightness": 64}


class Broker:
    def __init__(self):
        self.published = []
        self.topics = []
        self.mode = "normal"

    def subscribe(self, topic, qos):
        self.subscribed = topic
        self.topics.append(topic)
        return 0, len(self.topics)

    def publish(self, topic, payload, qos, retain):
        self.published.append((topic, payload, qos, retain))
        message = SimpleNamespace(topic=topic, payload=payload, retain=False)
        if self.mode == "retained":
            message.retain = True
        if self.mode == "forged":
            message.payload = payload.replace(b"64", b"33")
        if self.mode == "other":
            message.topic += "/other"
        if self.mode == "timeout":
            return SimpleNamespace(rc=0)
        self.on_message(self, None, message)
        self.on_message(self, None, message)
        return SimpleNamespace(rc=0)


@pytest.fixture()
def server(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    env = {"NORA_HA_URL": "http://127.0.0.1:8123/", "NORA_HA_TOKEN": "fixture-ha",
           "NORA_HOME_TOKEN": KEY, "NORA_HOME_LIGHTS": "light.desk,light.hall",
           "NORA_HOME_TIER": "1", "NORA_HOME_WRITE": "1"}
    fake = MagicMock()
    session = fake.return_value.__enter__.return_value
    reply = session.request.return_value.__enter__.return_value
    reply.status_code = 200
    reply.iter_content.return_value = [json.dumps([LIGHT, {"entity_id": "lock.door"}]).encode()]
    broker = Broker()
    relay = HomeRelay(broker, wait=0.01, env=env)
    code = SimpleNamespace(is_failure=False)
    broker.on_connect(broker, None, None, code, None)
    broker.on_subscribe(broker, None, len(broker.topics), [code], None)
    app = Flask("fixture")
    app.testing = True
    register_home(app, env, lambda settings: HomeAssistant(settings, fake), lambda _: relay)
    return SimpleNamespace(app=app, client=app.test_client(), env=env, session=session, reply=reply,
                           broker=broker, relay=relay)


def test_device_list(server):
    response = server.client.get("/home/devices", headers=AUTH)
    assert response.status_code == 200 and response.headers["Cache-Control"] == "no-store"
    devices = response.json["devices"]
    assert [i["id"] for i in devices] == ["light.desk", "light.hall"]
    assert devices[0]["name"] == "Стол" and devices[0]["dimmable"]
    assert devices[1]["state"] == "unavailable"
    assert not any(word in response.text for word in ("lock.door", "private_attr", "fixture-ha"))
    call = server.session.request.call_args
    assert call.args == ("GET", "http://127.0.0.1:8123/api/states")
    assert call.kwargs["headers"]["Authorization"] == "Bearer fixture-ha"
    assert call.kwargs["allow_redirects"] is False
    assert call.kwargs["timeout"] == (2, 4)
    assert not server.session.trust_env


def test_state(server):
    server.reply.iter_content.return_value = [json.dumps(LIGHT).encode()]
    response = server.client.get("/home/state?id=light.desk", headers=AUTH)
    assert response.json["device"]["brightness"] == 128
    assert server.session.request.call_args.args[1].endswith("/states/light.desk")
    assert server.client.get("/home/state?id=light.hall", headers=AUTH).status_code == 502
    assert server.client.get("/home/state?id=lock.door", headers=AUTH).status_code == 404


def test_home_token_required_even_on_loopback(server):
    for headers in ({}, {"X-Nora-Home": "incorrect"}):
        assert server.client.get("/home/devices?token=" + KEY, headers=headers).status_code == 401
    assert server.client.post("/home/action", headers=dict(AUTH, Origin="null"), json=ON).status_code == 403
    del server.env["NORA_HOME_TOKEN"]
    assert server.client.get("/home/devices", headers=AUTH).status_code == 503
    server.session.request.assert_not_called()


@pytest.mark.parametrize("body", [
    {}, [], {"id": "light.desk", "action": "toggle"}, dict(ON, id="lock.door"),
    dict(ON, brightness=True), dict(ON, brightness=0), dict(ON, brightness=256),
    dict(ON, action="turn_off"), dict(ON, tier=0), dict(ON, id="light.hall/../desk"),
    dict(ON, id="light.unlisted"), dict(ON, action="turn_on", url="http://example.invalid"),
])
def test_bad_request_never_reaches_ha(server, body):
    assert server.client.post("/home/action", headers=AUTH, json=body).status_code in {400, 404}
    server.session.request.assert_not_called()


@pytest.mark.parametrize("key,value", [
    ("NORA_HOME_WRITE", "0"), ("NORA_HOME_TIER", "2"), ("NORA_HOME_TIER", "3"), ("NORA_HOME_TIER", "4")
])
def test_permissions(server, key, value):
    server.env[key] = value
    assert server.client.post("/home/action", headers=AUTH, json=ON).status_code == 403
    server.session.request.assert_not_called()


@pytest.mark.parametrize("url", ["http://lan.local", "https://name:pass@host", "ftp://localhost",
                                 "http://127.0.0.1:70000", "https://host/path", "https://host?key=value"])
def test_endpoint_config(server, url):
    server.env["NORA_HA_URL"] = url
    with pytest.raises(HomeError):
        Settings.load(server.env)


def test_action_without_mqtt(server):
    response = server.client.post("/home/action", headers=AUTH, json=ON)
    assert response.json == {"accepted": True, "id": "light.desk"}
    call = server.session.request.call_args
    assert call.args == ("POST", "http://127.0.0.1:8123/api/services/light/turn_on")
    assert call.kwargs["json"] == {"entity_id": "light.desk", "brightness": 64}
    assert not server.broker.published


def test_relay_delivers_once(server):
    server.env["NORA_HOME_MQTT"] = "1"
    assert server.client.post("/home/action", headers=AUTH, json=ON).json["accepted"]
    topic, payload, qos, retain = server.broker.published[0]
    assert topic == server.broker.subscribed and not retain and qos == 1
    assert json.loads(payload)["light"] == ON
    assert b"fixture" not in payload and not server.relay.pending
    server.broker.on_message(None, None, SimpleNamespace(topic=topic, payload=payload, retain=False))
    server.session.request.assert_called_once()
    server.broker.on_disconnect()
    assert server.client.post("/home/action", headers=AUTH, json=ON).status_code == 503
    server.session.request.assert_called_once()


@pytest.mark.parametrize("mode", ["retained", "forged", "other", "timeout"])
def test_relay_rejects_mismatches(server, mode):
    server.env["NORA_HOME_MQTT"] = "1"
    server.broker.mode = mode
    assert server.client.post("/home/action", headers=AUTH, json=ON).status_code == 503
    assert not server.relay.pending
    server.session.request.assert_not_called()


@pytest.mark.parametrize("status", [301, 401, 403, 404, 500])
def test_upstream_errors_are_bounded(server, status):
    server.reply.status_code = status
    result = server.client.get("/home/devices", headers=AUTH)
    assert result.status_code in {404, 502}
    assert "fixture" not in result.text
    server.session.request.assert_called_once()


def test_timeout_no_automatic_write_retry(server):
    server.session.request.side_effect = requests.Timeout("fixture private diagnostic")
    r = server.client.post("/home/action", headers=AUTH, json=ON)
    assert r.status_code == 504 and r.json == {"error": "ha_timeout"}
    server.session.request.assert_called_once()


def test_oversized_and_invalid_json(server):
    for chunk in [b"bad format", b"x" * (8 * 1024 * 1024 + 1), b"{}"]:
        server.reply.iter_content.return_value = [chunk]
        assert server.client.get("/home/devices", headers=AUTH).status_code == 502


def test_room_assignment_cannot_extend_access(server, tmp_path):
    rooms = {"desk": {"name": "Кабинет", "devices": ["light.desk", "light.private"]}}
    (tmp_path / "data").mkdir()
    (tmp_path / "data" / "rooms.json").write_text(json.dumps(rooms))
    devices = server.client.get("/home/devices", headers=AUTH).json["devices"]
    assert [(d["id"], d["room"]) for d in devices] == [("light.desk", "Кабинет"), ("light.hall", None)]
    server.reply.iter_content.return_value = [json.dumps(LIGHT).encode()]
    assert server.client.get("/home/state?id=light.desk", headers=AUTH).json["device"]["room"] == "Кабинет"


@pytest.mark.parametrize("rooms", [
    {"a": {"name": "Ж", "devices": ["light.desk"]}, "b": {"name": "Б", "devices": ["light.desk"]}},
    {"bad/room": {"name": "Б", "devices": []}}, {"empty": None},
    {"a": {"name": "A", "devices": ["lock.front"]}}, [], {"a": {"name": "A", "devices": [None]}}
])
def test_bad_room_config(server, tmp_path, rooms):
    path = tmp_path / "bad.json"
    server.env["NORA_ROOMS_PATH"] = str(path)
    path.write_text(json.dumps(rooms))
    assert server.client.get("/home/devices", headers=AUTH).json["error"] == "rooms_configuration"


@pytest.fixture
def rooms(server, tmp_path, monkeypatch):
    server.path = tmp_path / "rooms.json"
    server.layout = {
        "study": {"name": "Кабинет", "pi": "pi-a", "speaker": "speaker-a", "devices": ["light.desk"]},
        "hall": {"name": "Прихожая", "pi": "pi-b", "devices": ["light.hall"]},
        "other": {"name": "Другая", "devices": []},
    }
    server.path.write_text(json.dumps(server.layout))
    server.env.update(NORA_HOME_MQTT="1", NORA_HOME_VOICE="1", NORA_ROOMS_PATH=str(server.path))
    server.now = 1800000000
    clock = SimpleNamespace(time=lambda: server.now)
    monkeypatch.setattr("home.nora_home_mqtt.time", clock)
    server.relay._speech = MagicMock()
    server.stt = server.relay._speech.transcribe_bytes
    server.stt.return_value = "Нора, включи свет!"
    server.app.extensions["nora_start_home"]()

    def send(kind, *, room="study", pi="pi-a", retained=False, age=0, **fields):
        body = {"pi": pi, "time": server.now - age, **fields}
        message = SimpleNamespace(topic=f"nora/room/{room}/{kind}", retain=retained,
                                  payload=json.dumps(body).encode())
        server.broker.on_message(None, None, message)
        # Wait until any worker spawned by this message has finished.
        assert server.relay._voice_slot.acquire(timeout=2)
        server.relay._voice_slot.release()

    server.send = send
    server.status = lambda: server.client.get("/home/devices", headers=AUTH).json["rooms"]
    return server


def test_pi_lifecycle_and_freshness(rooms):
    first, second, empty = rooms.status()
    assert first == dict(id="study", name="Кабинет", pi="pi-a", speaker="speaker-a",
                         online=False, listening=False)
    assert second["speaker"] is None and empty["pi"] is None
    rooms.send("online", pi="pi-b", online=True)
    rooms.send("online", online=True, age=65, retained=True)
    rooms.send("online", online=True, age=-6)
    assert not rooms.status()[0]["online"]
    rooms.send("online", online=True, retained=True)
    rooms.send("listening", retained=True)
    assert rooms.status()[0]["online"] and not rooms.status()[0]["listening"]
    rooms.send("listening")
    assert [r["listening"] for r in rooms.status()] == [True, False, False]
    rooms.now += 15
    assert rooms.status()[0]["online"] and not rooms.status()[0]["listening"]
    rooms.now += 50
    assert not rooms.status()[0]["online"]
    rooms.send("online", online=True)
    rooms.send("online", online=False, age=600)  # Will timestamp is from connection time.
    assert not rooms.status()[0]["online"]
    rooms.send("online", online=True)
    rooms.broker.on_disconnect()
    assert not rooms.status()[0]["online"]


@pytest.mark.parametrize("attr, value", [
    ("pi", "pi-b"), ("pi", "other/room"), ("speaker", "a#"), ("voice_light", "light.hall"),
    ("name", "прихожая"),
])
def test_pi_misconfiguration(rooms, attr, value):
    rooms.layout["study"][attr] = value
    rooms.path.write_text(json.dumps(rooms.layout))
    result = rooms.client.get("/home/devices", headers=AUTH)
    assert result.status_code == 503 and result.json == {"error": "rooms_configuration"}
    rooms.session.request.assert_not_called()


def test_room_file_cannot_overwrite_an_assignment(rooms):
    rooms.path.write_text('{"a":{"name":"A","pi":"pi-a","pi":"pi-b","devices":[]}}')
    assert rooms.client.get("/home/devices", headers=AUTH).status_code == 503


def test_only_command_subscription_confirms_delivery(rooms):
    broker = rooms.broker
    broker.topics.clear()
    ok = SimpleNamespace(is_failure=False)
    broker.on_connect(broker, None, None, ok, None)
    assert broker.topics == ["nora/room/+/online", "nora/room/+/listening", "nora/room/+/voice",
                             rooms.relay.topic]
    for mid in (1, 2, 3):
        broker.on_subscribe(None, None, mid, [ok], None)
        assert not rooms.relay.ready.is_set()
    broker.on_subscribe(None, None, 4, [ok], None)
    assert rooms.relay.ready.is_set()
    broker.on_disconnect()
    broker.on_subscribe(None, None, 4, [ok], None)
    assert not rooms.relay.ready.is_set()
    rooms.env["NORA_HOME_VOICE"] = "0"
    broker.topics.clear()
    broker.on_connect(broker, None, None, ok, None)
    assert "nora/room/+/voice" not in broker.topics


def test_pi_voice_routes_exactly_once_per_activation(rooms):
    a, b = "a" * 24, "b" * 24
    hall = {"room": "hall", "pi": "pi-b"}
    rooms.send("online", online=True)
    rooms.send("online", online=True, **hall)
    rooms.send("listening", capture=a)
    rooms.send("listening", capture=b, **hall)
    rooms.now += 5
    rooms.send("voice", capture=b, audio="0000")  # Recordings cannot cross rooms.
    rooms.send("voice", capture=a, audio="0000", **hall)
    rooms.stt.assert_not_called()
    rooms.send("voice", capture=a, audio="00010203")
    rooms.send("voice", capture=a, audio="00010203")
    rooms.send("listening", capture=a, age=5)
    rooms.send("voice", capture=a, audio="00010203")
    rooms.stt.assert_called_once()
    with wave.open(io.BytesIO(rooms.stt.call_args.args[0])) as wav:
        assert (wav.getframerate(), wav.getnchannels(), wav.getsampwidth()) == (16000, 1, 2)
        assert wav.readframes(2) == bytes.fromhex("00010203")
    rooms.stt.return_value = "Выключи лампу."
    rooms.send("voice", capture=b, audio="0000", **hall)
    calls = rooms.session.request.call_args_list
    assert [(call.args[1].split("/")[-1], call.kwargs["json"]) for call in calls] == [
        ("turn_on", {"entity_id": "light.desk"}), ("turn_off", {"entity_id": "light.hall"})]
    assert len(rooms.broker.published) == 2
    assert all(b"audio" not in p[1] and b"fixture" not in p[1] for p in rooms.broker.published)


def test_pi_to_home_assistant_with_wire_messages(rooms, monkeypatch):
    monkeypatch.setattr("client.nora_room.time", SimpleNamespace(time=lambda: rooms.now))
    for key, value in {"MQTT_BROKER": "localhost", "MQTT_TLS": "0", "NORA_PI_ID": "pi-b",
                       "NORA_HOME_MQTT": "1", "NORA_HOME_VOICE": "1"}.items():
        monkeypatch.setenv(key, value)
    pi = MagicMock()
    pi.is_connected.return_value = True

    def publish(topic, payload, qos, retain):
        message = SimpleNamespace(topic=topic, payload=payload.encode(), retain=retain)
        rooms.broker.on_message(None, None, message)
        return SimpleNamespace(rc=0)

    pi.publish.side_effect = publish
    signal = RoomSignal(pi, "hall")
    signal.online()
    assert signal.listening()
    rooms.now += 5
    assert signal.send(b"\x00\x01")
    assert rooms.relay._voice_slot.acquire(timeout=2)
    rooms.relay._voice_slot.release()
    rooms.session.request.assert_called_once()
    assert rooms.session.request.call_args.kwargs["json"] == {"entity_id": "light.hall"}
    assert rooms.status()[1]["listening"]
    signal.stop()
    assert not rooms.status()[1]["online"]


@pytest.mark.parametrize("when", ["recording", "delivery"])
def test_room_assignment_pinned_through_delivery(rooms, when, monkeypatch):
    def reassign():
        rooms.layout["study"]["devices"] = ["light.hall"]
        rooms.layout["hall"]["devices"] = ["light.desk"]
        rooms.path.write_text(json.dumps(rooms.layout))

    rooms.send("online", online=True)
    rooms.send("listening", capture="a" * 24)
    if when == "recording":
        reassign()
    else:
        publish = rooms.broker.publish

        def delayed(*args, **kwargs):
            reassign()
            return publish(*args, **kwargs)

        monkeypatch.setattr(rooms.broker, "publish", delayed)
    rooms.send("voice", capture="a" * 24, audio="0000")
    assert rooms.stt.called == (when == "delivery")
    rooms.session.request.assert_not_called()


@pytest.mark.parametrize("key, value", [
    ("NORA_HOME_TOKEN", ""), ("NORA_HOME_WRITE", "0"), ("NORA_HOME_TIER", "3"),
    ("NORA_HOME_VOICE", "0"), ("NORA_HOME_MQTT", "0"), ("NORA_HOME_LIGHTS", "light.hall"),
])
def test_no_recognition_without_explicit_voice_access(rooms, key, value):
    rooms.env[key] = value
    rooms.send("online", online=True)
    rooms.send("listening", capture="a" * 24)
    rooms.send("voice", capture="a" * 24, audio="0102")
    rooms.stt.assert_not_called()
    rooms.session.request.assert_not_called()


def test_rejects_stale_retained_unactivated_or_malformed_audio(rooms):
    capture = "a" * 24
    rooms.send("listening", capture=capture)  # No online signal.
    rooms.send("online", online=True)
    rooms.send("voice", capture=capture, audio="0102")
    rooms.send("listening", capture=capture)
    rooms.send("voice", capture=capture, audio="0102", retained=True)
    rooms.send("voice", capture=capture, audio="0102", pi="pi-b")
    rooms.send("voice", capture=capture, audio="0102", action="turn_off")
    rooms.send("voice", capture=capture, audio="0102", age=1)
    rooms.send("voice", capture=capture, audio="0102" * 161000)
    rooms.now += 16
    rooms.send("voice", capture=capture, audio="0102")
    for audio in ("invalid", "ff", ""):
        rooms.now += 1
        rooms.send("listening", capture=capture)
        rooms.send("voice", capture=capture, audio=audio)
        rooms.send("voice", capture=capture, audio="0102")
    rooms.stt.assert_not_called()
    rooms.session.request.assert_not_called()


@pytest.mark.parametrize("change", ["room", "offline", "disconnect", "late", "tier", "question", "broker"])
def test_revalidate_before_voice_execution(rooms, change):
    def recognize(_):
        if change == "room":
            rooms.layout["study"]["pi"] = "pi-c"
            rooms.path.write_text(json.dumps(rooms.layout))
        elif change == "offline":
            rooms.relay.signals.clear()
        elif change == "disconnect":
            rooms.broker.on_disconnect()
        elif change == "late":
            rooms.now += 31
        elif change == "tier":
            rooms.env["NORA_HOME_TIER"] = "4"
        elif change == "question":
            return "Включи свет?"
        elif change == "broker":
            rooms.broker.mode = "timeout"
        return "включи свет"

    rooms.stt.side_effect = recognize
    rooms.send("online", online=True)
    rooms.send("listening", capture="a" * 24)
    rooms.send("voice", capture="a" * 24, audio="0000")
    rooms.stt.assert_called_once()
    rooms.session.request.assert_not_called()


def test_voice_light_must_be_unambiguous_and_allowed(rooms):
    settings = Settings.load(rooms.env)
    room = {"devices": ["light.desk", "light.hall"]}
    with pytest.raises(HomeError, match="no_room_light"):
        voice_light("включи свет", room, settings)
    room["voice_light"] = "light.hall"
    assert voice_light("погаси свет", room, settings) == {"id": "light.hall", "action": "turn_off"}
    for phrase in ("свет", "не включи свет", "включи свет?", "включи свет в прихожей", None):
        with pytest.raises(HomeError, match="unknown_phrase"):
            voice_light(phrase, room, settings)


def test_legacy_hass_needs_chosen_lamp_and_never_bypasses_rooms(monkeypatch, tmp_path):
    monkeypatch.chdir(tmp_path)
    for key in list(nora_skills.os.environ):
        if key.startswith(("NORA_HOME_", "NORA_HA_")) or key in ("NORA_ROOMS_PATH", "HASS_LIGHT_ENTITY"):
            monkeypatch.delenv(key)
    monkeypatch.setattr(nora_skills.config, "HASS_TOKEN", "test-token")
    monkeypatch.setattr(nora_skills.config, "HASS_HOST", "http://127.0.0.1:8123")
    api = MagicMock(return_value=[])
    monkeypatch.setattr(HomeAssistant, "_api", api)
    skill = nora_skills.cmd_smart_home_light
    skill(text="включи свет")
    monkeypatch.setenv("HASS_LIGHT_ENTITY", "light.desk")
    skill(text="Свет включён?")
    skill(text="выключи свет?")
    skill(text="выключи свет", profiles=SimpleNamespace(get_profile=lambda: {"name": "guest"}))
    api.assert_not_called()
    skill(text="включи свет")
    api.assert_called_once_with("services/light/turn_on", {"entity_id": "light.desk"})
    monkeypatch.setenv("NORA_HOME_WRITE", "0")
    skill(text="выключи свет")
    api.assert_called_once()
