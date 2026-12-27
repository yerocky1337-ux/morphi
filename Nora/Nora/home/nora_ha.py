"""Small Home Assistant boundary. Only explicitly configured lights are visible."""
from __future__ import annotations

import json
import os
import re
from dataclasses import dataclass, field
from urllib.parse import urlsplit

import requests

from system.nora_access import AccessControl

LIGHT = re.compile(r"light\.[a-z0-9_]{1,100}")
LOCAL = {"localhost", "127.0.0.1", "::1"}


class HomeError(Exception):
    def __init__(self, code: str, status: int = 400):
        super().__init__(code)
        self.code, self.status = code, status


@dataclass(frozen=True)
class Settings:
    url: str
    token: str = field(repr=False)
    lights: frozenset[str]
    tier: int = 4
    write: bool = False

    @classmethod
    def load(cls, env=None) -> Settings:
        env = os.environ if env is None else env
        url = env.get("NORA_HA_URL", "").strip().rstrip("/")
        token = env.get("NORA_HA_TOKEN", "").strip()
        lights = frozenset(x.strip() for x in env.get("NORA_HOME_LIGHTS", "").split(",") if x.strip())
        tier = env.get("NORA_HOME_TIER", "4")
        try:
            parts = urlsplit(url)
            valid = (parts.hostname and parts.port != 0 and not parts.path
                     and not parts.query and not parts.fragment and parts.username is None
                     and (parts.scheme == "https" or parts.scheme == "http" and parts.hostname in LOCAL))
        except ValueError:
            valid = False
        if not (valid and token and token.isascii() and token.isprintable()
                and tier in {"0", "1", "2", "3", "4"} and 0 < len(lights) <= 128
                and all(LIGHT.fullmatch(key) for key in lights)):
            raise HomeError("home_configuration", 503)
        return cls(url, token, lights, int(tier), env.get("NORA_HOME_WRITE") == "1")


class HomeAssistant:
    def __init__(self, settings: Settings, session_factory=requests.Session, access=None):
        self.config = settings
        self.session = session_factory
        self.access = access or AccessControl()

    def _api(self, path: str, payload=None):
        try:
            with self.session() as http:
                http.trust_env = False
                headers = {"Authorization": "Bearer " + self.config.token, "Accept": "application/json"}
                with http.request("GET" if payload is None else "POST", self.config.url + "/api/" + path,
                                  headers=headers, json=payload, timeout=(2, 4), stream=True,
                                  allow_redirects=False) as response:
                    if response.status_code in {401, 403}:
                        raise HomeError("ha_credentials", 502)
                    if response.status_code == 404:
                        raise HomeError("ha_not_found", 404)
                    if response.status_code != 200:
                        raise HomeError("ha_response", 502)
                    buf = bytearray()
                    for chunk in response.iter_content(65536):
                        if len(buf) + len(chunk) > 8 * 1024 * 1024:
                            raise HomeError("ha_limit", 502)
                        buf.extend(chunk)
                    return json.loads(buf)
        except requests.Timeout as exc:
            raise HomeError("ha_timeout", 504) from exc
        except requests.RequestException as exc:
            raise HomeError("ha_offline", 502) from exc
        except (ValueError, RecursionError) as exc:
            raise HomeError("ha_response", 502) from exc

    def _check(self, entity):
        if not isinstance(entity, str) or entity not in self.config.lights:
            raise HomeError("unknown_light", 404)

    def can_write(self):
        return self.config.write and self.access.can("smart_home_light", self.config.tier)

    def _device(self, value):
        if not isinstance(value, dict) or not isinstance(value.get("attributes"), dict):
            raise HomeError("ha_response", 502)
        entity = value.get("entity_id")
        self._check(entity)
        attr = value["attributes"]
        name = attr.get("friendly_name")
        level = attr.get("brightness")
        modes = attr.get("supported_color_modes")
        state = value.get("state")
        dimmer = isinstance(modes, list) and any(x in ("brightness", "color_temp", "hs", "rgb", "rgbw",
                                                        "rgbww", "xy", "white") for x in modes)
        return {
            "id": entity, "name": name[:90] if isinstance(name, str) and name.strip() else entity,
            "state": state if state in ("on", "off", "unavailable") else "unknown",
            "brightness": level if type(level) is int and 0 <= level <= 255 else None,
            "dimmable": dimmer or type(level) is int,
            "writable": self.can_write(),
        }

    def devices(self):
        values = self._api("states")
        if not isinstance(values, list):
            raise HomeError("ha_response", 502)
        found = {}
        for item in values:
            if isinstance(item, dict) and isinstance(item.get("entity_id"), str):
                key = item["entity_id"]
                if key in self.config.lights:
                    found[key] = self._device(item)
        return [found.get(key) or self._device({"entity_id": key, "attributes": {}, "state": "unavailable"})
                for key in sorted(self.config.lights)]

    def state(self, entity):
        self._check(entity)
        result = self._device(self._api("states/" + entity))
        if result["id"] != entity:
            raise HomeError("ha_response", 502)
        return result

    def validate(self, body):
        if not self.can_write():
            raise HomeError("home_read_only", 403)
        if not isinstance(body, dict) or set(body) - {"id", "action", "brightness"}:
            raise HomeError("invalid_action")
        self._check(body.get("id"))
        if body.get("action") not in ("turn_on", "turn_off"):
            raise HomeError("invalid_action")
        if "brightness" in body and (body["action"] != "turn_on" or type(body["brightness"]) is not int
                                     or not 1 <= body["brightness"] <= 255):
            raise HomeError("invalid_brightness")

    def action(self, body):
        self.validate(body)
        data = {"entity_id": body["id"]}
        if "brightness" in body:
            data["brightness"] = body["brightness"]
        # A service call may return an empty array before the device reports its state.
        # Never retry writes and never infer physical success from the acknowledgement.
        if not isinstance(self._api("services/light/" + body["action"], data), list):
            raise HomeError("ha_response", 502)
        return {"accepted": True, "id": body["id"]}
