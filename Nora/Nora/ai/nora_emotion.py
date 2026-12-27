"""Nora Emotion — распознавание эмоций по голосу + мультиязычность."""

import logging

log = logging.getLogger(__name__)

try:
    import numpy as np
    _NP = True
except ImportError:
    _NP = False
    np = None


class EmotionAnalyzer:
    """Анализирует эмоциональный тон по акустическим признакам.

    Использует простые признаки (энергия, темп, высота тона, вариативность).
    Для точного анализа — SpeechBrain/airesearch (см. _try_models).
    """

    def __init__(self):
        self.available = False
        self._try_models()

    def _try_models(self):
        # find_spec, а не import: speechbrain тянет за собой torch,
        # импортировать его ради проверки наличия слишком дорого.
        import importlib.util
        self.available = importlib.util.find_spec("speechbrain") is not None
        if self.available:
            log.info("Emotion: SpeechBrain доступен")
        else:
            log.info("Emotion: SpeechBrain не установлен, эмоции по голосу отключены")

    def analyze_raw(self, pcm_bytes: bytes, sample_rate: int = 16000) -> dict:
        """Анализирует PCM-аудио (int16). Возвращает эмоциональные признаки."""
        samples = np.frombuffer(pcm_bytes, dtype=np.int16).astype(np.float32) / 32768
        if len(samples) < 8000:
            return {"emotion": "neutral", "energy": 0.0, "pitch": 0.0, "valence": 0.0}

        # Энергия (громкость)
        energy = float(np.mean(np.abs(samples)))

        # Вариативность (чем больше — тем эмоциональнее)
        frame = 400
        frames = len(samples) // frame
        energy_frames = []
        for i in range(frames):
            f = samples[i * frame:(i + 1) * frame]
            energy_frames.append(float(np.mean(np.abs(f))))
        variability = float(np.std(energy_frames)) if energy_frames else 0.0

        # Высота тона (приблизительная, через пересечения нуля)
        crossings = np.sum(np.diff(np.sign(samples)) != 0)
        pitch = crossings / max(len(samples), 1) * sample_rate / 1000  # кГц приблизительно

        # Валентность (позитив/негатив) — эвристика
        valence = 0.0
        if variability > 0.12 and energy > 0.08:
            valence = 0.8  # возбуждение
        elif variability > 0.08:
            valence = 0.4
        elif energy < 0.03:
            valence = -0.3  # тихий/грустный

        emotion = self._classify(energy, variability, valence)
        return {"emotion": emotion, "energy": round(energy, 4),
                "pitch": round(pitch, 2), "valance": round(valence, 2)}

    def _classify(self, energy, variability, valance) -> str:
        if valance >= 0.7 and energy > 0.1:
            return "радость"
        if valance >= 0.5:
            return "возбуждение"
        if valance <= -0.3:
            return "грусть"
        if energy > 0.15 and variability > 0.1:
            return "злость"
        if energy < 0.02:
            return "спокойствие"
        return "нейтрально"

    def mood_for_nora(self, emotion: str) -> str:
        """Переводит эмоцию в настроение Норы."""
        mapping = {
            "радость": "cheerful",
            "возбуждение": "playful",
            "грусть": "serious",
            "злость": "sarcastic",
            "спокойствие": "neutral",
            "нейтрально": "neutral",
        }
        return mapping.get(emotion, "neutral")


class MultiLang:
    """Определение языка и выбор TTS-голоса (ru/en и др.)."""

    LANG_TTS = {
        "ru": "ru", "en": "en", "de": "de", "fr": "fr",
        "es": "es", "it": "it", "zh": "zh", "kk": "kk",
        "ky": "ky", "tt": "tt", "uk": "uk", "tr": "tr",
    }

    def __init__(self, speech=None):
        self.speech = speech
        self.current_lang = "ru"

    def detect(self, text: str) -> str:
        text = text.strip()
        if not text:
            return self.current_lang

        import re
        ru = len(re.findall(r"[а-яА-ЯёЁ]", text))
        en = len(re.findall(r"[a-zA-Z]", text))
        de = len(re.findall(r"[äöüÄÖÜß]", text))
        fr = len(re.findall(r"[àâçéèêëîïôûùüÿœæÀÂÇÉÈÊËÎÏÔÛÙÜŸŒÆ]", text))

        score = {"ru": ru * 2, "en": en, "de": de * 3, "fr": fr * 3}
        lang = max(score, key=score.get)
        if score[lang] == 0:
            lang = "ru"
        self.current_lang = lang
        return lang

    def tts_lang(self) -> str:
        return self.LANG_TTS.get(self.current_lang, "ru")
