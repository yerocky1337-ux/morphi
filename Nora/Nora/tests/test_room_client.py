"""Both Pi entry points, without Paho, audio devices or a network."""
import importlib
import json
import sys
from types import ModuleType, SimpleNamespace
from unittest.mock import MagicMock, patch

import pytest

from client.nora_room import RoomSignal, broker_port


@pytest.fixture
def pi(monkeypatch, tmp_path):
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("NORA_PI_ID", "pi-a")
    monkeypatch.setenv("NORA_HOME_MQTT", "1")
    monkeypatch.setenv("NORA_HOME_VOICE", "1")
    monkeypatch.setenv("MQTT_BROKER", "127.0.0.1")
    for key in ("MQTT_USER", "MQTT_PASSWORD", "MQTT_TLS", "MQTT_PORT", "WAKE_WORD_MODEL"):
        monkeypatch.delenv(key, raising=False)
    mqtt = MagicMock()
    mqtt.is_connected.return_value = True
    mqtt.publish.return_value.rc = 0
    return mqtt


def test_pi_activation_and_last_will(pi):
    signal = RoomSignal(pi, "study")
    will = pi.will_set.call_args
    assert will.args[0] == "nora/room/study/online"
    assert will.kwargs == {"retain": True, "qos": 1}
    assert json.loads(will.args[1])["online"] is False
    assert not signal.send(b"\x00\x00")
    signal.online()
    assert signal.listening()
    assert signal.send(b"\x00\x01")
    assert not signal.send(b"\x00\x01")
    signal.stop()
    signal.stop()
    calls = pi.publish.call_args_list
    assert [call.args[0] for call in calls] == [
        "nora/room/study/online", "nora/room/study/listening",
        "nora/room/study/voice", "nora/room/study/online",
    ]
    assert [call.kwargs["retain"] for call in calls] == [True, False, False, True]
    online, heard, voice, offline = [json.loads(call.args[1]) for call in calls]
    assert online["online"] and not offline["online"]
    assert heard["pi"] == voice["pi"] == "pi-a"
    assert heard["capture"] == voice["capture"] and len(voice["capture"]) == 24
    assert voice["audio"] == "0001"
    assert not signal.listening()


def test_pi_transport_guards_and_disconnected_activation(pi, monkeypatch):
    with pytest.raises(ValueError):
        RoomSignal(pi, "room/invalid")
    monkeypatch.setenv("NORA_HOME_MQTT", "0")
    with pytest.raises(ValueError):
        RoomSignal(pi, "study")
    monkeypatch.setenv("NORA_HOME_MQTT", "1")
    monkeypatch.setenv("MQTT_BROKER", "broker.example")
    with pytest.raises(ValueError):
        RoomSignal(pi, "study")
    monkeypatch.setenv("MQTT_TLS", "1")
    assert broker_port() == 8883
    signal = RoomSignal(pi, "study")
    pi.tls_set_context.assert_called_once()
    pi.is_connected.return_value = False
    assert not signal.listening()
    pi.publish.assert_not_called()
    pi.is_connected.return_value = True
    pi.publish.return_value.rc = 4
    assert not signal.listening()
    assert not signal.send(b"\x00\x01")


@pytest.fixture
def clients(pi):
    paho = ModuleType("paho")
    paho.mqtt = ModuleType("paho.mqtt")
    paho.mqtt.client = MagicMock()
    paho.mqtt.client.Client.return_value = pi
    stubs = {"paho": paho, "paho.mqtt": paho.mqtt, "paho.mqtt.client": paho.mqtt.client,
             "pyaudio": MagicMock()}
    with patch.dict(sys.modules, stubs):
        names = ("client.nora_client", "client.nora_listener")
        for name in names:
            sys.modules.pop(name, None)
        yield tuple(importlib.import_module(name) for name in names)


def test_hands_free_room_mode_requires_explicit_model(clients, pi):
    _, listener = clients
    with pytest.raises(RuntimeError, match="WAKE_WORD_MODEL"):
        listener.Listener("study")
    pi.connect.assert_not_called()


@pytest.mark.parametrize("kind", ["console", "listener"])
@pytest.mark.parametrize("mode", ["voice", "presence", "legacy", "publication_failed"])
def test_clients_never_send_room_audio_to_legacy_channel(pi, clients, kind, mode, monkeypatch):
    console, listener = clients
    if mode in {"presence", "legacy"}:
        monkeypatch.setenv("NORA_HOME_VOICE", "0")
    if mode == "legacy":
        monkeypatch.setenv("NORA_HOME_MQTT", "0")
    if mode == "publication_failed":
        pi.publish.return_value.rc = 4
    monkeypatch.setattr(listener, "WakeWordEngine", MagicMock())
    monkeypatch.setattr(RoomSignal, "start", lambda self: None)
    if kind == "console":
        client = console.NoraClient("study")
        recording = client.audio_capture.record = MagicMock(return_value=b"\x01\x02")
        activate = client._handle_wake_word
    else:
        client = listener.Listener("study")
        stream = MagicMock()
        recording = stream.read
        recording.return_value = b"\x01\x02"

        def activate():
            client._on_wake_word(stream)

    pi.on_connect(pi, None, None, SimpleNamespace(is_failure=False), None)
    activate()
    topics = [call.args[0] for call in pi.publish.call_args_list]
    if mode == "legacy":
        assert topics.count("nora/command") == 1
        assert not any(topic.startswith("nora/room/") for topic in topics)
    else:
        expected = ["nora/room/study/online", "nora/room/study/listening"]
        if mode == "voice":
            expected.append("nora/room/study/voice")
        assert topics == expected
    assert recording.called == (mode in {"legacy", "voice"})
