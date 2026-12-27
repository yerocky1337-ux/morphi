"""Nora Speech — распознавание речи (STT) через GigaAM / Whisper + TTS.

TTS с кэшированием и graceful degradation:
  ElevenLabs → gTTS (онлайн) → pyttsx3/espeak (локально, оффлайн) → пусто
Одинаковые фразы («Да, сэр») не синтезируются повторно — берутся из кэша.
"""

import hashlib
import io
import logging
import tempfile
from pathlib import Path

from core import config

log = logging.getLogger(__name__)


class Speech:
    def __init__(self):
        self.stt_engine = None
        self.stt_name = None
        self.tts_engine = config.TTS_ENGINE
        self._cache_dir = Path(config.TTS_CACHE_DIR)
        if config.TTS_CACHE_ENABLED:
            self._cache_dir.mkdir(parents=True, exist_ok=True)
        self._load_stt()

    # ─── STT: GigaAM → Whisper → fallback ──────────────────────

    def _load_stt(self):
        # 1. GigaAM (Сбер, быстрее, точнее для русского)
        try:
            import gigaam
            self.stt_engine = gigaam.load_model("rnnt")
            self.stt_name = "gigaam"
            log.info("STT: GigaAM-RNNT загружен")
            return
        except (ImportError, Exception) as exc:
            log.debug("GigaAM не загружен: %s", exc)

        # 2. Whisper (OpenAI)
        try:
            import whisper
            self.stt_engine = whisper.load_model(config.STT_MODEL_SIZE,
                                                   device=config.STT_DEVICE)
            self.stt_name = "whisper"
            log.info("STT: Whisper (%s) загружен", config.STT_MODEL_SIZE)
            return
        except (ImportError, OSError) as exc:
            log.debug("Whisper не загружен: %s", exc)

        # 3. Нет STT
        log.warning("STT недоступен. Установите: pip install gigaam или pip install openai-whisper")

    def transcribe(self, audio_path: str | Path) -> str:
        if not self.stt_engine:
            return ""

        if self.stt_name == "gigaam":
            try:
                result = self.stt_engine.transcribe(str(audio_path))
                if isinstance(result, str):
                    return result.strip()
                if isinstance(result, list):
                    return " ".join(r.get("transcription", "") for r in result).strip()
                if isinstance(result, dict):
                    return result.get("text", "").strip()
                return str(result).strip()
            except Exception as exc:
                log.warning("GigaAM error: %s", exc)
                return ""

        if self.stt_name == "whisper":
            try:
                result = self.stt_engine.transcribe(str(audio_path),
                                                     language=config.STT_LANGUAGE,
                                                     task="transcribe")
                return result.get("text", "").strip()
            except Exception as exc:
                log.warning("Whisper error: %s", exc)
                return ""

        return ""

    def transcribe_bytes(self, audio_bytes: bytes) -> str:
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f:
            f.write(audio_bytes)
            tmp_path = f.name
        try:
            text = self.transcribe(tmp_path)
            return text
        except Exception as exc:
            log.warning("STT bytes error: %s", exc)
            return ""
        finally:
            Path(tmp_path).unlink(missing_ok=True)

    @property
    def available(self) -> bool:
        return self.stt_engine is not None

    # ─── TTS: кэш → ElevenLabs / gTTS → локальный fallback ─────

    def synthesize(self, text: str) -> bytes:
        """Синтез речи с кэшированием и деградацией до локального TTS."""
        if not text.strip():
            return b""

        cached = self._cache_get(text)
        if cached is not None:
            return cached

        audio = b""
        try:
            if self.tts_engine == "elevenlabs":
                audio = self._synthesize_elevenlabs(text)
            else:
                audio = self._synthesize_gtts(text)
        except Exception as exc:
            log.warning("TTS %s недоступен (%s), пробую локальный fallback",
                        self.tts_engine, exc)
            audio = b""

        # Оффлайн-fallback: локальный синтез (без интернета и API)
        if not audio:
            audio = self._synthesize_local(text)

        if not audio:
            log.error("TTS полностью недоступен: ни онлайн, ни локально")
            return b""

        self._cache_put(text, audio)
        return audio

    # ─── Кэш ────────────────────────────────────────────────────

    def _cache_key(self, text: str) -> str:
        return hashlib.sha256(
            (self.tts_engine + "|" + text.strip().lower()).encode("utf-8")
        ).hexdigest()[:32]

    def _cache_get(self, text: str) -> bytes | None:
        if not config.TTS_CACHE_ENABLED:
            return None
        path = self._cache_dir / f"{self._cache_key(text)}.mp3"
        if path.exists():
            try:
                data = path.read_bytes()
                log.debug("TTS-кэш hit: %s", text[:40])
                return data
            except OSError:
                return None
        return None

    def _cache_put(self, text: str, audio: bytes) -> None:
        if not config.TTS_CACHE_ENABLED or not audio:
            return
        try:
            path = self._cache_dir / f"{self._cache_key(text)}.mp3"
            path.write_bytes(audio)
        except OSError as exc:
            log.warning("TTS-кэш write error: %s", exc)

    # ─── Провайдеры TTS ─────────────────────────────────────────

    def _synthesize_elevenlabs(self, text: str) -> bytes:
        if not config.ELEVENLABS_API_KEY:
            return self._synthesize_gtts(text)

        from elevenlabs.client import ElevenLabs
        client = ElevenLabs(api_key=config.ELEVENLABS_API_KEY)
        audio = client.generate(
            text=text,
            voice=config.ELEVENLABS_VOICE_ID,
            model=config.ELEVENLABS_MODEL,
        )
        buf = io.BytesIO()
        for chunk in audio:
            if chunk:
                buf.write(chunk)
        return buf.getvalue()

    def _synthesize_gtts(self, text: str) -> bytes:
        from gtts import gTTS
        fp = io.BytesIO()
        tts = gTTS(text=text, lang=config.STT_LANGUAGE, slow=False)
        tts.write_to_fp(fp)
        fp.seek(0)
        return fp.getvalue()

    def _synthesize_local(self, text: str) -> bytes:
        """Локальный оффлайн-TTS: pyttsx3 (macOS/Linux) → espeak-ng → say (macOS).

        Возвращает wav-байты или пустую строку, если ничего не доступно.
        """
        # 1. pyttsx3 — кроссплатформенный
        try:
            import pyttsx3
            with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f:
                tmp = f.name
            engine = pyttsx3.init()
            engine.save_to_file(text, tmp)
            engine.runAndWait()
            data = Path(tmp).read_bytes()
            Path(tmp).unlink(missing_ok=True)
            if data:
                log.info("TTS: локальный pyttsx3 (%d байт)", len(data))
                return data
        except ImportError:
            log.debug("pyttsx3 не установлен (pip install pyttsx3)")
        except Exception as exc:
            log.debug("pyttsx3 ошибка: %s", exc)

        # 2. espeak-ng — лёгкий CLI
        try:
            import subprocess
            out = subprocess.run(
                ["espeak-ng", "-v", "ru", "-s", "150", "--stdout", text],
                capture_output=True, timeout=30,
            )
            if out.stdout:
                log.info("TTS: локальный espeak-ng (%d байт)", len(out.stdout))
                return out.stdout
        except FileNotFoundError:
            log.debug("espeak-ng не установлен")
        except Exception as exc:
            log.debug("espeak-ng ошибка: %s", exc)

        # 3. macOS `say`
        try:
            import subprocess
            with tempfile.NamedTemporaryFile(suffix=".aiff", delete=False) as f:
                tmp = f.name
            subprocess.run(["say", "-v", "Milena", "-o", tmp, text],
                           capture_output=True, timeout=60)
            data = Path(tmp).read_bytes()
            Path(tmp).unlink(missing_ok=True)
            if data:
                log.info("TTS: локальный macOS say (%d байт)", len(data))
                return data
        except FileNotFoundError:
            log.debug("macOS say недоступен (не macOS?)")
        except Exception as exc:
            log.debug("say ошибка: %s", exc)

        return b""
