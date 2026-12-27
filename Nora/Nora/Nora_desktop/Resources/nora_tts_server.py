"""Сервер речи Норы на Silero: модель загружается один раз, дальше фразы идут быстро.

Протокол — строки JSON через stdin/stdout:
  запуск:  печатает  {"ready": true, "speakers": [...]}
  запрос:  {"text": "Привет", "speaker": "xenia", "out": "/tmp/a.wav", "rate": "medium"}
           необязательно "voice": "<папка с WAV 16 кГц>" — сказать голосом человека из этих записей
  ответ:   {"ok": true, "out": "/tmp/a.wav"}  или  {"ok": false, "error": "..."}

Голос человека — kNN-VC (WavLM + HiFi-GAN): Silero произносит текст, а каждый кусочек
его речи заменяется ближайшими по звучанию кусочками из записей человека. Чем больше
записей, тем точнее голос. Движок лежит в ~/.nora/knn-vc, веса — в ~/.nora/voices/knnvc.
"""

import json
import os
import re
import sys
import wave
from pathlib import Path
from xml.sax.saxutils import escape

import numpy as np
import torch
import torch.nn.functional as F

SAMPLE_RATE = 48000
VC_RATE = 16000
NORA = Path.home() / ".nora"


def reply(payload):
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def chunks(text, limit=800):
    """Сохраняем целые слова и делаем паузы на границах абзацев."""
    for paragraph in text.splitlines():
        parts, current = [], ""
        for sentence in re.split(r"(?<=[.!?…])\s+", paragraph.strip()):
            if current and len(current) + len(sentence) + 1 > limit:
                parts.append(current)
                current = ""
            current = (current + " " + sentence).strip()
            while len(current) > limit:
                boundary = current.rfind(" ", 0, limit + 1)
                if boundary <= 0:
                    boundary = limit
                parts.append(current[:boundary])
                current = current[boundary:].lstrip()
        if current:
            parts.append(current)
        for index, part in enumerate(parts):
            yield part, 0.32 if index == len(parts) - 1 else 0.15

# --- Текст для Silero ---------------------------------------------------------
# Русская модель не умеет латиницу и многие значки: на «Safari», «12 GB» или ссылке
# синтез падал, и Нора отвечала системным голосом — звучала как другой человек.
# Поэтому перед синтезом всё переводим в то, что читается по-русски.

WORDS = {
    "safari": "сафари", "youtube": "ютуб", "google": "гугл", "telegram": "телеграм", "whatsapp": "вотсап",
    "macbook": "макбук", "mac": "мак", "macos": "мак о эс", "iphone": "айфон", "ipad": "айпад", "apple": "эппл",
    "chrome": "хром", "finder": "файндер", "spotify": "спотифай", "music": "мьюзик", "ok": "окей", "okay": "окей",
    "wi-fi": "вай-фай", "wifi": "вай-фай", "bluetooth": "блютус", "airpods": "эйрподс", "airdrop": "эйрдроп",
    "icloud": "айклауд", "claude": "клод", "nora": "нора", "yandex": "яндекс", "ai": "эй-ай", "app": "эпп",
    "store": "стор", "zoom": "зум", "word": "ворд", "excel": "эксель", "pdf": "пэ дэ эф", "usb": "ю эс би",
    "vk": "вэ ка", "email": "имейл", "e-mail": "имейл", "ram": "оперативка", "cpu": "процессор",
    "usd": "долларов", "eur": "евро", "rub": "рублей", "cny": "юаней", "gb": "гигабайт", "mb": "мегабайт",
    "kb": "килобайт", "tb": "терабайт", "ghz": "гигагерц", "wwdc": "дабл ю дабл ю ди си", "github": "гитхаб",
    "xcode": "икс код", "terminal": "терминал", "notes": "нотс", "calendar": "календар", "siri": "сири",
}
LETTERS = {"a": "эй", "b": "би", "c": "си", "d": "ди", "e": "и", "f": "эф", "g": "джи", "h": "эйч", "i": "ай",
           "j": "джей", "k": "кей", "l": "эл", "m": "эм", "n": "эн", "o": "оу", "p": "пи", "q": "кью", "r": "ар",
           "s": "эс", "t": "ти", "u": "ю", "v": "ви", "w": "дабл ю", "x": "икс", "y": "уай", "z": "зед"}
COMBOS = [("sch", "ш"), ("tch", "ч"), ("sh", "ш"), ("ch", "ч"), ("th", "т"), ("ph", "ф"), ("ck", "к"),
          ("oo", "у"), ("ee", "и"), ("ea", "и"), ("ou", "ау"), ("qu", "кв"), ("kh", "х"), ("zh", "ж"),
          ("ya", "я"), ("yu", "ю"), ("yo", "ё"), ("ts", "ц"), ("x", "кс"), ("w", "в"), ("y", "и"), ("j", "дж"),
          ("a", "а"), ("b", "б"), ("c", "к"), ("d", "д"), ("e", "е"), ("f", "ф"), ("g", "г"), ("h", "х"),
          ("i", "и"), ("k", "к"), ("l", "л"), ("m", "м"), ("n", "н"), ("o", "о"), ("p", "п"), ("q", "к"),
          ("r", "р"), ("s", "с"), ("t", "т"), ("u", "у"), ("v", "в"), ("z", "з")]
SYMBOLS = [("₽", " рублей"), ("$", " долларов"), ("€", " евро"), ("°C", " градусов"), ("°", " градусов"),
           ("%", " процентов"), ("№", " номер "), ("&", " и "), ("=", " равно "),
           ("/", " "), ("\\", " "), ("_", " "), ("*", " "), ("#", " "), ("@", " собака "), ("~", " "),
           ("|", ", "), ("→", ", "), ("·", ", "), ("•", ", "), ("<", " "), (">", " ")]


def read_latin(word):
    low = word.lower()
    if low in WORDS:
        return WORDS[low]
    if word.isupper() and len(word) <= 4:  # аббревиатура — по буквам
        return " ".join(LETTERS.get(ch, "") for ch in low)
    out, i = "", 0
    while i < len(low):
        for latin, russian in COMBOS:
            if low.startswith(latin, i):
                out += russian
                i += len(latin)
                break
        else:
            i += 1
    return out


# --- Числа словами: Silero не читает цифры, без этого «3°» звучало как «градусов» ---

ONES_M = ["", "один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять"]
ONES_F = ["", "одна", "две", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять"]
TEENS = ["десять", "одиннадцать", "двенадцать", "тринадцать", "четырнадцать", "пятнадцать",
         "шестнадцать", "семнадцать", "восемнадцать", "девятнадцать"]
TENS = ["", "", "двадцать", "тридцать", "сорок", "пятьдесят", "шестьдесят", "семьдесят", "восемьдесят", "девяносто"]
HUNDREDS = ["", "сто", "двести", "триста", "четыреста", "пятьсот", "шестьсот", "семьсот", "восемьсот", "девятьсот"]


def plural(n, one, few, many):
    """Форма слова по числу: 1 градус, 3 градуса, 5 градусов."""
    n = abs(n) % 100
    if 11 <= n <= 19:
        return many
    n %= 10
    return one if n == 1 else (few if 2 <= n <= 4 else many)


def triple(n, feminine=False):
    words = [HUNDREDS[n // 100]]
    rest = n % 100
    if 10 <= rest <= 19:
        words.append(TEENS[rest - 10])
    else:
        words.append(TENS[rest // 10])
        words.append((ONES_F if feminine else ONES_M)[rest % 10])
    return [w for w in words if w]


def number_words(n, feminine=False):
    """Целое число словами: 2026 → «две тысячи двадцать шесть», −3 → «минус три»."""
    if n == 0:
        return "ноль"
    if n < 0:
        return "минус " + number_words(-n, feminine)
    parts = []
    for value, forms, fem in [(10 ** 9, ("миллиард", "миллиарда", "миллиардов"), False),
                              (10 ** 6, ("миллион", "миллиона", "миллионов"), False),
                              (1000, ("тысяча", "тысячи", "тысяч"), True)]:
        if n >= value:
            count = n // value
            parts += triple(count % 1000, fem) + [plural(count, *forms)]
            n %= value
    parts += triple(n, feminine)
    return " ".join(parts)


UNITS = {
    "°": ("градус", "градуса", "градусов", False),
    "₽": ("рубль", "рубля", "рублей", False),
    "%": ("процент", "процента", "процентов", False),
    "$": ("доллар", "доллара", "долларов", False),
    "€": ("евро", "евро", "евро", False),
    "м/с": ("метр в секунду", "метра в секунду", "метров в секунду", False),
    "км/ч": ("километр в час", "километра в час", "километров в час", False),
    "мм": ("миллиметр", "миллиметра", "миллиметров", False),
}

MONTHS = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября",
          "ноября", "декабря"]


def say_number(text, unit=None):
    """«-3», «92,5», «1 500» → слова; с единицей — в нужной форме."""
    clean = text.replace(" ", "").replace("\u00a0", "").replace("−", "-").replace("–", "-")
    negative = clean.startswith("-")
    clean = clean.lstrip("+-")
    whole, _, frac = clean.replace(",", ".").partition(".")
    if not whole.isdigit():
        return text
    n = int(whole)
    words = ("минус " if negative and (n or frac.strip("0")) else "") + number_words(n, feminine=bool(frac))
    if frac and frac.isdigit() and int(frac):
        frac = frac[:2]
        words += " " + plural(n, "целая", "целых", "целых") + " " + number_words(int(frac), feminine=True)
        words += " " + ("десятая" if len(frac) == 1 and int(frac) == 1 else
                        plural(int(frac), "десятая", "десятых", "десятых") if len(frac) == 1 else
                        plural(int(frac), "сотая", "сотых", "сотых"))
        if unit:
            words += " " + UNITS[unit][1]  # дробное — всегда «градуса», «рубля»
        return words
    if unit:
        one, few, many, _ = UNITS[unit]
        words += " " + plural(n, one, few, many)
    return words


NUMBER = r"[-−–]?\d{1,3}(?:[ \u00a0]\d{3})+(?:[.,]\d+)?|[-−–]?\d+(?:[.,]\d+)?"


def numbers_to_words(text):
    # Дата 29.10.2026 → «двадцать девять октября две тысячи двадцать шесть».
    def date(m):
        day, month = int(m.group(1)), int(m.group(2))
        if not (1 <= day <= 31 and 1 <= month <= 12):
            return m.group(0)
        words = number_words(day) + " " + MONTHS[month - 1]
        if m.group(3):
            words += " " + number_words(int(m.group(3)))
        return words
    text = re.sub(r"\b(\d{1,2})\.(\d{1,2})(?:\.(\d{4}))?\b(?!\.\d)", date, text)
    # Время 14:30 → «четырнадцать тридцать», 9:05 → «девять ноль пять».
    text = re.sub(r"\b(\d{1,2}):(\d{2})\b",
                  lambda m: number_words(int(m.group(1))) + " " +
                  ("ноль " + number_words(int(m.group(2))) if m.group(2).startswith("0") and m.group(2) != "00"
                   else ("ровно" if m.group(2) == "00" else number_words(int(m.group(2))))), text)
    # Число с единицей: «-3°C», «92,5 ₽», «40%».
    text = re.sub(r"(" + NUMBER + r")\s*(°C|°|₽|%|\$|€|м/с|км/ч|мм\b)",
                  lambda m: say_number(m.group(1), "°" if m.group(2) == "°C" else m.group(2)), text)
    # Минус перед числом — только если перед ним не слово («2-3» — диапазон).
    text = re.sub(r"(?<![\w])(" + NUMBER + r")", lambda m: say_number(m.group(1)), text)
    return text


def speakable(text):
    """Текст, который русская модель прочтёт: без латиницы, ссылок, эмодзи, значков и цифр."""
    text = re.sub(r"https?://\S+|www\.\S+", " ссылка ", text)
    text = re.sub(r"\S+@\S+\.\w+", " почта ", text)
    text = re.sub(r"(\d)\s*[–]\s*(\d)", r"\1 - \2", text)
    text = re.sub(r"\+(?![АЕЁИОУЫЭЮЯаеёиоуыэюя])", " плюс ", text)
    text = numbers_to_words(text)
    for symbol, word in SYMBOLS:
        text = text.replace(symbol, word)
    text = re.sub(r"[A-Za-z][A-Za-z'’-]*", lambda m: read_latin(m.group(0)), text)
    # Оставляем кириллицу, цифры и обычную пунктуацию; эмодзи и прочее — прочь.
    text = re.sub(r"[^0-9А-Яа-яЁё\s.,!?;:()«»\"'—–\-…+]", " ", text)
    return re.sub(r"[^\S\n]+", " ", text).strip()


def plain(text):
    """Самый простой запасной вариант: только русские слова, цифры и точки."""
    text = re.sub(r"[^0-9А-Яа-яЁё\s.,!?]", " ", speakable(text).replace("+", ""))
    return re.sub(r"\s+", " ", text).strip()


def downsample_3x(audio):
    """48 кГц → 16 кГц: фильтр нижних частот (окно Хэмминга, срез 7,2 кГц) и каждый третий отсчёт."""
    taps = 97
    n = torch.arange(taps, dtype=torch.float32) - (taps - 1) / 2
    cutoff = 7200 / SAMPLE_RATE
    kernel = 2 * cutoff * torch.sinc(2 * cutoff * n) * torch.hamming_window(taps, periodic=False)
    kernel /= kernel.sum()
    filtered = F.conv1d(audio[None, None], kernel[None, None], padding=taps // 2)[0, 0]
    return filtered[::3]


def read_wav16(path):
    with wave.open(str(path), "rb") as file:
        if file.getframerate() != VC_RATE or file.getsampwidth() != 2:
            return None
        data = np.frombuffer(file.readframes(file.getnframes()), dtype=np.int16)
        if file.getnchannels() > 1:
            data = data.reshape(-1, file.getnchannels()).mean(axis=1)
    return torch.from_numpy(data.astype(np.float32) / 32768)


class VoiceConverter:
    """kNN-VC без torchaudio: признаки WavLM (6-й слой), k ближайших соседей, HiFi-GAN."""

    LAYER = 6

    def __init__(self):
        code = NORA / "knn-vc"
        weights = NORA / "voices" / "knnvc"
        sys.path.insert(0, str(code))
        from wavlm.WavLM import WavLM, WavLMConfig
        from hifigan.models import Generator
        from hifigan.utils import AttrDict

        checkpoint = torch.load(weights / "WavLM-Large.pt", map_location="cpu", weights_only=False)
        self.wavlm = WavLM(WavLMConfig(checkpoint["cfg"]))
        self.wavlm.load_state_dict(checkpoint["model"])
        self.wavlm.eval()
        with open(code / "hifigan" / "config_v1_wavlm.json") as file:
            config = AttrDict(json.load(file))
        self.vocoder = Generator(config)
        state = torch.load(weights / "prematch_g_02500000.pt", map_location="cpu", weights_only=False)
        self.vocoder.load_state_dict(state["generator"])
        self.vocoder.eval()
        self.vocoder.remove_weight_norm()
        self.sets = {}  # папка → (подпись файлов, признаки)

    @torch.inference_mode()
    def features(self, audio):
        return self.wavlm.extract_features(audio[None], output_layer=self.LAYER, ret_layer_results=False)[0][0]

    def matching_set(self, folder):
        """Признаки всех записей человека. Каждая запись считается один раз и хранится рядом (.feats.pt)."""
        files = sorted(Path(folder).glob("*.wav"))
        signature = tuple((f.name, f.stat().st_mtime) for f in files)
        cached = self.sets.get(folder)
        if cached and cached[0] == signature:
            return cached[1]
        parts = []
        for file in files:
            cache = file.with_suffix(".feats.pt")
            if cache.exists() and cache.stat().st_mtime >= file.stat().st_mtime:
                parts.append(torch.load(cache, weights_only=True))
                continue
            audio = read_wav16(file)
            if audio is None or audio.numel() < VC_RATE // 2:
                continue
            # Длинные записи — кусками по 20 секунд, чтобы не съесть всю память.
            chunks = [self.features(piece) for piece in torch.split(audio, VC_RATE * 20) if piece.numel() > 800]
            feats = torch.cat(chunks)
            torch.save(feats, cache)
            parts.append(feats)
        if not parts:
            return None
        feats = torch.cat(parts)
        self.sets[folder] = (signature, feats)
        return feats

    @torch.inference_mode()
    def convert(self, audio16, folder, topk=4):
        pool = self.matching_set(folder)
        if pool is None:
            return None
        query = self.features(audio16)
        # Косинусное расстояние до каждого кусочка записей, среднее k ближайших.
        q = F.normalize(query, dim=-1)
        p = F.normalize(pool, dim=-1)
        best = (q @ p.T).topk(k=min(topk, pool.shape[0]), dim=-1).indices
        out = pool[best].mean(dim=1)
        wav = self.vocoder(out[None]).squeeze()
        # Громкость — как у обычного голоса Норы.
        rms = wav.pow(2).mean().sqrt().clamp(min=1e-4)
        return (wav * (0.1 / rms)).clamp(-1, 1)


converter = None

# Средняя высота голоса Silero (Гц) при разной высоте в SSML — измерено на одной фразе.
BASE_VOICES = [
    ("xenia", "medium", 195), ("xenia", "high", 216), ("xenia", "x-high", 229),
    ("baya", "medium", 235), ("kseniya", "medium", 247), ("kseniya", "high", 283),
    ("kseniya", "x-high", 314), ("aidar", "medium", 118), ("eugene", "medium", 94),
]
pitch_cache = {}


def median_pitch(folder):
    """Средняя высота голоса человека по записям (автокорреляция по кусочкам 40 мс)."""
    files = sorted(Path(folder).glob("*.wav"))
    signature = tuple((f.name, f.stat().st_mtime) for f in files)
    if pitch_cache.get(folder, (None,))[0] == signature:
        return pitch_cache[folder][1]
    found = []
    for file in files:
        audio = read_wav16(file)
        if audio is None:
            continue
        a = audio.numpy()[: VC_RATE * 60]
        n = int(VC_RATE * 0.04)
        for i in range(0, len(a) - n, n):
            x = a[i:i + n]
            if np.sqrt((x ** 2).mean()) < 0.02:
                continue
            x = x - x.mean()
            c = np.correlate(x, x, "full")[n - 1:]
            lo, hi = VC_RATE // 450, VC_RATE // 70
            k = lo + int(np.argmax(c[lo:hi]))
            if c[k] > 0.4 * c[0]:
                found.append(VC_RATE / k)
    value = float(np.median(found)) if len(found) > 20 else None
    pitch_cache[folder] = (signature, value)
    return value


def base_voice(folder):
    """Голос Silero, ближайший по высоте к человеку: kNN-VC берёт интонацию у исходного голоса."""
    target = median_pitch(folder)
    if target is None:
        return None
    return min(BASE_VOICES, key=lambda v: abs(np.log(v[2] / target)))[:2]


def voice_ready():
    return (NORA / "knn-vc" / "wavlm").is_dir() and (NORA / "voices" / "knnvc" / "WavLM-Large.pt").exists() \
        and (NORA / "voices" / "knnvc" / "prematch_g_02500000.pt").exists()


def write_wav(path, audio, rate):
    samples = (audio.clamp(-1, 1) * 32767).to(torch.int16).numpy().tobytes()
    with wave.open(path, "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(rate)
        file.writeframes(samples)


def main():
    global converter
    model_path = sys.argv[1]
    torch.set_num_threads(4)
    importer = torch.package.PackageImporter(model_path)
    model = importer.load_pickle("tts_models", "model")
    model.to(torch.device("cpu"))
    reply({"ready": True, "speakers": list(getattr(model, "speakers", [])), "voice": voice_ready()})

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
            text = speakable(request["text"]) or "Готово."
            speaker = request.get("speaker", "xenia")
            rate = request.get("rate", "medium")
            folder = request.get("voice")
            pitch = request.get("pitch", "medium")
            converting = bool(folder) and os.path.isdir(folder) and voice_ready()
            if converting:
                # Голос из видео: высоту задаёт подбор под человека, настроение — только темп.
                speaker, pitch = base_voice(folder) or (speaker, pitch)
            # Темп задаём разметкой SSML: так голос не «плывёт» по высоте.
            pieces = []
            for part, pause in chunks(text):
                # Кусок не прочёлся — пробуем проще, тем же голосом, а не системным.
                for attempt in (part, plain(part)):
                    if not attempt:
                        continue
                    try:
                        ssml = f'<speak><prosody rate="{rate}" pitch="{pitch}">{escape(attempt)}</prosody></speak>'
                        pieces.append(model.apply_tts(ssml_text=ssml, speaker=speaker, sample_rate=SAMPLE_RATE,
                                                      put_accent=True, put_yo=True))
                        pieces.append(torch.zeros(int(SAMPLE_RATE * pause)))
                        break
                    except Exception:
                        continue
                else:
                    raise ValueError("не удалось произнести часть ответа")
            if not pieces:
                raise ValueError("нечего произнести")
            # В конце — тишина: без неё Silero и плеер обрезали последнее слово
            # («Сейчас девятнадцать пятьдесят чет…»).
            audio = torch.cat(pieces[:-1] + [torch.zeros(int(SAMPLE_RATE * 0.45))])
            if converting:
                if converter is None:
                    converter = VoiceConverter()
                converted = converter.convert(downsample_3x(audio), folder)
                if converted is not None:
                    write_wav(request["out"], converted, VC_RATE)
                    reply({"ok": True, "out": request["out"], "voice": True})
                    continue
            write_wav(request["out"], audio, SAMPLE_RATE)
            reply({"ok": True, "out": request["out"]})
        except Exception as error:  # ответ об ошибке, а не падение сервера
            reply({"ok": False, "error": str(error)})


if __name__ == "__main__":
    main()
