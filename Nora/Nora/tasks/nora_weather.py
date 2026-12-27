"""Nora Weather — прогноз погоды через OpenWeatherMap."""

import logging
from datetime import datetime
from typing import Optional

log = logging.getLogger(__name__)

API_KEY = ""  # config.py: WEATHER_API_KEY


class WeatherEngine:
    def __init__(self, api_key: str = None, lat: float = 55.7558, lon: float = 37.6173):
        self.api_key = api_key or ""
        self.lat, self.lon = lat, lon
        self._cache = {}
        self._cache_time = 0

    def get_forecast(self) -> Optional[dict]:
        import time
        now = time.time()
        if self._cache and now - self._cache_time < 600:
            return self._cache

        if not self.api_key:
            return None

        try:
            import requests
            resp = requests.get(
                "https://api.openweathermap.org/data/2.5/weather",
                params={"lat": self.lat, "lon": self.lon,
                        "appid": self.api_key, "units": "metric", "lang": "ru"},
                timeout=10
            )
            data = resp.json()
            self._cache = data
            self._cache_time = now
            return data
        except Exception as exc:
            log.warning("Weather API: %s", exc)
            return None

    def format_forecast(self) -> str:
        data = self.get_forecast()
        if not data:
            return "Погода недоступна. Укажите WEATHER_API_KEY в config.py."

        temp = data["main"]["temp"]
        feels = data["main"]["feels_like"]
        desc = data["weather"][0]["description"]
        wind = data["wind"]["speed"]
        humidity = data["main"]["humidity"]

        emoji_map = {
            "ясно": "☀️", "облачно": "☁️", "пасмурно": "☁️",
            "дождь": "🌧️", "снег": "❄️", "гроза": "⛈️",
            "туман": "🌫️", "ветер": "💨"
        }
        emoji = "☀️"
        for k, v in emoji_map.items():
            if k in desc.lower():
                emoji = v
                break

        now = datetime.now().strftime("%H:%M")
        return (f"Погода на {now}: {emoji} {desc.capitalize()}, "
                f"{temp:.0f}°C (ощущается {feels:.0f}°C), "
                f"ветер {wind:.0f} м/с, влажность {humidity}%")

    def get_temperature(self) -> Optional[float]:
        data = self.get_forecast()
        if data:
            return data["main"]["temp"]
        return None
