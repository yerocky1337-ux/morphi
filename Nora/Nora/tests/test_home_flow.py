"""Integration with the mini_Nora entry point and real HTTP request serialization."""
from __future__ import annotations

import importlib
import json
from pathlib import Path
import shutil
import sys
from unittest.mock import patch

from flask import Flask, jsonify, request
import pytest
import requests


@pytest.fixture
def home_pair(tmp_path, monkeypatch):
    folder = Path(__file__).parent.parent / "mini_Nora"
    isolated = tmp_path / "mini_Nora"
    isolated.mkdir()
    for name in ("mini_nora.py", "home_routes.py", "nora_analytics.py", "nora_core.py"):
        shutil.copyfile(folder / name, isolated / name)
    # The standalone build is detected from the sibling package.
    (tmp_path / "home").mkdir()
    (tmp_path / "home/nora_ha.py").touch()
    monkeypatch.chdir(tmp_path)
    monkeypatch.syspath_prepend(str(isolated))
    monkeypatch.setenv("NORA_HA_URL", "http://127.0.0.1:8123")
    monkeypatch.setenv("NORA_HA_TOKEN", "mock-only")
    monkeypatch.setenv("NORA_HOME_TOKEN", "x" * 32)
    monkeypatch.setenv("NORA_HOME_LIGHTS", "light.test")
    monkeypatch.setenv("NORA_HOME_WRITE", "1")
    monkeypatch.setenv("NORA_HOME_TIER", "1")
    monkeypatch.delenv("NORA_HOME_MQTT", raising=False)
    stub = Flask("mock_ha")
    lamp = {"entity_id": "light.test", "state": "off",
            "attributes": {"friendly_name": "Лампа", "supported_color_modes": ["brightness"]}}
    events = []

    @stub.before_request
    def guard():
        assert request.headers.get("Authorization") == "Bearer mock-only"
        assert not request.headers.get("X-Nora-Home") and not request.headers.get("X-Nora-Token")

    @stub.get("/api/states")
    def devices():
        return jsonify([lamp])

    @stub.get("/api/states/light.test")
    def state():
        return jsonify(lamp)

    @stub.post("/api/services/light/<action>")
    def switch(action):
        assert request.json["entity_id"] == lamp["entity_id"]
        events.append(action)
        lamp["state"] = {"turn_on": "on", "turn_off": "off"}[action]
        lamp["attributes"]["brightness"] = request.json.get("brightness", 0)
        return jsonify([])

    def send(self, prepared, **kwargs):
        assert prepared.url.startswith("http://127.0.0.1:8123/api/")
        reply = stub.test_client().open(prepared.path_url, method=prepared.method,
                                        headers=dict(prepared.headers), data=prepared.body)
        result = requests.Response()
        result.status_code = reply.status_code
        result._content = reply.data
        result._content_consumed = True
        result.headers.update(reply.headers)
        return result

    monkeypatch.setattr(requests.adapters.HTTPAdapter, "send", send)
    with patch.dict(sys.modules):
        for name in ("mini_nora", "nora_analytics", "nora_core", "home_routes"):
            sys.modules.pop(name, None)
        entry = importlib.import_module("mini_nora")
        entry.app.testing = True
        entry.ACCESS_TOKEN = "private-mini"
        yield entry.app.test_client(), events


def test_real_entry_point(home_pair):
    api, events = home_pair
    headers = {"X-Nora-Token": "private-mini", "X-Nora-Home": "x" * 32}
    for key in headers:
        assert api.get("/home/devices", headers={key: headers[key]}).status_code == 401
    result = api.get("/home/devices", headers=headers)
    assert result.json["devices"][0]["state"] == "off"
    assert result.json["devices"][0]["dimmable"]
    for action, expected in (("turn_on", "on"), ("turn_off", "off")):
        body = {"action": action, "id": "light.test"}
        if expected == "on":
            body["brightness"] = 92
        ack = api.post("/home/action", data=json.dumps(body), headers=headers, content_type="application/json")
        assert ack.status_code == 200 and ack.json["accepted"]
        observed = api.get("/home/state?id=light.test", headers=headers).json["device"]
        assert observed["state"] == expected
        assert observed["brightness"] == (92 if expected == "on" else 0)
    assert events == ["turn_on", "turn_off"]
