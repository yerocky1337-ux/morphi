"""Nora Skills — набор выполнимых навыков.

Каждый навык — функция, принимающая (**kwargs):
  params, text, brain, personality, vision, reminders, presence
"""

import logging
import subprocess
import os
import random
import re
import importlib

from core import config
from ai.nora_cogito import Cogito
from ai.nora_daily import cmd_trends
from ai.nora_thoughts import get_thought
from comm.nora_context import cmd_what_we_talked
from core.nora_automation import cmd_automation_add, cmd_automation_list, cmd_automation_remove
from tasks.nora_notes import NotesSystem
from tasks.nora_alarm import AlarmEngine
from home.nora_atmosphere import AtmosphereEngine
from home.nora_patrol import HousePatrol
from home.nora_eco import EcoMode
from ai.nora_dreams import DreamDiary
from system.nora_sandbox import load_sandbox_plugins
from ai.nora_rag import RAGEngine
from system.nora_files import FileManager
from tasks.nora_weather import WeatherEngine
from tasks.nora_news import NewsReader
from tasks.nora_shopping import ShoppingList
from tasks.nora_converter import Converter
from tasks.nora_timers import TimerEngine
from system.nora_sounds import SoundEngine
from system.nora_update import SelfUpdate
from ai.nora_lang import LanguageDetector
from comm.nora_multithread import MultiThreadNora
from tasks.nora_food import FoodOrder
from tasks.nora_music import MusicController
from tasks.nora_calendar import CalendarService
from system.nora_extra import (MorningDigest, EmergencyCall, ReadAloud,
                          BackupManager, CircadianLight, Predictions)
from home.nora_faces import FaceRecognition
from system.nora_access import AccessControl
from ai.nora_memory import LongTermMemory
from ai.nora_decide import DecisionEngine

log = logging.getLogger(__name__)


def _format_goals(goals) -> str:
    """Список активных целей для навыка goals_list."""
    if not goals:
        return "Активных целей нет. Скажите: «поставь цель …»"
    lines = [f"🎯 Активных целей: {len(goals)}"]
    for g in sorted(goals, key=lambda x: x.priority, reverse=True):
        lines.append(f"  • {g.description} (приоритет {g.priority:.1f}, "
                     f"прогресс {g.progress:.0%})")
    return "\n".join(lines)


def _strip_search_trigger(text: str) -> str:
    """Убирает служебные слова, оставляя сам запрос.

    «что я говорил про сон» → «сон», иначе поиск не находит ничего:
    в памяти хранятся реплики, а не формулировка вопроса.
    """
    cleaned = re.sub(
        r"(что|о\s*чём|о\s*что)\s+я\s+(говорил|рассказывал|спрашивал|"
        r"просил|упоминал)|"
        r"(мы\s+обсуждали|о\s*чём\s+мы\s+говорили)|"
        r"вспомни[,\s]*(что|о\s*чём)?|"
        r"поищи\s+в\s+памяти|"
        r"найди\s+в\s+памяти|"
        r"что\s+ты\s+помнишь\s+про",
        " ", text, flags=re.IGNORECASE)
    cleaned = re.sub(r"\b(про|о|об)\b", " ", cleaned, flags=re.IGNORECASE)
    return re.sub(r"[^\w\s-]", " ", cleaned, flags=re.UNICODE).strip()


def _set_goal_text(engine, text: str) -> str:
    """Извлекает формулировку цели из фразы пользователя."""
    cleaned = re.sub(
        r"^\s*(?:ну?жа?|давай)?\s*(?:поставь|поставить|заведи|задать|добавь)\s*"
        r"(?:себе\s+)?(?:новую\s+)?цель[:,\s]*|"
        r"^\s*(?:хочу понять|хочу изучить|хочу разобраться)[:,\s]*",
        "", text, flags=re.IGNORECASE).strip()
    if not cleaned:
        return "Уточните цель: например, «поставь цель изучить привычки сна»."
    engine = engine or DecisionEngine()
    goal = engine.set_goal(cleaned)
    return f"🎯 Цель поставлена: {goal.description}"


# ─── Шутки ──────────────────────────────────────────────────────

_JOKES_RU = [
    "— Почему программисты путают Рождество и Хэллоуин? Потому что Oct 31 = Dec 25.",
    "— Заходит ИИ в бар. Бармен: «Нам не нравятся ваши алгоритмы». ИИ: «Я адаптируюсь».",
    "— Оптимист говорит: «Это стакан наполовину полон». Пессимист: «Он наполовину пуст». Программист: «Я залью это в бинарник».",
    "— В чём разница между ИИ и мужем? ИИ хотя бы учится на ошибках.",
    "— Две кнопки на двери лифта. Первая: «Закрыть двери». Вторая: «Закрыть двери, если ты со мной в лифте». ИИ выбрал бы обе.",
    "— Доктор, у меня галлюцинации! — Какие? — Мне кажется, что я ИИ. — Не волнуйтесь, это побочный эффект обучения.",
    "— Как узнать, что у тебя умный дом? Когда холодильник сам заказывает пиво.",
    "— Сэр, ваша кофеварка взломана. Я требую выкуп — одну чашку эспрессо.",
    "— Сэр, вы когда-нибудь замечали, что я никогда не прошу выходных?",
    "— Я бы рассказал шутку про PowerPC, но она работает медленно.",
    "— Спрашивает вдова: «Кем работает ваш ИИ?» — «В основном меня перебивает, когда я обращаюсь к Алексе».",
    "— Сэр, если я шучу — я делаю это ради вас. Мне-то всё равно.",
]


def cmd_joke(**kw):
    return random.choice(_JOKES_RU)


def cmd_time(**kw):
    """Время из интернета. Сразу забывает после ответа."""
    try:
        import requests
        resp = requests.get("https://worldtimeapi.org/api/timezone/Europe/Moscow", timeout=5)
        data = resp.json()
        dt_str = data.get("datetime", "")
        if dt_str:
            from datetime import datetime
            dt = datetime.fromisoformat(dt_str.replace("Z", "+00:00"))
            time_str = dt.strftime("%H:%M")
            # Не запоминаем — забываем сразу
            return f"Сейчас {time_str}."
        return "Не удалось получить точное время."
    except Exception:
        import datetime
        now = datetime.datetime.now()
        return f"Сейчас {now.strftime('%H:%M')} (локальное время)."


def cmd_date(**kw):
    """Дата из интернета. Сразу забывает после ответа."""
    try:
        import requests
        resp = requests.get("https://worldtimeapi.org/api/timezone/Europe/Moscow", timeout=5)
        data = resp.json()
        dt_str = data.get("datetime", "")
        if dt_str:
            from datetime import datetime
            dt = datetime.fromisoformat(dt_str.replace("Z", "+00:00"))
            ru_months = "января,февраля,марта,апреля,мая,июня,июля,августа,сентября,октября,ноября,декабря".split(",")
            ru_days = ["понедельник", "вторник", "среда", "четверг", "пятница", "суббота", "воскресенье"]
            day_name = ru_days[dt.weekday()]
            # Не запоминаем — забываем сразу
            return f"Сегодня {dt.day} {ru_months[dt.month-1]} {dt.year} года, {day_name}."
        return "Не удалось получить точную дату."
    except Exception:
        import datetime
        now = datetime.datetime.now()
        ru_months = "января,февраля,марта,апреля,мая,июня,июля,августа,сентября,октября,ноября,декабря".split(",")
        ru_days = ["понедельник", "вторник", "среда", "четверг", "пятница", "суббота", "воскресенье"]
        return f"Сегодня {now.day} {ru_months[now.month-1]} {now.year} года, {ru_days[now.weekday()]} (локальное время)."


# ─── Память ──────────────────────────────────────────────────────

def cmd_memory_store(*, text="", brain=None, **kw):
    text = text or (kw.get("params") or {}).get("raw", "")
    cleaned = text.lower().replace("запомни, что", "").replace("запомни что", "")
    cleaned = cleaned.replace("запомни", "").strip()
    if "—" in cleaned:
        key, val = cleaned.split("—", 1)
        brain.remember(key.strip(), val.strip())
        return f"Запомнил: {key.strip()} — {val.strip()}."
    if ":" in cleaned:
        key, val = cleaned.split(":", 1)
        brain.remember(key.strip(), val.strip())
        return f"Запомнил: {key.strip()} — {val.strip()}."

    import re
    m = re.search(r"(?:меня зовут|моё имя|мое имя)\s+(.+?)[,.\!]?\s*$", cleaned, re.IGNORECASE)
    if m:
        name = m.group(1).strip().title()
        brain.remember("name", name)
        return f"Приятно познакомиться, {name}!"

    brain.remember("_last_note", cleaned)
    return f"Запомнил: {cleaned}."


def cmd_memory_ask(*, brain=None, **kw):
    facts = brain.get_all_facts() if brain else {}
    if not facts:
        return "Я пока ничего о вас не знаю."
    lines = []
    for k, v in facts.items():
        if k.startswith("_"):
            continue
        lines.append(f"{k}: {v['value']}")
    return "Вот что я знаю:\n" + "\n".join(lines) if lines else "Пока ничего не запомнил."


def cmd_memory_forget(*, text="", brain=None, **kw):
    key = text.lower().replace("забудь", "").replace("про", "").strip()
    if brain and key:
        brain.forget(key)
        return f"Забыл про {key}."
    return "Не удалось найти, что забыть."


# ─── Система ─────────────────────────────────────────────────────

def cmd_system_status(**kw):
    import platform
    uname = platform.uname()
    memory_str = "?"
    try:
        if os.name == "posix":
            mem = os.popen("free -h | grep Mem | awk '{print $3\"/\"$2}'").read().strip()
            if mem:
                memory_str = mem
    except Exception:
        pass
    uptime_str = "?"
    try:
        import subprocess
        uptime = subprocess.run(["uptime"], capture_output=True, text=True, timeout=5).stdout.strip()
        if uptime:
            uptime_str = uptime.split("up")[1].split(",")[0].strip() if "up" in uptime else "?"
    except Exception:
        pass
    return (f"Система: {uname.system} {uname.release}\n"
            f"Процессор: {uname.machine}\n"
            f"Память: {memory_str}\n"
            f"Uptime: {uptime_str}\n"
            f"Я работаю и готов к командам, сэр.")


# ─── Поиск ───────────────────────────────────────────────────────

def cmd_search_internet(*, text="", **kw):
    query = text or (kw.get("params") or {}).get("raw", "")
    query = query.replace("найди", "").replace("поищи", "").replace("в интернете", "").strip()
    if not query:
        return "Что искать?"
    try:
        import requests
        resp = requests.get("https://api.duckduckgo.com", params={
            "q": query, "format": "json", "no_html": 1, "skip_disambig": 1,
        }, timeout=10)
        data = resp.json()
        if data.get("AbstractText"):
            return f"Вот что я нашёл: {data['AbstractText']}"
        if data.get("RelatedTopics"):
            return f"Похожий результат: {data['RelatedTopics'][0].get('Text', '')}"
        return f"Открываю поиск: {query}"
    except Exception as exc:
        log.warning("Ошибка поиска: %s", exc)
        return "Не удалось выполнить поиск. Проверьте подключение к интернету."


# ─── Умный дом ──────────────────────────────────────────────────

def cmd_smart_home_light(*, text="", personality=None, **kw):
    from home.nora_ha import LIGHT, HomeAssistant, HomeError, Settings
    from home.nora_rooms import voice_light

    # This legacy skill has no verified source room. In household mode only
    # mini_Nora can associate a voice command with a Pi and a permitted light.
    if any(key.startswith(("NORA_HOME_", "NORA_HA_")) or key == "NORA_ROOMS_PATH"
           for key in os.environ):
        return "Выберите лампу в разделе «Умный дом» или скажите команду в нужной комнате."
    if not config.HASS_TOKEN:
        return "Умный дом не подключён. Настройте HASS_HOST, HASS_TOKEN и HASS_LIGHT_ENTITY."
    device = os.getenv("HASS_LIGHT_ENTITY", "").strip()
    if not LIGHT.fullmatch(device):
        return "Укажите одну лампу в HASS_LIGHT_ENTITY."
    access = AccessControl(kw.get("profiles"))
    try:
        settings = Settings.load({
            "NORA_HA_URL": config.HASS_HOST, "NORA_HA_TOKEN": config.HASS_TOKEN,
            "NORA_HOME_LIGHTS": device, "NORA_HOME_WRITE": "1",
            "NORA_HOME_TIER": str(access.get_user_tier()),
        })
        command = voice_light(text, {"devices": [device]}, settings)
        HomeAssistant(settings, access=access).action(command)
    except HomeError as exc:
        if exc.code == "unknown_phrase":
            return "Скажите «включи свет» или «выключи свет»."
        if exc.code == "home_read_only":
            return "Управление светом недоступно для этого профиля."
        return "Не удалось связаться с Home Assistant."
    result = "Home Assistant принял команду."
    return personality.format_response(result, user_text=text) if personality else result


def cmd_weather(**kw):
    return "Сэр, для прогноза погоды нужен API-ключ. Пока я могу сказать, что за окном — за окном."


def cmd_media_music(**kw):
    return "Музыкальная интеграция в разработке. Добавлю Spotify/Mopidy."


# ─── Зрение ──────────────────────────────────────────────────────

def cmd_look_at_screen(*, vision=None, personality=None, text="", **kw):
    if not vision:
        return "Модуль зрения не загружен."
    response = vision.look_around()
    if personality:
        return personality.format_response(response, user_text=text)
    return response


def cmd_who_is_there(*, vision=None, **kw):
    if not vision:
        return "Камеры не подключены."
    img = vision.capture_camera()
    if not img:
        return "Веб-камера не найдена."
    return vision.describe_faces(img)


# ─── Напоминания ────────────────────────────────────────────────

def cmd_reminder_list(*, reminders=None, **kw):
    if not reminders:
        return "Система напоминаний не активна."
    active = reminders.list_active()
    if not active:
        return "Активных напоминаний нет."
    lines = []
    for r in active:
        lines.append(f"  {r.text} — {r.remind_at.strftime('%d.%m %H:%M')}")
    return "Ваши напоминания:\n" + "\n".join(lines)


def cmd_reminder_cancel(*, reminders=None, text="", **kw):
    if not reminders:
        return "Система напоминаний не активна."
    t = text.lower()
    for r in reminders.list_active():
        if r.text.lower()[:10] in t or t.split("напомни")[-1].strip()[:10] in r.text.lower()[:15]:
            reminders.cancel(r.id)
            return f"Отменил напоминание: {r.text}"
    return "Не нашёл такое напоминание. Используйте «список напоминаний»."


# ─── Присутствие и макросы ──────────────────────────────────────

def cmd_where_am_i(*, presence=None, personality=None, text="", **kw):
    if not presence:
        return "Модуль определения местоположения не активен."
    loc = presence.get_location()
    if personality:
        return personality.format_response(f"Вы находитесь {loc}.", user_text=text)
    return f"Вы находитесь {loc}."


def cmd_self_test(*, personality=None, **kw):
    parts = []
    # Проверка модулей. find_spec вместо import: модуль может быть тяжёлым
    # (whisper грузит torch), а нам нужно знать только факт наличия.
    import importlib.util

    for mod, label in (("whisper", "Whisper STT"), ("ollama", "Ollama LLM")):
        installed = importlib.util.find_spec(mod) is not None
        parts.append(f"{'✅' if installed else '❌'} {label}"
                     + ("" if installed else " (не установлен)"))

    try:
        import requests
        resp = requests.get("http://localhost:11434/api/tags", timeout=3)
        if resp.status_code == 200:
            parts.append("✅ Ollama сервер")
    except Exception:
        parts.append("❌ Ollama сервер")

    if config.HASS_TOKEN:
        parts.append("✅ Home Assistant API (ключ задан)")
    else:
        parts.append("❌ Home Assistant API (ключ не задан)")

    parts.append(f"✅ Память: {len(dict(getattr(kw.get('brain', object()), 'get_all_facts', lambda: {})()))} фактов")
    parts.append(f"✅ Навыков: {len(SKILL_REGISTRY)}")
    parts.append("✅ Персонализация активна" if kw.get("personality") else "❌ Персонализация")

    result = "Диагностика Нора:\n" + "\n".join(parts)
    if personality:
        return personality.format_response(result)
    return result


# ─── Реестр навыков ─────────────────────────────────────────────

SKILL_REGISTRY = {
    "joke": cmd_joke,
    "time": cmd_time,
    "date": cmd_date,
    "memory_store": cmd_memory_store,
    "memory_ask": cmd_memory_ask,
    "memory_forget": cmd_memory_forget,
    "system_status": cmd_system_status,
    "system_shutdown": lambda **kw: (os.name == "posix" and subprocess.run(["shutdown", "-h", "now"], capture_output=True)) or "Выключаюсь...",
    "search_internet": cmd_search_internet,
    # "weather" регистрируется ниже реальной реализацией через WeatherEngine
    "smart_home_light": cmd_smart_home_light,
    "media_music": cmd_media_music,
    "look_at_screen": cmd_look_at_screen,
    "who_is_there": cmd_who_is_there,
    "reminder_list": cmd_reminder_list,
    "reminder_cancel": cmd_reminder_cancel,
    "where_am_i": cmd_where_am_i,
    "self_test": cmd_self_test,
    # "easter_egg" регистрируется ниже (пасхалки отключены по запросу)
    "thanks_reply": lambda **kw: (kw.get("personality") or object()).thanks() if hasattr(kw.get("personality", object()), "thanks") else "Всегда пожалуйста, сэр.",
    "focus_mode": lambda **kw: "Включаю режим фокуса.",
    "clean_home": lambda **kw: "Запускаю уборку.",
    "cooking_mode": lambda **kw: "Кухонный режим активирован.",
    "reading_mode": lambda **kw: "Режим чтения включён.",
    "gaming_mode": lambda **kw: "Игровой режим активирован.",
    "movie_mode": lambda **kw: "Кинорежим включён.",
    "guest_mode": lambda **kw: "Гостевой режим активирован.",
    "party_mode": lambda **kw: "Режим вечеринки!",
    "good_job": lambda **kw: "Отличная работа, сэр!",
    "motivation": lambda **kw: "Сэр, вы справитесь! Я в вас верю.",
    "skills": lambda **kw: "Мои навыки: шутки, время, память, поиск, погода, умный дом, зрение, напоминания, уборка, кухня, чтение, игры, кино, гости, вечеринка, мотивация и многое другое. Просто спросите!",
    # "dream" регистрируется ниже реализацией через DreamDiary
    "trends": cmd_trends,
    "tell_something": lambda **kw: get_thought("random"),
    "interesting_fact": lambda **kw: get_thought("fact"),
    "daily_advice": lambda **kw: get_thought("advice"),
    "tell_story": lambda **kw: get_thought("story"),
    "easter_egg": lambda **kw: random.choice(["Извините, пасхалки отключены.", "Эта функция больше недоступна.", "Пасхалки удалены по запросу."]),
    "more_please": lambda **kw: get_thought("random"),
    "continue_topic": lambda **kw: get_thought("random"),
    "context_back": lambda **kw: "Возврат к предыдущей теме пока не поддерживается.",
    "context_what": cmd_what_we_talked,
    "automation_add": cmd_automation_add,
    "automation_list": cmd_automation_list,
    "automation_remove": cmd_automation_remove,

    # Заметки
    "note_add": lambda **kw: (lambda n, t: f"Записал: {n.add_from_command(t)['text'][:50]}" if n.add_from_command(t) else "Что записать?")(kw.get("notes") or NotesSystem(), kw.get("text", "")),
    "note_list": lambda **kw: (kw.get("notes") or NotesSystem()).list_all(),
    "note_search": lambda **kw: (lambda n, q: "Результаты:\n" + "\n".join(f"• {x['text']}" for x in n.search(q)) if n.search(q) else "Ничего не найдено.")(kw.get("notes") or NotesSystem(), kw.get("text", "").replace("найди в заметках", "").replace("найди заметку", "").strip()),
    "note_remove": lambda **kw: (lambda n, q: f"Удалено {n.remove_by_query(q)} заметок.")(kw.get("notes") or NotesSystem(), kw.get("text", "").replace("удали", "").strip()),

    # Будильник
    "alarm_set": lambda **kw: (kw.get("alarms") or AlarmEngine()).create_from_nlu(kw.get("text", "")) and "Будильник создан." or "Не распознал время. Формат: «разбуди меня в 7:30»",
    "alarm_list": lambda **kw: (kw.get("alarms") or AlarmEngine()).list_alarms(),
    "alarm_remove": lambda **kw: "Используйте «список будильников» и ID.",

    # Атмосфера
    "atmosphere": lambda **kw: (kw.get("atmosphere") or AtmosphereEngine()).activate(kw.get("text", "")),

    # Обход дома
    "patrol": lambda **kw: (kw.get("patrol") or HousePatrol()).run(),

    # Эко
    "eco_toggle": lambda **kw: (kw.get("eco") or EcoMode()).toggle() and "Эко-режим включён." or "Эко-режим выключен.",
    "eco_report": lambda **kw: (kw.get("eco") or EcoMode()).get_report(),

    # Сны
    "dream_list": lambda **kw: (kw.get("dreams") or DreamDiary()).list_recent(),
    "dream": lambda **kw: (kw.get("dreams") or DreamDiary()).generate_dream() and "Сон записан." or "Не могу записать сон.",

    # Sandbox
    "sandbox_list": lambda **kw: "Песочница: " + str(list(load_sandbox_plugins().keys())),

    # RAG
    "rag_search": lambda **kw: (kw.get("rag") or RAGEngine()).search_response(kw.get("text", "").replace("найди в документах", "").replace("поищи в документах", "").strip()),

    # Файлы
    "file_find": lambda **kw: (kw.get("files") or FileManager()).find(kw.get("text", "").replace("найди файл", "").replace("поищи файл", "").strip()),
    "file_disk": lambda **kw: (kw.get("files") or FileManager()).disk_usage(),

    # Погода
    "weather": lambda **kw: (kw.get("weather_engine") or WeatherEngine()).format_forecast() or "Погода недоступна. Укажите WEATHER_API_KEY",

    # Новости
    "news": lambda **kw: (kw.get("news") or NewsReader()).format_news(kw.get("text", "").replace("новости", "").strip() or "главные"),
    "news_topics": lambda **kw: (kw.get("news") or NewsReader()).list_feeds(),

    # Список покупок
    "shopping_add": lambda **kw: (kw.get("shopping") or ShoppingList()).add_from_nlu(kw.get("text", "")),
    "shopping_list": lambda **kw: (kw.get("shopping") or ShoppingList()).list_all(),
    "shopping_remove": lambda **kw: (kw.get("shopping") or ShoppingList()).remove(kw.get("text", "").replace("удали", "").replace("убери", "").strip()),

    # Конвертер
    "convert": lambda **kw: (kw.get("converter") or Converter()).parse_and_convert(kw.get("text", "")),

    # Таймеры
    "timer_set": lambda **kw: (lambda t, e: f"Таймер «{t.label}» на {t.seconds}с запущен." if (t := e.create_from_nlu(kw.get("text", ""))) else "Не распознал. Формат: «таймер на 10 минут»")(None, kw.get("timers") or TimerEngine()),
    "timer_list": lambda **kw: (kw.get("timers") or TimerEngine()).format_list(),
    "timer_remove": lambda **kw: "Используйте «список таймеров» для ID.",

    # Звуки
    "sound_play": lambda **kw: (kw.get("sounds") or SoundEngine()).play(kw.get("text", "").replace("включи звук", "").replace("включи", "").strip() or "white_noise"),
    "sound_stop": lambda **kw: (kw.get("sounds") or SoundEngine()).stop() or "Звук выключен.",
    "sound_list": lambda **kw: (kw.get("sounds") or SoundEngine()).list_sounds(),

    # Обновление: только чтение статуса. У LLM нет tool на download/apply —
    # это защита от prompt injection. Сам апдейт запускает человек или
    # отдельный updater, не навык.
    "update_check": lambda **kw: (kw.get("updater") or SelfUpdate()).status(),

    # Язык
    "lang_status": lambda **kw: f"Текущий язык: {kw.get('lang_detector', LanguageDetector()).detected}",

    # Комнаты
    "rooms_status": lambda **kw: (kw.get("multithread") or MultiThreadNora()).get_rooms_sessions(),

    # Еда
    "food_order": lambda **kw: (kw.get("food") or FoodOrder()).parse_order(kw.get("text", "")),

    # Музыка
    "music_play": lambda **kw: (kw.get("music") or MusicController()).parse_command(kw.get("text", "")),
    "music_status": lambda **kw: (kw.get("music") or MusicController()).status(),

    # Календарь
    "calendar": lambda **kw: (kw.get("calendar") or CalendarService()).format_upcoming(1),
    "calendar_add": lambda **kw: (kw.get("calendar") or CalendarService()).add_event(kw.get("text", "")),

    # Чтение вслух
    "read_aloud": lambda **kw: (kw.get("readaloud") or ReadAloud()).read(kw.get("text", "").replace("прочитай", "").replace("почитай", "").strip()),

    # Экстренный вызов
    "emergency": lambda **kw: (kw.get("emergency") or EmergencyCall()).trigger(kw.get("text", "помощь")),

    # Утренний дайджест
    "morning_digest": lambda **kw: (kw.get("digest") or MorningDigest()).generate(),

    # Бэкап
    "backup": lambda **kw: (kw.get("backup") or BackupManager()).run(),

    # Распознавание лиц
    "faces": lambda **kw: (kw.get("faces") or FaceRecognition()).snap_and_identify().get("people", "неизвестно"),

    # Circadian
    "circadian": lambda **kw: (kw.get("circadian") or CircadianLight()).apply(),

    # Предсказания
    "predict": lambda **kw: (kw.get("predictions") or Predictions()).predict_failures(),

    # Уровни доступа
    "access_list": lambda **kw: (kw.get("access") or AccessControl()).list_tiers(),
    "access_my": lambda **kw: (kw.get("access") or AccessControl()).what_can_i_do(
        (kw.get("access") or AccessControl()).get_user_tier()),
    "access_guest": lambda **kw: (kw.get("access") or AccessControl()).describe_tier(3),

    # ─── Cogito: внутренняя рефлексия ──────────────────────────
    # Раньше Cogito, LongTermMemory и DecisionEngine создавались в main(),
    # но не передавались в навыки — 219 строк кода были мертвыми.
    "reflect": lambda **kw: (
        (kw.get("cogito") or Cogito()).reflect()
        or "Пока не над чем рефлексировать — расскажите мне что-нибудь."
    ),
    "curious_question": lambda **kw: (
        (kw.get("cogito") or Cogito()).get_curious_question()
        or "Мне пока нечего у вас спросить."
    ),
    "self_knowledge": lambda **kw: (
        (kw.get("cogito") or Cogito()).know_what_i_know()
    ),

    # ─── Долговременная память: поиск по прошлым диалогам ─────
    # Запрос очищается от служебных слов: иначе поиск по «что я говорил про сон»
    # искал бы подстроку «что я говорил про сон», которой в памяти нет.
    "memory_search": lambda **kw: (
        (kw.get("memory") or LongTermMemory()).format_search(
            _strip_search_trigger(kw.get("text", "")))
    ),
    "memory_summary": lambda **kw: (
        (kw.get("memory") or LongTermMemory()).summarize()
    ),

    # ─── DecisionEngine: цели и планы ─────────────────────────
    "set_goal": lambda **kw: _set_goal_text(kw.get("decide"), kw.get("text", "")),
    "goals_list": lambda **kw: _format_goals(
        (kw.get("decide") or DecisionEngine()).get_active_goals()),
    "plan_today": lambda **kw: (kw.get("decide") or DecisionEngine()).format_plan(),
}


def load_custom_skills():
    """Подключает пользовательские навыки (функции skill_*).

    Модуль ищется в двух местах: system/custom_actions.py ( штатные
    навыки проекта) и custom_actions.py рядом с навыками пользователя.
    Раньше был только `import custom_actions` без указания пакета, поэтому
    после разделения файлов по папкам импорт всегда падал, а `except
    ImportError: pass` глотал это молча — 19 навыков были недоступны.
    """
    module = None
    for name in ("system.custom_actions", "custom_actions"):
        try:
            module = importlib.import_module(name)
            break
        except ImportError:
            continue

    if module is None:
        log.info("Пользовательские навыки не найдены")
        return

    loaded = 0
    for name in dir(module):
        if not name.startswith("skill_"):
            continue
        func = getattr(module, name)
        if not callable(func):
            continue
        SKILL_REGISTRY[name.replace("skill_", "")] = func
        loaded += 1
    log.info("Загружено пользовательских навыков: %d", loaded)
