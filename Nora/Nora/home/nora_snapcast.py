"""Translate the small room-audio API to Snapserver JSON-RPC v2."""
from __future__ import annotations

import json
import secrets
from dataclasses import dataclass, field
from urllib.parse import urlsplit

import requests

from home.nora_ha import LOCAL, HomeError
from home.nora_rooms import unique_fields
from system.nora_access import AccessControl


def _text(value, limit=120):
    if not isinstance(value, str) or not value.strip() or not value.isprintable():
        return None
    return value.strip()[:limit]


def _identifier(value):
    return isinstance(value, str) and value == _text(value) and "://" not in value


@dataclass(frozen=True)
class AudioSettings:
    endpoint: str
    token: str = field(repr=False)
    tier: int
    write: bool
    streams: tuple[str, ...]

    @classmethod
    def load(cls, env):
        raw = env.get("NORA_SNAPCAST_URL", "").strip().rstrip("/")
        if not raw:
            raise HomeError("audio_disabled", 503)
        try:
            url = urlsplit(raw)
            valid = (url.hostname and url.port != 0 and url.path in ("", "/jsonrpc")
                     and not url.query and not url.fragment and url.username is None
                     and "\\" not in raw and not any(ch.isspace() for ch in raw)
                     and (url.scheme == "https" or (url.scheme == "http" and url.hostname in LOCAL)))
        except ValueError:
            valid = False
        tier = env.get("NORA_HOME_TIER", "4")
        token = env.get("NORA_SNAPCAST_TOKEN", "")
        streams = tuple(dict.fromkeys(i.strip() for i in env.get("NORA_SNAPCAST_STREAMS", "").split(",") if i.strip()))
        if not (valid and tier in {"0", "1", "2", "3", "4"} and len(streams) <= 64
                and all(_identifier(i) for i in streams) and len(token) <= 1024
                and all(33 <= ord(ch) <= 126 for ch in token)):
            raise HomeError("audio_configuration", 503)
        return cls(raw if url.path else raw + "/jsonrpc", token, int(tier),
                   env.get("NORA_HOME_WRITE") == "1", streams)


def _track(item):
    properties = item.get("properties")
    tags = properties.get("metadata") if isinstance(properties, dict) else None
    if not isinstance(tags, dict):
        tags = item.get("metadata")
    if not isinstance(tags, dict) or item.get("status") != "playing":
        return None, None
    artist = tags.get("artist")
    if isinstance(artist, list):
        artist = ", ".join(filter(None, (_text(a) for a in artist[:5])))
    return _text(tags.get("title")), _text(artist)


def _volume(value):
    if not isinstance(value, dict) or type(value.get("muted")) is not bool:
        raise HomeError("audio_response", 502)
    percent = value.get("percent")
    if type(percent) is not int or not 0 <= percent <= 100:
        raise HomeError("audio_response", 502)
    return {"muted": value["muted"], "percent": percent}


class Snapcast:
    def __init__(self, settings, rooms, session_factory=requests.Session, access=None):
        self.config = settings
        self.rooms = {info["speaker"]: (key, info["name"]) for key, info in rooms.items() if info.get("speaker")}
        self.session = session_factory
        self.access = access or AccessControl()

    def can_write(self):
        return self.config.write and self.access.can("media_music", self.config.tier)

    def _rpc(self, method, params=None):
        message = {"jsonrpc": "2.0", "method": method, "id": secrets.token_hex(8)}
        if params:
            message["params"] = params
        headers = {"Accept": "application/json"}
        if self.config.token:
            headers["Authorization"] = "Bearer " + self.config.token
        try:
            with self.session() as http:
                http.trust_env = False
                with http.post(self.config.endpoint, json=message, headers=headers, stream=True,
                               timeout=(1.5, 2.5), allow_redirects=False) as response:
                    if response.status_code in {401, 403}:
                        raise HomeError("audio_credentials", 502)
                    if response.status_code != 200:
                        raise HomeError("audio_response", 502)
                    buf = bytearray()
                    for block in response.iter_content(32768):
                        if len(buf) + len(block) > 2 * 1024 * 1024:
                            raise HomeError("audio_response", 502)
                        buf.extend(block)
            data = json.loads(buf, object_pairs_hook=unique_fields)
        except requests.Timeout as exc:
            raise HomeError("audio_timeout", 504) from exc
        except requests.RequestException as exc:
            raise HomeError("audio_offline", 502) from exc
        except (ValueError, RecursionError) as exc:
            raise HomeError("audio_response", 502) from exc
        if not (isinstance(data, dict) and data.get("jsonrpc") == "2.0"
                and data.get("id") == message["id"] and "error" not in data and isinstance(data.get("result"), dict)):
            raise HomeError("audio_response", 502)
        return data["result"]

    def snapshot(self):
        if not self.rooms:
            return {"speakers": [], "streams": []}
        server = self._rpc("Server.GetStatus").get("server")
        if not (isinstance(server, dict) and isinstance(server.get("streams"), list)
                and isinstance(server.get("groups"), list)):
            raise HomeError("audio_response", 502)
        streams = {}
        for item in server["streams"]:
            if not isinstance(item, dict) or not _identifier(item.get("id")) or item["id"] in streams:
                raise HomeError("audio_response", 502)
            streams[item["id"]] = item
        allowed = [key for key in self.config.streams if key in streams]
        found, group_ids, seen = {}, set(), set()
        writable = self.can_write()
        for group in server["groups"]:
            if not (isinstance(group, dict) and _identifier(group.get("id")) and group["id"] not in group_ids
                    and isinstance(group.get("clients"), list) and type(group.get("muted", False)) is bool):
                raise HomeError("audio_response", 502)
            group_ids.add(group["id"])
            ids = set()
            for item in group["clients"]:
                if not isinstance(item, dict) or not _identifier(item.get("id")) or item["id"] in seen:
                    raise HomeError("audio_response", 502)
                seen.add(item["id"])
                ids.add(item["id"])
            if not ids.intersection(self.rooms):
                continue
            stream_id = group.get("stream_id")
            if stream_id and not _identifier(stream_id):
                raise HomeError("audio_response", 502)
            stream = streams.get(stream_id or "", {})
            state = stream.get("status")
            title, artist = _track(stream)
            for item in group["clients"]:
                key = item["id"]
                if key not in self.rooms:
                    continue
                conf = item.get("config")
                if not isinstance(conf, dict) or type(item.get("connected")) is not bool:
                    raise HomeError("audio_response", 502)
                room, name = self.rooms[key]
                live = item["connected"]
                found[key] = dict(
                    id=key, room=room, roomName=name, name=_text(conf.get("name"), 80) or name,
                    online=live, writable=live and writable, group=group["id"],
                    groupName=_text(group.get("name"), 80), groupMuted=group.get("muted", False),
                    stream=stream_id or None, title=title if live else None, artist=artist if live else None,
                    status=state if live and state in ("idle", "playing", "disabled") else "unknown",
                    canSwitch=bool(allowed) and live and writable and ids.issubset(self.rooms),
                    **_volume(conf.get("volume")),
                )
        result = []
        for key, (room, name) in self.rooms.items():
            result.append(found.get(key) or dict(id=key, room=room, roomName=name, name=name, online=False,
                                                 status="unknown", writable=False, groupMuted=False,
                                                 muted=False, percent=0, canSwitch=False))
        return {"speakers": result, "streams": allowed}

    def change(self, body):
        if not self.can_write():
            raise HomeError("home_read_only", 403)
        if not isinstance(body, dict) or not isinstance(body.get("id"), str):
            raise HomeError("invalid_audio")
        key = body["id"]
        if key not in self.rooms:
            raise HomeError("unknown_speaker", 404)
        if set(body) == {"id", "percent"}:
            if type(body["percent"]) is not int or not 0 <= body["percent"] <= 100:
                raise HomeError("invalid_audio")
        elif set(body) == {"id", "muted"}:
            if type(body["muted"]) is not bool:
                raise HomeError("invalid_audio")
        elif set(body) == {"id", "group", "members", "stream"}:
            members = body["members"]
            if not (_identifier(body["group"]) and body["stream"] in self.config.streams
                    and isinstance(members, list) and 1 <= len(members) <= 64
                    and all(isinstance(m, str) and m in self.rooms for m in members)
                    and len(set(members)) == len(members) and key in members):
                raise HomeError("invalid_audio")
        else:
            raise HomeError("invalid_audio")

        # Read before writing so a stale slider never restores an old mute state
        # and a changed group cannot silently target an additional room.
        current = self.snapshot()
        speaker = next(s for s in current["speakers"] if s["id"] == key)
        if not speaker["online"]:
            raise HomeError("speaker_offline", 409)
        if "stream" in body:
            peers = {s["id"] for s in current["speakers"] if s.get("group") == body["group"]}
            if not (speaker["canSwitch"] and body["group"] == speaker["group"]
                    and peers == set(body["members"]) and body["stream"] in current["streams"]):
                raise HomeError("audio_group_changed", 409)
            result = self._rpc("Group.SetStream", {"id": body["group"], "stream_id": body["stream"]})
            if result.get("stream_id") != body["stream"]:
                raise HomeError("audio_unconfirmed", 502)
        else:
            volume = {k: body.get(k, speaker[k]) for k in ("percent", "muted")}
            result = self._rpc("Client.SetVolume", {"id": key, "volume": volume})
            if _volume(result.get("volume")) != volume:
                raise HomeError("audio_unconfirmed", 502)
        return {"id": key, "accepted": True}
