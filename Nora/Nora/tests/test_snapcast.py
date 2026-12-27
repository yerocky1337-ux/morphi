"""Exercise the room audio routes through Flask with no hardware or network."""
import json
from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest
import requests
from flask import Flask

from home.nora_ha import HomeError
from home.nora_snapcast import AudioSettings, Snapcast
from mini_Nora.home_routes import register_home

KEY = "nora-fixture-example-" + "0" * 24
HEADERS = {"X-Nora-Home": KEY}
FIRST = "00:12:34:56:78:90#2"
SWITCH = {"id": FIRST, "members": [FIRST, "kitchen"], "group": "group-1", "stream": "Radio"}


def client(key, online=True):
    return {"id": key, "host": {"ip": "not_public"}, "connected": online,
            "config": {"name": "Гостиная" if key == FIRST else "", "volume": {"muted": True, "percent": 46}}}


@pytest.fixture
def audio(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    rooms = tmp_path / "rooms.json"
    rooms.write_text(json.dumps({
        "lounge": {"name": "Зал", "devices": [], "speaker": FIRST},
        "kitchen": {"name": "Кухня", "devices": [], "speaker": "kitchen"},
        "den": {"name": "Кабинет", "devices": [], "speaker": "missing"},
    }), encoding="utf-8")
    env = {"NORA_HOME_TOKEN": KEY, "NORA_ROOMS_PATH": str(rooms), "NORA_HOME_WRITE": "1",
           "NORA_HOME_TIER": "1", "NORA_SNAPCAST_URL": "http://127.0.0.1:1780",
           "NORA_SNAPCAST_TOKEN": "fixture-local", "NORA_SNAPCAST_STREAMS": "Radio,Mac,Radio"}
    data = {"streams": [
        {"id": "Mac", "uri": "private_endpoint", "status": "playing",
         "properties": {"metadata": {"title": "Между огнями", "artist": ["Нора", "Утро"], "artUrl": "secret"}}},
        {"id": "Radio", "status": "idle"}, {"id": "private-source", "status": "playing"}],
        "groups": [{"id": "group-1", "name": "Квартира", "stream_id": "Mac", "muted": False,
                    "clients": [client(FIRST), client("kitchen", False)]},
                   {"id": "group-2", "stream_id": "private-source", "clients": [client("other-room")]}]}
    fake = MagicMock()
    session = fake.return_value.__enter__.return_value
    item = session.post.return_value.__enter__.return_value
    seen = []
    fault = {}

    def send(url, **kwargs):
        assert url == "http://127.0.0.1:1780/jsonrpc"
        assert not kwargs["allow_redirects"] and kwargs["stream"] is True
        assert kwargs["headers"]["Authorization"] == "Bearer fixture-local"
        assert "X-Nora-Home" not in kwargs["headers"] and not session.trust_env
        assert sum(kwargs["timeout"]) < 5
        request = kwargs["json"]
        seen.append(request)
        params = request.get("params")
        if request["method"] == "Server.GetStatus":
            assert not params
            result = {"server": data}
        elif request["method"] == "Client.SetVolume":
            assert params["id"] == FIRST
            result = {"volume": params["volume"]}
        else:
            assert request["method"] == "Group.SetStream"
            result = {"stream_id": params["stream_id"]}
        if fault.get("failure") and (not fault.get("on_write") or params):
            raise fault["failure"]
        if params and fault.get("mismatch"):
            result = {"volume": {"percent": 4, "muted": True}, "stream_id": "Mac"}
        body = {"jsonrpc": "2.0", "id": request["id"], "result": result, **fault.get("override", {})}
        item.status_code = fault.get("status", 200)
        item.iter_content.return_value = [fault.get("bytes", json.dumps(body).encode())]
        return session.post.return_value

    session.post.side_effect = send
    app = Flask("audio-test")
    app.testing = True
    register_home(app, env, audio_factory=lambda c, r: Snapcast(c, r, session_factory=fake))
    api = app.test_client()
    return SimpleNamespace(api=api, env=env, data=data, seen=seen, fault=fault, rooms=rooms,
                           get=lambda: api.get("/home/audio", headers=HEADERS),
                           post=lambda body: api.post("/home/audio", headers=HEADERS, json=body))


def test_audio_only_without_ha(audio):
    result = audio.api.get("/home/devices", headers=HEADERS)
    assert result.json["snapcast"] and result.json["devices"] == []
    assert not audio.seen
    response = audio.get()
    assert response.status_code == 200 and response.headers["Cache-Control"] == "no-store"
    assert len(audio.seen) == 1
    assert response.json["streams"] == ["Radio", "Mac"]
    items = {s["id"]: s for s in response.json["speakers"]}
    assert set(items) == {FIRST, "kitchen", "missing"}
    main = items[FIRST]
    assert main["online"] and main["writable"] and main["canSwitch"]
    assert main["room"] == "lounge" and main["roomName"] == "Зал"
    assert main["groupName"] == "Квартира" and main["stream"] == "Mac"
    assert (main["percent"], main["muted"]) == (46, True)
    assert (main["title"], main["artist"]) == ("Между огнями", "Нора, Утро")
    assert not items["missing"]["online"] and not items["kitchen"]["writable"]
    assert not any(word in response.text for word in ("not_public", "private_", "secret", "private-source", "other-room"))
    audio.data["streams"][0]["status"] = "idle"
    now = audio.get().json["speakers"]
    assert all(not x.get("title") for x in now)


def test_audio_auth_and_opt_in(audio):
    assert audio.api.get("/home/audio").status_code == 401
    assert audio.api.post("/home/audio", headers=dict(HEADERS, Origin="null"), json=SWITCH).status_code == 403
    del audio.env["NORA_SNAPCAST_URL"]
    assert audio.get().json == {"error": "audio_disabled"}
    assert not audio.seen


@pytest.mark.parametrize("bad", ["http://lan:1780", "https://u@server", "file:///tmp/x", "http://127.0.0.1:0",
                                 "http://[", "https://site?access", "https://site/admin", "https://site#path"])
def test_endpoint(bad):
    with pytest.raises(HomeError):
        AudioSettings.load({"NORA_SNAPCAST_URL": bad})
    good = AudioSettings.load({"NORA_SNAPCAST_URL": "https://nora.local/jsonrpc", "NORA_SNAPCAST_TOKEN": "hidden"})
    assert good.endpoint == "https://nora.local/jsonrpc" and "hidden" not in repr(good)


@pytest.mark.parametrize("body", [None, [], {"id": FIRST}, {"id": "other-room", "percent": 0},
                                  {"id": FIRST, "percent": True}, {"id": FIRST, "percent": -1},
                                  {"id": FIRST, "percent": 101}, {"id": FIRST, "percent": 30.5},
                                  {"id": FIRST, "muted": 1}, {"id": FIRST, "muted": "false"},
                                  {"id": FIRST, "percent": 5, "muted": True}, dict(SWITCH, members=[FIRST, FIRST]),
                                  dict(SWITCH, stream="private-source"), dict(SWITCH, rpc="Server.DeleteClient")])
def test_bad_commands_are_local(audio, body):
    assert audio.post(body).status_code in (400, 404)
    assert not audio.seen


@pytest.mark.parametrize("control", [{"NORA_HOME_WRITE": "0"}, {"NORA_HOME_TIER": "4"}])
def test_read_only(audio, control):
    audio.env.update(control)
    assert audio.post({"id": FIRST, "muted": False}).status_code == 403
    assert not audio.seen
    assert all(not s["writable"] and not s["canSwitch"] for s in audio.get().json["speakers"])


@pytest.mark.parametrize("command,volume", [({"percent": 0}, {"muted": True, "percent": 0}),
                                             ({"percent": 100}, {"muted": True, "percent": 100}),
                                             ({"muted": False}, {"muted": False, "percent": 46})])
def test_volume(audio, command, volume):
    assert audio.post({"id": FIRST, **command}).json == {"accepted": True, "id": FIRST}
    assert [v["method"] for v in audio.seen] == ["Server.GetStatus", "Client.SetVolume"]
    assert audio.seen[1]["params"] == {"id": FIRST, "volume": volume}


def test_stream_membership(audio):
    assert audio.post(SWITCH).json == {"accepted": True, "id": FIRST}
    assert audio.seen[-1]["method"] == "Group.SetStream"
    assert audio.seen[-1]["params"] == {"id": "group-1", "stream_id": "Radio"}
    assert audio.post(dict(SWITCH, members=[FIRST])).status_code == 409
    audio.data["groups"][0]["clients"].append(client("guest"))
    assert audio.post(SWITCH).json == {"error": "audio_group_changed"}
    assert audio.post({"id": "kitchen", "percent": 55}).status_code == 409
    assert len([r for r in audio.seen if r["method"] != "Server.GetStatus"]) == 1


@pytest.mark.parametrize("fault", [{"override": {"id": "wrong"}}, {"override": {"error": {"message": "secret"}}},
                                   {"status": 301}, {"status": 401}, {"bytes": b"not-json"},
                                   {"bytes": b" " * (2 * 1024 * 1024 + 1)}, {"failure": requests.Timeout()},
                                   {"failure": requests.ConnectionError()}])
def test_bad_reply(audio, fault):
    audio.fault.update(fault)
    response = audio.get()
    assert response.status_code in {502, 504} and "secret" not in response.text
    assert len(audio.seen) == 1


def test_repeated_id(audio):
    audio.data["groups"][1]["clients"].append(client(FIRST))
    assert audio.post(SWITCH).json == {"error": "audio_response"}
    assert len(audio.seen) == 1


def test_write_not_replayed(audio):
    audio.fault.update(failure=requests.Timeout(), on_write=True)
    assert audio.post(SWITCH).status_code == 504
    assert len(audio.seen) == 2
    audio.fault.clear()
    audio.fault["mismatch"] = True
    assert audio.post({"id": FIRST, "percent": 10}).json == {"error": "audio_unconfirmed"}
    assert audio.post(SWITCH).json == {"error": "audio_unconfirmed"}
    assert len(audio.seen) == 6
