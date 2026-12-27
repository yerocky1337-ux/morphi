"""Static room assignments for the desktop, independent of HA entity names."""
from __future__ import annotations

import json
import re
from pathlib import Path

from home.nora_ha import LIGHT, HomeError

ONLINE_SECONDS = 65
LISTEN_SECONDS = 15


def unique_fields(pairs):
    """A repeated room or field must not silently replace its first assignment."""
    data = dict(pairs)
    if len(data) != len(pairs):
        raise ValueError("Duplicate field")
    return data


def read_rooms(env):
    source = Path(env.get("NORA_ROOMS_PATH", "data/rooms.json"))
    try:
        if not source.exists():
            return {}
        with source.open("rb") as stream:
            content = stream.read(65537)
        if len(content) > 65536:
            raise ValueError
        data = json.loads(content, object_pairs_hook=unique_fields)
        if not isinstance(data, dict) or len(data) > 64:
            raise ValueError
        assigned = set()
        clients = set()
        names = set()
        for key, room in data.items():
            if not re.fullmatch(r"[a-z0-9_-]{1,48}", key) or not isinstance(room, dict):
                raise ValueError
            name, devices = room.get("name"), room.get("devices")
            if not isinstance(name, str) or not name or name.strip() != name or len(name) > 64 or not name.isprintable():
                raise ValueError
            if not isinstance(devices, list) or len(devices) > 128:
                raise ValueError
            if name.casefold() in names:
                raise ValueError
            names.add(name.casefold())
            for attr in ("pi", "speaker"):
                if attr in room:
                    value = room[attr]
                    pattern = r"[a-zA-Z0-9._:-]+(?:#[1-9][0-9]{0,3})?" if attr == "speaker" else r"[a-zA-Z0-9._:-]+"
                    if not isinstance(value, str) or len(value) > 96 or not re.fullmatch(pattern, value):
                        raise ValueError
                    if (attr, value) in clients:
                        raise ValueError
                    clients.add((attr, value))
            if "voice_light" in room and room["voice_light"] not in devices:
                raise ValueError
            for device in devices:
                if not isinstance(device, str) or not LIGHT.fullmatch(device) or device in assigned:
                    raise ValueError
                assigned.add(device)
        return data
    except (ValueError, RecursionError, OSError) as exc:
        raise HomeError("rooms_configuration", 503) from exc


def assign_rooms(devices, rooms):
    names = {device: room["name"] for room in rooms.values() for device in room["devices"]}
    for device in devices:
        device["room"] = names.get(device["id"])
    return devices


def room_status(rooms, signals, now):
    result = []
    for key, room in rooms.items():
        pi = room.get("pi")
        last, heard = signals.get((key, pi), (0, 0))
        online = bool(pi and last and -5 <= now - last < ONLINE_SECONDS)
        result.append({"id": key, "name": room["name"], "pi": pi, "speaker": room.get("speaker"),
                       "online": online,
                       "listening": bool(online and heard and -5 <= now - heard < LISTEN_SECONDS)})
    return result


def pcm_wave(raw):
    import io
    import wave

    if not raw or len(raw) > 320000 or len(raw) % 2:
        raise HomeError("invalid_audio")
    data = io.BytesIO()
    with wave.open(data, "wb") as stream:
        stream.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        stream.writeframes(raw)
    return data.getvalue()


def room_light(room, settings):
    # Never silently choose the first of several lights, or substitute another room.
    light = room.get("voice_light")
    if light is None and len(room["devices"]) == 1:
        light = room["devices"][0]
    if light not in room["devices"] or light not in settings.lights:
        raise HomeError("no_room_light")
    return light


def voice_light(text, room, settings):
    if not isinstance(text, str) or len(text) > 128:
        raise HomeError("unknown_phrase")
    phrase = " ".join(text.casefold().strip().rstrip(".!").split())
    match = re.fullmatch(r"(?:нора,? )?(включи|выключи|погаси) (?:свет|лампу|освещение)", phrase)
    if not match:
        raise HomeError("unknown_phrase")
    return {"id": room_light(room, settings), "action": "turn_on" if match.group(1) == "включи" else "turn_off"}
