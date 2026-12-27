"""Nora Converter — конвертер величин и валют."""

import logging
import re

log = logging.getLogger(__name__)

RATES_CACHE = {}


def _canon_unit(w: str, table: dict) -> str | None:
    """Нормализует единицу с падежами: «милях»/«мили»/«миль» → «миля».

    Точные совпадения — из таблицы; иначе — префикс по убыванию длины
    (чтобы «миллиметр» не путался с «метр»).
    """
    w = w.lower().strip(" .,")
    if w in table:
        return w
    for pref in sorted(table, key=len, reverse=True):
        if w.startswith(pref):
            return pref
    return None


class Converter:
    def __init__(self):
        pass

    @staticmethod
    def convert_length(value: float, frm: str, to: str) -> float:
        meters = {
            "м": 1, "метр": 1,
            "км": 1000, "километр": 1000,
            "см": 0.01, "сантиметр": 0.01,
            "мм": 0.001, "миллиметр": 0.001,
            "дюйм": 0.0254, "фут": 0.3048, "ярд": 0.9144,
            "миля": 1609.34, "мили": 1609.34, "миль": 1609.34,
        }
        frm = _canon_unit(frm, meters)
        to = _canon_unit(to, meters)
        if frm not in meters or to not in meters or frm is None or to is None:
            return None
        in_meters = value * meters[frm]
        return in_meters / meters[to]

    @staticmethod
    def convert_weight(value: float, frm: str, to: str) -> float:
        grams = {
            "г": 1, "грамм": 1,
            "кг": 1000, "килограмм": 1000,
            "т": 1000000, "тонна": 1000000,
            "фунт": 453.592, "унция": 28.3495,
        }
        frm = _canon_unit(frm, grams)
        to = _canon_unit(to, grams)
        if frm not in grams or to not in grams or frm is None or to is None:
            return None
        in_grams = value * grams[frm]
        return in_grams / grams[to]

    @staticmethod
    def convert_temp(value: float, frm: str, to: str) -> float:
        frm = frm.lower().strip()
        to = to.lower().strip()
        if frm in ("c", "celsius", "цельсий", "цельсия", "градус"):
            if to in ("f", "fahrenheit", "фаренгейт", "фаренгейта"):
                return value * 9/5 + 32
            if to in ("k", "kelvin", "кельвин", "кельвина"):
                return value + 273.15
        if frm in ("f", "fahrenheit", "фаренгейт", "фаренгейта"):
            if to in ("c", "celsius", "цельсий", "цельсия", "градус"):
                return (value - 32) * 5/9
            if to in ("k", "kelvin", "кельвин", "кельвина"):
                return (value - 32) * 5/9 + 273.15
        return None

    @staticmethod
    def convert_currency(amount: float, frm: str, to: str) -> float:
        """Курсы валют через API."""
        global RATES_CACHE
        import time
        now = time.time()
        if not RATES_CACHE or now - RATES_CACHE.get("_ts", 0) > 3600:
            try:
                import requests
                resp = requests.get("https://api.exchangerate-api.com/v4/latest/USD", timeout=10)
                rates = resp.json().get("rates", {})
                RATES_CACHE = rates
                RATES_CACHE["_ts"] = now
            except Exception:
                # fallback
                RATES_CACHE = {"USD": 1, "EUR": 0.92, "RUB": 92.5, "GBP": 0.79,
                               "CNY": 7.24, "KZT": 470, "TRY": 30.5, "_ts": now}

        frm = frm.upper().strip()
        to = to.upper().strip()
        currency_map = {
            "руб": "RUB", "рубль": "RUB", "рубля": "RUB", "рублей": "RUB",
            "доллар": "USD", "доллара": "USD", "долларов": "USD", "бакс": "USD",
            "евро": "EUR",
            "фунт": "GBP", "фунта": "GBP", "фунтов": "GBP",
            "юань": "CNY", "юаня": "CNY", "юаней": "CNY",
            "тенге": "KZT", "лира": "TRY", "лир": "TRY",
        }
        frm_code = currency_map.get(frm, frm)
        to_code = currency_map.get(to, to)

        if frm_code not in RATES_CACHE or to_code not in RATES_CACHE:
            return None
        in_usd = amount / RATES_CACHE[frm_code]
        return in_usd * RATES_CACHE[to_code]

    def parse_and_convert(self, text: str) -> str:
        t = text.lower()
        # 100 долларов в рублях / 5 км в милях / 3 метра в сантиметры
        m = re.search(r"(\d+[.,]?\d*)\s*(.+?)\s+(?:в|на|к)\s+(.+)", t)
        if not m:
            return "Формат: «100 долларов в рублях» или «5 футов в метрах»"
        try:
            value = float(m.group(1).replace(",", "."))
        except ValueError:
            return "Формат: «100 долларов в рублях» или «5 футов в метрах»"
        frm, to = m.group(2).strip(), m.group(3).strip()

        # ─── Валюта: нормализация падежей по префиксам ───
        def canon_cur(w: str) -> str | None:
            w = w.lower().strip(" .,")
            codes = {"usd": "USD", "rub": "RUB", "eur": "EUR", "gbp": "GBP",
                     "cny": "CNY", "kzt": "KZT", "try": "TRY"}
            if w in codes:
                return codes[w]
            for pref, code in (("долл", "USD"), ("бакс", "USD"), ("рубл", "RUB"),
                               ("евр", "EUR"), ("фунт стерлинг", "GBP"),
                               ("юан", "CNY"), ("тенг", "KZT"), ("лир", "TRY")):
                if w.startswith(pref):
                    return code
            return None

        fc, tc = canon_cur(frm), canon_cur(to)
        if fc and tc:
            result = self.convert_currency(value, fc, tc)
            if result is not None:
                return f"{value:g} {fc} = {result:.2f} {tc}"

        # ─── Температура ───
        result = self.convert_temp(value, frm, to)
        if result is not None:
            return f"{value:g}° = {result:.1f}°"

        # ─── Длина, затем вес (падежи нормализуются внутри) ───
        result = self.convert_length(value, frm, to)
        if result is not None:
            return f"{value:g} {frm} = {result:.3g} {to}"
        result = self.convert_weight(value, frm, to)
        if result is not None:
            return f"{value:g} {frm} = {result:.3g} {to}"

        return f"Не могу конвертировать {frm} → {to}"
