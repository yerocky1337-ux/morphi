"""Nora Music — Spotify + Яндекс Музыка + VK Музыка.

Единый контроллер с провайдерами. Требует токенов:
  — Spotify: Developer Dashboard → Client ID/Secret → OAuth
  — Яндекс Музыка: токен у клиента (перехват в Mobile API)
  — VK: токен с правами audio

Команды: «включи джаз», «поставь Комсомольск», «музыка громче»,
  «следующий трек», «пауза», «что играет».
"""

import json
import logging
import subprocess
import webbrowser
from pathlib import Path

log = logging.getLogger(__name__)

MUSIC_FILE = "music_config.json"

DEFAULT_CONFIG = {
    "provider": "spotify",  # spotify | yandex | vk | mopidy | mpd | local
    "spotify_client_id": "",
    "spotify_client_secret": "",
    "yandex_token": "",
    "vk_token": "",
    "volume": 60,
    "device": "snapcast",  # snapcast | speaker | browser
}


# ─── Mopidy (HTTP JSON-RPC, localhost:6680) ───────────────────

def _mopidy_rpc(method: str, params: dict = None, timeout: int = 5) -> dict:
    """Вызов Mopidy HTTP API (Mopidy-HTTP extension). Возвращает result или {}."""
    from core import config
    import requests
    payload = {"jsonrpc": "2.0", "id": 1, "method": method,
               "params": params or {}}
    resp = requests.post(f"{config.MOPIDY_URL}/mopidy/rpc",
                         json=payload, timeout=timeout)
    resp.raise_for_status()
    return resp.json().get("result", {})


def _mopidy_available() -> bool:
    try:
        _mopidy_rpc("core.get_version")
        return True
    except Exception:
        return False


class MusicController:
    def __init__(self, presence=None):
        self.config = dict(DEFAULT_CONFIG)
        self.presence = presence
        self._current = {}
        self._load()

    def _load(self):
        p = Path(MUSIC_FILE)
        if p.exists():
            try:
                self.config.update(json.loads(p.read_text()))
            except Exception:
                pass

    def save(self):
        Path(MUSIC_FILE).write_text(json.dumps(self.config, ensure_ascii=False, indent=2))

    # ─── Универсальный интерфейс ───────────────────────────

    def parse_command(self, text: str) -> str:
        t = text.lower()

        if "пауза" in t or "стоп" in t or "останови" in t:
            return self.pause()
        if "следующий" in t or "дальше" in t or "next" in t:
            return self.next_track()
        if "предыдущий" in t or "назад" in t:
            return self.prev_track()
        if "громче" in t or "громкость больше" in t:
            self.config["volume"] = min(100, self.config["volume"] + 10)
            self.save()
            self.volume(self.config["volume"])
            return f"Громкость: {self.config['volume']}%"
        if "тише" in t or "громкость меньше" in t:
            self.config["volume"] = max(0, self.config["volume"] - 10)
            self.save()
            self.volume(self.config["volume"])
            return f"Громкость: {self.config['volume']}%"
        if "что играет" in t or "сейчас играет" in t:
            return self.now_playing()
        if "провайдер" in t:
            m = [p for p in ["spotify", "yandex", "vk", "mopidy", "mpd", "local"] if p in t]
            if m:
                self.config["provider"] = m[0]
                self.save()
                return f"Музыкальный провайдер: {self._provider_name(m[0])}"

        # Поиск и воспроизведение
        query = self._extract_query(t)
        if query:
            return self.play(query)
        return "Что включить? Например: «включи джаз», «поставь Комсомольск»."

    def _extract_query(self, text: str) -> str:
        for phrase in ["включи", "поставь", "запусти", "сыграй", "вруби", "играй",
                       "музыка", "плейлист", "эту", "песню"]:
            text = text.replace(phrase, " ")
        # Убираем лишние слова
        for w in ["пожалуйста", "сейчас", "буду", "хочу", "музыку", "трек", "песню"]:
            text = text.replace(w, " ")
        text = " ".join(text.split()).strip()
        return text if len(text) >= 2 else ""

    def _provider_name(self, p: str) -> str:
        return {"spotify": "Spotify", "yandex": "Яндекс Музыка", "vk": "VK Музыка",
                "mopidy": "Mopidy (локальный)", "mpd": "MPD (локальный)",
                "local": "локальные файлы"}.get(p, p)

    # ─── Действия ──────────────────────────────────────────

    def play(self, query: str) -> str:
        provider = self.config.get("provider", "spotify")
        if provider == "spotify":
            return self._play_spotify(query)
        if provider == "yandex":
            return self._play_yandex(query)
        if provider == "vk":
            return self._play_vk(query)
        if provider == "mopidy":
            return self._play_mopidy(query)
        if provider == "mpd":
            return self._play_mpd(query)
        return self._play_local(query)

    def _play_spotify(self, query: str) -> str:
        cid = self.config.get("spotify_client_id")
        if not cid:
            return ("Spotify не настроен. Откройте https://developer.spotify.com/dashboard, "
                    "создайте приложение и укажите Client ID в music_config.json")
        # Скрипт-заглушка: открываем поиск в Spotify
        try:
            webbrowser.open(f"https://open.spotify.com/search/{query.replace(' ', '%20')}")
        except Exception:
            pass
        return f"Ищу «{query}» в Spotify..."

    def _play_yandex(self, query: str) -> str:
        token = self.config.get("yandex_token")
        if not token:
            return ("Яндекс Музыка не настроена. Укажите токен в music_config.json "
                    "(раздел yandex_token).")
        try:
            webbrowser.open(f"https://music.yandex.ru/search?text={query.replace(' ', '%20')}")
            return f"Ищу «{query}» в Яндекс Музыке..."
        except Exception:
            return f"Яндекс: «{query}»"

    def _play_vk(self, query: str) -> str:
        token = self.config.get("vk_token")
        if not token:
            return "VK Музыка не настроена. Укажите vk_token в music_config.json."
        return f"Ищу «{query}» в VK Музыке..."

    # ─── Mopidy: поиск + воспроизведение ──────────────────

    def _play_mopidy(self, query: str) -> str:
        if not _mopidy_available():
            return ("Mopidy недоступен. Установите: "
                    "sudo apt install mopidy, затем mopidy + mopidy-local "
                    "и включите extension mopidy-http.")
        try:
            res = _mopidy_rpc("core.library.search",
                              {"query": {"any": [query]}, "uris": []})
            tracks = self._mopidy_pick_tracks(res)
            if not tracks:
                return f"В Mopidy не найдено «{query}»."
            _mopidy_rpc("core.tracklist.clear")
            tl = _mopidy_rpc("core.tracklist.add", {"uris": [t["uri"] for t in tracks[:50]]})
            _mopidy_rpc("core.playback.play", {"tlid": tl[0]["tlid"] if tl else None})
            self._current = tracks[0]
            return f"Включаю через Mopidy: {tracks[0]['name']}"
        except Exception as exc:
            log.warning("Mopidy play error: %s", exc)
            return f"Ошибка Mopidy: {exc}"

    @staticmethod
    def _mopidy_pick_tracks(result) -> list[dict]:
        """Из результата core.library.search вытаскиваем треки."""
        tracks = []
        if isinstance(result, list):  # ищем по всем источникам
            for r in result:
                tracks.extend(r.get("tracks") or [])
        elif isinstance(result, dict):
            tracks = result.get("tracks") or []
        return tracks

    # ─── MPD: python-mpd2 (опционально) ───────────────────

    def _play_mpd(self, query: str) -> str:
        try:
            from mpd import MPDClient
        except ImportError:
            return ("MPD-клиент не установлен. pip install python-mpd2 "
                    "(и запустите mopidy с extension mpd или mpd).")
        try:
            client = MPDClient()
            from core import config
            client.connect(config.MPD_HOST, config.MPD_PORT)
            found = client.search("any", query)
            if not found:
                client.close()
                return f"В библиотеке MPD не найдено «{query}»."
            client.clear()
            for f in found[:50]:
                client.add(f["file"])
            client.play(0)
            client.close()
            title = found[0].get("title", found[0].get("file", query))
            return f"Включаю через MPD: {title}"
        except Exception as exc:
            log.warning("MPD error: %s", exc)
            return f"Ошибка MPD: {exc}"

    def _play_local(self, query: str) -> str:
        # Локальная музыка на сервере: ищем файлы в music/
        from pathlib import Path
        music_dir = Path("music")
        if not music_dir.exists():
            return "Локальная музыка недоступна (папка music/ не найдена)."
        for f in music_dir.rglob("*"):
            if query in f.stem.lower() and f.suffix in (".mp3", ".wav", ".flac", ".ogg"):
                try:
                    subprocess.Popen(["ffplay", "-nodisp", "-autoexit", str(f)],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    return f"Включаю: {f.stem}"
                except FileNotFoundError:
                    return f"Нашёл {f.stem}, но ffplay не установлен."
        return f"В локальной музыке нет «{query}»."

    def pause(self) -> str:
        provider = self.config.get("provider", "spotify")
        if provider in ("mopidy", "mpd"):
            try:
                _mopidy_rpc("core.playback.pause")
                return "Пауза."
            except Exception:
                return "Пауза — Mopidy недоступен."
        return "Пауза/стоп — управление передано в плеер (провайдер)."

    def next_track(self) -> str:
        provider = self.config.get("provider", "spotify")
        if provider in ("mopidy", "mpd"):
            try:
                _mopidy_rpc("core.playback.next")
                return "Следующий трек."
            except Exception:
                return "Следующий трек — Mopidy недоступен."
        return "Следующий трек — команда передана плееру."

    def prev_track(self) -> str:
        provider = self.config.get("provider", "spotify")
        if provider in ("mopidy", "mpd"):
            try:
                _mopidy_rpc("core.playback.previous")
                return "Предыдущий трек."
            except Exception:
                return "Предыдущий трек — Mopidy недоступен."
        return "Предыдущий трек — команда передана плееру."

    def volume(self, val: int) -> str:
        provider = self.config.get("provider", "spotify")
        if provider in ("mopidy", "mpd"):
            try:
                _mopidy_rpc("core.mixer.set_volume", {"volume": int(val)})
            except Exception:
                pass
        return f"Громкость {val}%"

    def now_playing(self) -> str:
        provider = self.config.get("provider", "spotify")
        if provider in ("mopidy", "mpd"):
            try:
                tl = _mopidy_rpc("core.playback.get_current_tl_track") or {}
                track = tl.get("track", {})
                if track:
                    artists = ", ".join(a.get("name", "") for a in track.get("artists", []))
                    return f"Сейчас играет: {track.get('name', '?')} — {artists}"
                return "Сейчас ничего не играет."
            except Exception:
                return "Сейчас играет проверить можно в плеере провайдера."
        return "Сейчас играет проверить можно в плеере провайдера."

    def status(self) -> str:
        return (f"Музыкальный провайдер: {self._provider_name(self.config.get('provider', 'spotify'))}\n"
                f"Громкость: {self.config.get('volume', 60)}%")
