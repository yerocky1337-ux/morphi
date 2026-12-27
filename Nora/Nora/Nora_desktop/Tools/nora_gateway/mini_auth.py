"""Validate Telegram Mini App initData on the server."""
import hashlib
import hmac
import json
import re
import time
from urllib.parse import parse_qsl


def user_id(header, token, now=None):
    if not isinstance(header, str) or not header.startswith("tma "):
        return None
    raw = header[4:]
    if len(raw.encode("utf-8")) > 16384:
        return None
    try:
        pairs = parse_qsl(raw, keep_blank_values=True, strict_parsing=True, max_num_fields=100, errors="strict")
        data = dict(pairs)
        if len(data) != len(pairs):
            return None
        digest = data.pop("hash")
        if not re.fullmatch(r"[a-fA-F0-9]{64}", digest):
            return None
        check = "\n".join(key + "=" + data[key] for key in sorted(data))
        secret = hmac.new(b"WebAppData", token.encode("utf-8"), hashlib.sha256).digest()
        expected = hmac.new(secret, check.encode("utf-8"), hashlib.sha256).hexdigest()
        if not hmac.compare_digest(expected, digest.lower()):
            return None
        date = int(data["auth_date"])
        age = (time.time() if now is None else now) - date
        if not -10 <= age <= 300:
            return None
        user = json.loads(data["user"])
        return user["id"] if isinstance(user, dict) and type(user.get("id")) is int and 0 < user["id"] < 2**63 else None
    except (ValueError, KeyError, TypeError, UnicodeError, json.JSONDecodeError):
        return None


def verify(header, token, owner, now=None):
    identity = user_id(header, token, now)
    return identity is not None and identity == owner
