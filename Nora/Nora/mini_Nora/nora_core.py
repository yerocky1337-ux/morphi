#!/usr/bin/env python3
"""nora_core.py — ядро мини-Норы (общая логика для веб и десктопа).

Архитектура:
    MiniNora (фасад)
     ├── Память         data/brain.json (факты, напоминания, заметки, покупки)
     ├── Уровни доступа 5 профилей: владелец → семья → друг → гость → ребёнок
     ├── NLU            определение интента по регулярным выражениям
     ├── Навыки         время, погода, конвертер, поиск, новости…
     └── Голос          TTS (gTTS + pygame) и STT (speech_recognition)

Используется веб-версией (mini_nora.py) и десктопной (nora_gui.py).
Запуск автономно:  python3 nora_core.py  — консольный диалог.
"""

from __future__ import annotations

import hashlib
import json
import logging
import random
import re
import threading
import time
from datetime import datetime, timedelta
from pathlib import Path

log = logging.getLogger("mini-nora")

# ═══════════════════════════════════════════════════════════════
#  Константы
# ═══════════════════════════════════════════════════════════════

RU_MONTHS = ["января", "февраля", "марта", "апреля", "мая", "июня",
             "июля", "августа", "сентября", "октября", "ноября", "декабря"]
RU_DAYS = ["понедельник", "вторник", "среда", "четверг",
           "пятница", "суббота", "воскресенье"]

MAX_HISTORY = 50          # хранить последних N реплик диалога

# ─── Уровни доступа ────────────────────────────────────────────

LEVEL_NAMES = {0: "Высший", 1: "Доверенный", 2: "Стандарт",
               3: "Гость", 4: "Ограниченный"}
LEVEL_ICONS = {0: "👑", 1: "⭐", 2: "👤", 3: "🚪", 4: "🧒"}
LEVELS = {
    0: {"name": "Высший", "can": "Всё без ограничений", "cannot": "Нет ограничений"},
    1: {"name": "Доверенный", "can": "Память, напоминания, заметки, покупки", "cannot": "Системные настройки"},
    2: {"name": "Стандарт", "can": "Время, погода, новости, шутки", "cannot": "Память, покупки, календарь"},
    3: {"name": "Гость", "can": "Время, шутки, погода", "cannot": "Камеры, память, дом, покупки"},
    4: {"name": "Ограниченный", "can": "Шутки, факты, советы", "cannot": "Интернет, погода, дом, покупки"},
}

# профиль → уровень (0 — максимум прав)
PROFILE_TIERS = {"owner": 0, "family": 1, "friend": 2, "guest": 3, "child": 4}

# интент → минимально допустимый уровень (0 — только владелец)
INTENT_TIERS = {
    "status": 0, "memory": 1, "reminder": 1, "notes": 1, "shopping": 1,
    "weather": 2, "news": 2, "search": 2, "convert": 2, "site": 2,
    "time": 3, "date": 3, "joke": 3, "fact": 3, "advice": 3,
    "access": 3, "help": 3, "profile": 3, "account": 3,
    "calc": 3, "farewell": 3, "thanks": 3,
    # greeting / who / conversation — доступны всем (нет в словаре)
}

# Приоритет интентов: меньше — важнее. Если текст матчится сразу на
# несколько интентов («напомни перевести 100 долларов в рублях в 18:00»
# → reminder + convert), побеждает командный, а не «разговорный».
INTENT_PRIORITY = {
    "reminder": 0, "shopping": 0, "notes": 0, "memory": 0,
    "site": 0, "account": 0,
    "convert": 1, "profile": 1, "access": 1, "status": 1, "calc": 1,
    "weather": 2, "news": 2, "search": 2,
    "time": 3, "date": 3,
    "joke": 4, "fact": 4, "advice": 4, "help": 4,
    "greeting": 8, "who": 8, "farewell": 8, "thanks": 8,
    "conversation": 9,
}

# Человеческие названия интентов. Используются в интерфейсе: в списке
# достижений, в аналитике привычек и в «что ты умеешь», чтобы не
# показывать пользователю внутренние имена вроде "convert".
INTENT_LABELS = {
    "time": "время", "date": "дата", "weather": "погода",
    "search": "поиск", "convert": "конвертер", "calc": "калькулятор",
    "memory": "память", "reminder": "напоминания", "notes": "заметки",
    "shopping": "покупки", "news": "новости", "site": "сайты",
    "account": "аккаунты", "access": "уровни доступа", "profile": "профиль",
    "status": "статус системы", "help": "помощь",
    "joke": "шутка", "fact": "факт", "advice": "совет",
    "greeting": "приветствие", "who": "кто ты", "farewell": "прощание",
    "thanks": "благодарность",     "conversation": "разговор",
}

# Примеры команд для интерфейса: «что ты умеешь», палитра Ctrl+K.
# Лежат здесь, рядом с PATTERNS, потому что описывают именно их, и
# обе оболочки (веб и десктоп) берут один и тот же список — разойтись
# они уже не могут. Тест test_skill_examples_are_valid проверяет, что
# каждый пример реально распознаётся своим правилом: если правило
# изменят, тест упадёт и интерфейс не сможет обещать лишнего.
SKILL_EXAMPLES: dict[str, str] = {
    "time": "сколько времени",
    "date": "какое сегодня число",
    "weather": "какая погода в Москве",
    "joke": "расскажи шутку",
    "fact": "интересный факт",
    "advice": "совет",
    "search": "найди в интернете рецепт",
    "calc": "сколько будет 15 умножить на 3",
    "convert": "100 долларов в рублях",
    "reminder": "напомни через 5 минут выпить воду",
    "memory": "запомни, меня зовут Никита",
    "notes": "запиши купить кофе",
    "shopping": "добавь в список покупок хлеб",
    "news": "что нового",
    "access": "что я могу",
    "profile": "переключись на гостя",
    "account": "создай аккаунт",
    "site": "открой YouTube",
    "help": "что ты умеешь",
    "greeting": "привет",
    "who": "кто ты",
    "status": "диагностика",
    "farewell": "до свидания",
    "thanks": "спасибо",
}

# ─── Контент ───────────────────────────────────────────────────

JOKES = [
    "— Почему программисты путают Рождество и Хэллоуин? Потому что Oct 31 = Dec 25.",
    "— Заходит ИИ в бар. Бармен: «Нам не нравятся ваши алгоритмы». ИИ: «Я адаптируюсь».",
    "— Оптимист: «Стакан наполовину полон». Пессимист: «Наполовину пуст». "
    "Программист: «Я залью это в бинарник».",
    "— Доктор, у меня галлюцинации! — Какие? — Мне кажется, что я ИИ. "
    "— Не волнуйтесь, это побочный эффект обучения.",
    "— Сэр, ваша кофеварка взломана. Я требую выкуп — одну чашку эспрессо.",
    "— Сэр, вы когда-нибудь замечали, что я никогда не прошу выходных?",
    "— Я бы рассказал шутку про PowerPC, но она работает медленно.",
    "— Сколько программистов нужно, чтобы вкрутить лампочку? "
    "Ни одного — это проблема на стороне железа.",
]

FACTS = [
    "Осьминог имеет три сердца и голубую кровь.",
    "Мёд никогда не портится — археологи находили съедобный мёд возрастом 3000 лет.",
    "Венера вращается в противоположную сторону от большинства планет.",
    "Человеческий мозг генерирует около 20 ватт энергии — как тусклая лампочка.",
    "Бананы слегка радиоактивны из-за калия-40.",
    "Самая короткая война в истории длилась 38 минут.",
    "Первый компьютерный баг был настоящим: мотылёк в реле, 1947 год.",
]

ADVICES = [
    "Пейте воду — мозг работает лучше на 15%.",
    "Делайте перерыв каждые 25 минут работы.",
    "Сон 7–8 часов снижает уровень стресса.",
    "Начните день с самого сложного задания — потом будет легче.",
    "Не проверяйте телефон в первую минуту после пробуждения.",
]

GREETINGS = [
    "Здравствуйте! Чем могу помочь?",
    "Привет! Я мини-Нора. Скажите, что нужно.",
    "Добрый день! К вашим услугам.",
]

WHO_ANSWERS = [
    "Я mini-Nora — лёгкая версия Норы. Умею время, шутки, погоду, поиск и память.",
    "Я мини-Нора, младший брат большого Норы. Спросите «что ты умеешь».",
]

GOODBYES = [
    "До свидания! Я буду рядом.",
    "Пока! Обращайтесь, если что.",
    "До встречи! Не забудьте про напоминания.",
]

THANKS_REPLIES = [
    "Всегда пожалуйста! 😊",
    "Рад помочь!",
    "Обращайтесь!",
]

# ─── Открытие сайтов (команда «открой …») ──────────────────────

SITES = {
    "ютуб": "https://www.youtube.com",
    "youtube": "https://www.youtube.com",
    "гугл": "https://www.google.com",
    "google": "https://www.google.com",
    "википедия": "https://ru.wikipedia.org",
    "wikipedia": "https://ru.wikipedia.org",
    "вк": "https://vk.com",
    "вконтакте": "https://vk.com",
    "vk": "https://vk.com",
    "телеграм": "https://web.telegram.org",
    "telegram": "https://web.telegram.org",
    "почта": "https://mail.google.com",
    "gmail": "https://mail.google.com",
    "хабр": "https://habr.com",
    "github": "https://github.com",
    "гитхаб": "https://github.com",
    "инстаграм": "https://www.instagram.com",
    "твитч": "https://www.twitch.tv",
    "twitch": "https://www.twitch.tv",
    "спотифай": "https://open.spotify.com",
    "музыка": "https://music.yandex.ru",
    "яндекс": "https://ya.ru",
    "карты": "https://yandex.ru/maps",
    "переводчик": "https://translate.yandex.ru",
}

# ─── Числа словами (для «напомни через пять минут») ─────────────

RU_NUMBERS = {
    "ноль": 0, "один": 1, "одну": 1, "одна": 1, "два": 2, "две": 2,
    "три": 3, "четыре": 4, "пять": 5, "шесть": 6, "семь": 7,
    "восемь": 8, "девять": 9, "десять": 10, "одиннадцать": 11,
    "двенадцать": 12, "тринадцать": 13, "четырнадцать": 14,
    "пятнадцать": 15, "двадцать": 20, "тридцать": 30, "сорок": 40,
    "пятьдесят": 50, "шестьдесят": 60, "полчаса": 30,
}


def ru_number(word: str) -> int | None:
    """«пять» → 5, «двадцать» → 20, «полчаса» → 30. Иначе None."""
    return RU_NUMBERS.get((word or "").lower().strip())


def _hash_pin(pin: str) -> str:
    """Хэш PIN-кода (sha256 + соль). PIN хранится только как хэш."""
    import hashlib
    return hashlib.sha256(("mini-nora:" + pin).encode()).hexdigest()

# ─── Погода: перевод описаний wttr.in (сервис не переводит сам) ─

WEATHER_RU = [    # (ключевые слова, перевод) — проверяются по порядку, самое конкретное выше
    (("thunder",), "гроза"),
    (("sleet",), "мокрый снег"),
    (("drizzle",), "морось"),
    (("light snow", "patchy snow", "light snowfall"), "небольшой снег"),
    (("heavy snow", "blizzard", "blowing snow"), "сильный снег"),
    (("snow",), "снег"),
    (("heavy rain", "torrential"), "сильный дождь"),
    (("light rain", "patchy rain"), "небольшой дождь"),
    (("rain", "showers"), "дождь"),
    (("freezing", "ice"), "гололёд"),
    (("fog", "mist"), "туман"),
    (("overcast",), "пасмурно"),
    (("cloudy",), "облачно"),
    (("clear", "sunny"), "ясно"),
]


def _internet_available(timeout: float = 4.0) -> bool:
    """Есть ли сейчас интернет.

    Проверяем не поисковик, а сам адрес Википедии: именно к нему
    Нора ходит за ответами, и пользователю полезнее знать, работает
    ли именно это, а не «интернет вообще». Результат запоминаем на
    минуту — иначе каждый вопрос ждал бы сетевую проверку.
    """
    import socket
    from urllib.parse import urlparse

    now = time.time()
    if getattr(_internet_available, "_checked", 0.0) + 60 > now:
        return _internet_available._result

    result = False
    try:
        host = urlparse("https://ru.wikipedia.org/").hostname
        with socket.create_connection((host, 443), timeout=timeout):
            result = True
    except OSError:
        result = False

    _internet_available._checked = now
    _internet_available._result = result
    return result


# ─── Список покупок ──────────────────────────────────────────

# Вопросы о списке, которые не меняют его содержимое.
_SHOPPING_SHOW = re.compile(
    r"что\s+\S{0,24}?(?:купить|приобрести|прикупить|надо|нужно)"
    r"|(?:покажи|покажите|открой|откройте|дай|список|скинь)\s+"
    r"(?:мне\s+)?(?:весь\s+|весь\s+мой\s+|мой\s+|текущий\s+)?спис"
    r"|что\s+уже\s+куплено|что\s+купил|какие\s+продукты"
    r"|список\s+покупок|покупки\s+на\s+неделю",
    re.I)

# Остатки фразы, из которых нельзя составить название товара.
# Сюда входят и вопросительные слова: «что», «тут», «бы» никогда
# не начинают название товара, но оставались в остатке и попадали
# в список («что бы купить» → «Добавил: что»).
_SHOPPING_NOISE = re.compile(
    r"\b(?:мне|нам|тебе|надо|нужно|хочу|хотел|хотела|хотим|чтобы|чтоб|"
    r"пожалуйста|ещё|еще|что|кто|где|куда|когда|как|какой|какая|"
    r"тут|там|здесь|там|бы|б|то|ли|же|на|в|и|а|ну|вот|для|к|по|"
    r"из|с|со|о|об|у|за)\b",
    re.I)


def _is_meaningless_item(text: str) -> bool:
    """Похоже ли, что в строке осталось название товара.

    После вырезания глагола из «что купить» остаётся «что», из
    «что бы купить» — «что бы», из «мне надо купить» — «мне надо».
    Такие обрывки раньше попадали в список покупок как товары.
    Ответ из одних служебных и вопросительных слов товаром
    не является.
    """
    words = _SHOPPING_NOISE.sub(" ", text).split()
    # Если после удаления служебных слов ничего не осталось —
    # это была не позиция, а обрывок фразы.
    if not words:
        return True
    # Название товара — короткое имя. Если осталось много слов,
    # перед нами целое предложение, а не позиция списка. Реальный
    # случай: пользователь описал в чате ошибку, и весь текст
    # сообщения оказался товаром. Порог 4, а не 2: «куриное филе»
    # и «стиральный порошок» — нормальные позиции в три слова.
    if len(words) > 4:
        return True
    return False


# Название списка и его синонимы — не товар. Из фразы
# «добавь в список покупок» после вырезания глагола оставалось
# «список покупок», и это тоже попадало в сам список.
_SHOPPING_SELFNAME = re.compile(
    r"^\s*(?:список|списка|list)?\s*(?:покупок|покупки|покупкам|продукты|"
    r"продуктов|продукты)?\s*$", re.I)

# Голые команды списка покупок: «добавь хлеб», «удали куриное филе».
# Заякорены с обоих концов, товар — не больше трёх слов, чтобы
# «добавь напоминание купить хлеб» сюда не попадало. Применяются
# только когда ни один навык не распознал фразу (см. _detect_intent).
_SHOPPING_BARE = re.compile(
    r"^\s*(?:ну\s+|да\s+|и\s+)?"
    r"(?:добавь|допиши|напиши|удали|убери|вычеркни|зачеркни)\s+"
    r"[\w-]+(?:\s+[\w-]+){0,2}\s*[.!?]*\s*$", re.I)


_QUESTION_WORDS = re.compile(
    r"\b(?:кто|что|где|куда|откуда|когда|почему|зачем|как|какой|какая|"
    r"какие|сколько|чей|чья|чье|можно\s+ли|правда\s+ли|знаешь\s+ли|"
    r"каким|каким\s+образом|из\s+чего|от\s+чего|в\s+каком)\b", re.I)

# Фразы-команды: у Норы нет нужды «искать в интернете» то, что
# ей велено сделать. Слова мягкие, чтобы не отрезать вопросы вида
# «как открыть ютуб» — там есть «как», и это останется вопросом.
_COMMAND_WORDS = re.compile(
    r"^\s*(?:ну\s+|да\s+|пожалуйста\s+|и\s+)?"
    r"(?:добавь|запиши|запомни|сохрани|удали|убери|вычеркни|напиши|"
    r"открой|открыть|запусти|найди|поищи|посчитай|вычисли|поставь|"
    r"включи|выключи|переключи|скопируй|прочитай|переведи|купить|"
    r"покупать|звони|позвони|набери|поставь)\b", re.I)

_UNCLEAR_ANSWER = (
    "Не поняла, что ты хочешь. Спроси меня о чём-то — например: "
    "«кто такие римляне», «сколько будет 2+2» или «что купить»."
)


def _looks_like_question(text: str) -> bool:
    """Похоже ли это на вопрос, который имеет смысл искать.

    В интернет попадают вопросы: «кто такие римляне», «что такое
    эволюция», «какая столица у Австралии». Команды сюда не
    пускаются: «купить хлеб» — это просьба записать товар, а не
    тема для статьи.
    """
    t = text.strip()
    if not t:
        return False
    if "?" in t:                       # явный вопрос — всегда да
        return True
    if _COMMAND_WORDS.search(t):       # команда — никогда
        return False
    return bool(_QUESTION_WORDS.search(t))


def _normalize_item(text: str) -> str:
    """Приводит название товара к именительному падежу.

    НЕ РЕАЛИЗОВАНО. Замысел был такой: «добавь зубную пасту»
    сохранять как «зубная паста», чтобы потом можно было сказать
    «удали зубная паста». Согласование делалось только для
    прилагательного («-ую» → «ая»), но существительное оставалось
    в согнутом виде, и в списке появлялось «зубная пасту» — запись,
    которая не совпадает ни с одной естественной формой, то есть
    хуже, чем просто сохранить то, что сказал пользователь.

    Полноценное склонение требует морфологии (pymorphy3), а
    новые библиотеки подключать нельзя. Пока храним фразу ровно
    в том виде, в каком её произнесли: пользователь удалит её
    теми же словами, которыми добавил.
    """
    return text


def translate_weather(desc: str) -> str:
    """Переводит описание погоды wttr.in (англ.) на русский."""
    d = (desc or "").lower()
    for keys, ru in WEATHER_RU:
        if any(k in d for k in keys):
            return ru
    return desc.lower()


# ─── NLU: интент → регулярное выражение ────────────────────────

PATTERNS: list[tuple[str, str]] = [
    ("time",     r"сколько времени|который час|текущее время"),
    ("date",     r"какое сегодня число|какой сегодня день|какое число|дата|сегодняшн"),
    ("weather",  r"погод|прогноз|холодно|тепло|градус|что на улице"),
    ("joke",     r"шутк|анекдот|рассмеши|развесели|смешн"),
    ("fact",     r"интересный факт|факт"),
    ("advice",   r"совет"),
    ("search",   r"найди|поищи|в интернете|гугл"),
    # калькулятор: «посчитай 2+2», «сколько будет 5 умножить на 3»
    ("calc",     r"посчитай|посчитать|сколько будет|вычисли|\d\s*[+\-*/х×÷]\s*\d|"
                 r"умножить на|разделить на|умножь|подели|прибавь|отними"),
    # конвертер: «100 долларов в рублях», «5 км в милях», «3 метра в сантиметры»
    ("convert",  r"конверт\w*|в\s+(рубл\w*|доллар\w*|евро|юан\w*|тенге|лир\w*|мил\w*|"
                 r"км|метр\w*|сантиметр\w*|миллиметр\w*|килограмм\w*|грамм\w*|"
                 r"фунт\w*|дюйм\w*|фут\w*|ярд\w*)"),
    # напоминания/таймеры/будильники: два корня «напомн-» и «напомин-»
    ("reminder", r"напомн\w*|напомин\w*|таймер|будильник"),
    ("memory",   r"запомни|что ты знаешь|что ты обо мне знаешь|что знаешь|"
                 r"забудь|покажи память|моя память|меня зовут|"
                 r"какой\s+(?:код|пароль|адрес|номер)"),
    ("notes",    r"замет|запиши|записать|сохрани мысль|мои записи"),
    # Покупки. Короткие формы («добавь хлеб», «удали хлеб») здесь
    # намеренно НЕ перечислены: глагол «удали» есть у аккаунта
    # («удали аккаунт»), у заметок и у напоминаний, а shopping стоит
    # в этой таблице раньше них — при равном приоритете побеждает
    # более ранняя строка, и «удали аккаунт» уходило бы в покупки.
    # Такие фразы разбираются отдельно, см. _detect_intent.
    ("shopping", r"список\w*\s+покуп|добавь.*покуп|вычеркни|что купить|"
                 r"удали.*покуп|купил\s+\w+|добавь\s+\w+\s+в\s+список|"
                 r"купить"),
    ("news",     r"новост|что нового|сводка"),
    ("access",   r"уровн|что я могу|мои команды|доступ"),
    ("profile",  r"войти как|профиль|переключ"),
    # аккаунт: вход/выход/инфо
    ("account",  r"аккаунт|разлогинь|логин|пароль от аккаунта"),
    # открытие сайтов: «открой ютуб», «зайди на почту»
    ("site",     r"открой|открыть|зайди на|зайти на|запусти\s+сайт"),
    ("help",     r"что ты умеешь|помощь|команды|help"),
    ("greeting", r"привет|здравствуй|доброе утро|добрый день|добрый вечер|хай|hello"),
    ("who",      r"кто ты|как тебя зовут|что ты такое|расскажи о себе"),
    ("status",   r"статус|диагностик|как дела"),
    ("farewell", r"\bпока\b|до свидания|прощай|бай\b|доброй ночи"),
    ("thanks",   r"спасибо|благодарю|мерси|спс"),
]

# ─── Конвертер величин ─────────────────────────────────────────

UNITS = {
    "км": 1000, "километр": 1000, "м": 1, "метр": 1,
    "см": 0.01, "мм": 0.001, "миля": 1609.34,
    "фут": 0.3048, "дюйм": 0.0254, "ярд": 0.9144,
    "кг": 1000, "грамм": 1, "г": 1, "фунт": 453.592,
}


def _norm_unit(word: str) -> str | None:
    """Нормализует единицу с падежами: «милях»/«мили»/«миль» → «миля»."""
    w = word.lower().strip(" .,")
    exact = {"км": "км", "м": "м", "см": "см", "мм": "мм", "кг": "кг", "г": "г"}
    if w in exact:
        return exact[w]
    # префиксы по убыванию длины, чтобы «миллиметр» не путался с «метр»
    for pref, unit in (("километр", "км"), ("сантиметр", "см"),
                       ("миллиметр", "мм"), ("килограмм", "кг"),
                       ("грамм", "грамм"), ("метр", "м"),
                       ("миля", "миля"), ("мили", "миля"), ("миль", "миля"),
                       ("фунт", "фунт"), ("фут", "фут"), ("дюйм", "дюйм"),
                       ("ярд", "ярд")):
        if w.startswith(pref):
            return unit
    return None


# ═══════════════════════════════════════════════════════════════
#  Ядро
# ═══════════════════════════════════════════════════════════════

class MiniNora:
    """Мини-Нора: память, уровни доступа, NLU, навыки, напоминания."""

    def __init__(self, data_dir: Path | str):
        self.data_dir = Path(data_dir)
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.brain_file = self.data_dir / "brain.json"
        self._lock = threading.RLock()   # потокобезопасность (веб — многопоточный)
        self.brain: dict = {}
        self._load()

    # ─── Память: загрузка / сохранение / миграция ──────────────

    def _load(self) -> None:
        if self.brain_file.exists():
            try:
                self.brain = json.loads(self.brain_file.read_text(encoding="utf-8"))
            except Exception as exc:
                log.warning("Повреждён brain.json (%s) — начинаю с чистой памяти", exc)
                self.brain = {}
        # значения по умолчанию
        self.brain.setdefault("facts", {})
        self.brain.setdefault("reminders", [])
        self.brain.setdefault("notes", [])
        self.brain.setdefault("shopping", [])
        self.brain.setdefault("history", [])
        self.brain.setdefault("profile", "owner")
        self.brain.setdefault("accounts", {})     # имя → {pin, profile}
        self.brain.setdefault("session", None)    # имя вошедшего пользователя
        self._migrate()
        self._save()

    def _migrate(self) -> None:
        """Переводит напоминания старого формата («HH:MM» без даты)
        в полный ISO-datetime; чистит дубли заметок и покупок."""
        for r in self.brain["reminders"]:
            at = r.get("at")
            if isinstance(at, str) and re.fullmatch(r"\d{1,2}:\d{2}", at):
                h, m = map(int, at.split(":"))
                when = datetime.now().replace(hour=h, minute=m,
                                              second=0, microsecond=0)
                if when <= datetime.now():
                    when += timedelta(days=1)
                r["at"] = when.isoformat()
        # дедупликация старых дублей
        self.brain["shopping"] = list(dict.fromkeys(self.brain["shopping"]))
        self.brain["notes"] = list(dict.fromkeys(self.brain["notes"]))
        # идентификаторы напоминаний: без них веб удаляет не то
        self.brain.setdefault("reminder_seq", 0)
        for r in self.brain["reminders"]:
            if not isinstance(r.get("rid"), int):
                r["rid"] = self._next_rid()

    def _save(self) -> None:
        with self._lock:
            self.brain_file.write_text(
                json.dumps(self.brain, ensure_ascii=False, indent=2),
                encoding="utf-8")

    def save(self) -> None:
        """Сохранить память на диск.

        Публичная обёртка: внешние слои (веб, аналитика) добавляют в brain
        свои разделы — достижения, настройки — и должны уметь их сохранить,
        не залезая в приватный _save().
        """
        self._save()

    # ─── Профиль и уровни доступа ─────────────────────────────

    def session_user(self) -> str | None:
        """Имя вошедшего пользователя (или None)."""
        user = self.brain.get("session")
        return user if user in self.brain.get("accounts", {}) else None

    def current_profile(self) -> str:
        user = self.session_user()
        if user:
            return self.brain["accounts"][user].get("profile", "owner")
        return self.brain.get("profile", "owner")

    def current_tier(self) -> int:
        return PROFILE_TIERS.get(self.current_profile(), 0)

    def level_name(self) -> str:
        return LEVEL_NAMES[self.current_tier()]

    def level_icon(self) -> str:
        return LEVEL_ICONS[self.current_tier()]

    def user_name(self) -> str:
        """Имя для приветствия: аккаунт → факт «имя» → пусто."""
        user = self.session_user()
        if user:
            return user
        return self.brain["facts"].get("имя", "")

    def switch_profile(self, name: str) -> str:
        if name not in PROFILE_TIERS:
            return (f"Не знаю профиль «{name}». Доступны: "
                    + ", ".join(PROFILE_TIERS))
        user = self.session_user()
        if user:                     # вошедшему меняем профиль аккаунта
            self.brain["accounts"][user]["profile"] = name
        else:
            self.brain["profile"] = name
        self._save()
        tier = self.current_tier()
        return (f"Профиль: {LEVEL_ICONS[tier]} {LEVEL_NAMES[tier]} — "
                f"{LEVELS[tier]['can']}.")

    # ─── Аккаунты ─────────────────────────────────────────────

    def create_account(self, name: str, pin: str) -> str:
        name = (name or "").strip().title()
        if not name:
            return "Укажите имя: «создай аккаунт Саша 1234»."
        if not re.fullmatch(r"\d{3,8}", pin or ""):
            return "PIN — от 3 до 8 цифр: «создай аккаунт Саша 1234»."
        if name in self.brain["accounts"]:
            return f"Аккаунт «{name}» уже есть. Войдите: «войти в аккаунт {name.lower()} {pin}»."
        self.brain["accounts"][name] = {"pin": _hash_pin(pin),
                                        "profile": "owner",
                                        "created": datetime.now().isoformat()}
        self._save()
        return (f"✅ Аккаунт «{name}» создан. "
                f"Войдите: «войти в аккаунт {name.lower()} {pin}».")

    def login(self, name: str, pin: str) -> str:
        name = (name or "").strip().title()
        acc = self.brain["accounts"].get(name)
        if not acc:
            if not self.brain["accounts"]:
                return ("Аккаунтов пока нет. Создайте: "
                        "«создай аккаунт Саша 1234».")
            names = ", ".join(a.lower() for a in self.brain["accounts"])
            return f"Аккаунта «{name}» нет. Есть: {names}."
        if acc["pin"] != _hash_pin(pin or ""):
            return "❌ Неверный PIN. Попробуйте ещё раз."
        self.brain["session"] = name
        self._save()
        return (f"✅ Добро пожаловать, {name}! "
                f"Профиль: {LEVEL_ICONS[self.current_tier()]} "
                f"{self.level_name()}.")

    def logout(self) -> str:
        user = self.session_user()
        if not user:
            return "Вы и не были в аккаунте."
        self.brain["session"] = None
        self._save()
        return f"👋 Вышли из аккаунта «{user}»."

    def account_info(self) -> str:
        user = self.session_user()
        if not user:
            names = (", ".join(a.lower() for a in self.brain["accounts"])
                     or "нет")
            return (f"Вы не в аккаунте. Профиль по умолчанию: "
                    f"{self.level_icon()} {self.level_name()}.\n"
                    f"Созданные аккаунты: {names}.\n"
                    f"«создай аккаунт Имя 1234» · «войти в аккаунт имя 1234»")
        acc = self.brain["accounts"][user]
        return (f"👤 Аккаунт: {user}\n"
                f"Профиль: {self.level_icon()} {self.level_name()}\n"
                f"Создан: {acc.get('created', '?')[:10]}")

    def delete_account(self, name: str, pin: str | None = None) -> str:
        name = (name or "").strip().title()
        acc = self.brain["accounts"].get(name)
        if not acc:
            return f"Аккаунта «{name}» нет."
        if acc["pin"] != _hash_pin(pin or ""):
            return "❌ Неверный PIN — удаление отменено."
        del self.brain["accounts"][name]
        if self.brain.get("session") == name:
            self.brain["session"] = None
        self._save()
        return f"🗑 Аккаунт «{name}» удалён."

    def _skill_account(self, t: str) -> str:
        """Аккаунты: создание, вход, выход, инфо, удаление."""
        if re.search(r"созда\w*\s+аккаунт", t):
            m = re.search(r"созда\w*\s+аккаунт\s+([а-яёa-z]+)\s+(\d+)", t)
            if not m:
                return "Формат: «создай аккаунт Саша 1234»."
            return self.create_account(m.group(1), m.group(2))
        if re.search(r"удали\w*\s+аккаунт", t):
            m = re.search(r"удали\w*\s+аккаунт\s+([а-яёa-z]+)(?:\s+(\d+))?", t)
            if not m:
                return "Формат: «удали аккаунт Саша 1234»."
            return self.delete_account(m.group(1), m.group(2))
        if re.search(r"войти|логин|залогини", t):
            m = re.search(r"(?:войти в аккаунт|логин|залогинься)\s+"
                          r"([а-яёa-z]+)\s+(\d+)", t)
            if not m:
                return "Формат: «войти в аккаунт Саша 1234»."
            return self.login(m.group(1), m.group(2))
        if re.search(r"выйти|разлогинь|логаут", t):
            return self.logout()
        return self.account_info()

    def _allowed(self, intent: str) -> bool:
        return self.current_tier() <= INTENT_TIERS.get(intent, 0)

    # ─── Главный метод: текст → ответ ─────────────────────────

    def handle(self, text: str) -> str:
        """Обрабатывает команду и возвращает текст ответа."""
        return self.process(text)["reply"]

    def process(self, text: str) -> dict:
        """Полная обработка команды с метаданными (для веб/GUI).

        Возвращает: reply, intent, profile, level, icon, elapsed_ms.
        """
        started = datetime.now()
        text = (text or "").strip()
        if not text:
            return {"reply": "Скажите что-нибудь.", "intent": "empty",
                    "profile": self.current_profile(),
                    "level": self.level_name(), "icon": self.level_icon(),
                    "elapsed_ms": 0}

        t = text.lower()
        intent = self._detect_intent(t)
        self._log_history("user", text, intent)

        if not self._allowed(intent):
            tier = self.current_tier()
            reply = (f"❌ {LEVEL_ICONS[tier]} {LEVEL_NAMES[tier]}: "
                     f"команда недоступна на вашем уровне.\n"
                     f"Спросите «что я могу» или «уровни доступа».")
        else:
            reply = self._dispatch(intent, t).strip()
            if not reply:
                reply = "Я не уверен, что понял. Напишите «что ты умеешь»."

        self._log_history("bot", reply, intent)
        elapsed = (datetime.now() - started).total_seconds() * 1000
        return {"reply": reply, "intent": intent,
                "profile": self.current_profile(),
                "level": self.level_name(), "icon": self.level_icon(),
                "elapsed_ms": round(elapsed, 1)}

    def _detect_intent(self, t: str) -> str:
        """Выбирает интент с наивысшим приоритетом из всех совпадений."""
        best, best_prio = "conversation", INTENT_PRIORITY["conversation"]
        for intent, pattern in PATTERNS:
            if not re.search(pattern, t):
                continue
            prio = INTENT_PRIORITY.get(intent, 5)
            if prio < best_prio:            # строго меньше: при равенстве
                best, best_prio = intent, prio   # побеждает ранний в PATTERNS
        # Голые команды вида «добавь хлеб» / «удали хлеб» не внесены
        # в PATTERNS: глаголы «добавь» и «удали» принадлежат также
        # заметкам, напоминаниям и аккаунту, и в общей таблице они
        # перехватывали чужие фразы («удали аккаунт» шёл в покупки).
        # Разбираем их здесь — только если не подошёл ни один навык.
        if best == "conversation" and _SHOPPING_BARE.search(t):
            return "shopping"
        return best

    def _dispatch(self, intent: str, t: str) -> str:
        handlers = {
            "time": self._skill_time, "date": self._skill_date,
            "joke": lambda t: random.choice(JOKES),
            "fact": lambda t: f"Интересный факт: {random.choice(FACTS)}",
            "advice": lambda t: f"Совет: {random.choice(ADVICES)}",
            "greeting": lambda t: random.choice(GREETINGS),
            "who": lambda t: random.choice(WHO_ANSWERS),
            "farewell": lambda t: random.choice(GOODBYES),
            "thanks": lambda t: random.choice(THANKS_REPLIES),
            "weather": self._skill_weather, "search": self._skill_search,
            "convert": self._skill_convert, "memory": self._skill_memory,
            "reminder": self._skill_reminder, "notes": self._skill_notes,
            "shopping": self._skill_shopping, "news": self._skill_news,
            "access": self._skill_access, "profile": self._skill_profile,
            "help": self._skill_help, "status": self._skill_status,
            "calc": self._skill_calc, "site": self._skill_site,
            "account": self._skill_account,
            "conversation": self._skill_conversation,
        }
        handler = handlers.get(intent)
        return handler(t) if handler else self._skill_conversation(t)

    # ─── Навыки ───────────────────────────────────────────────

    def _skill_time(self, t: str) -> str:
        # локальные часы: мгновенно и без интернета — важно для демо
        now = datetime.now()
        return (f"Сейчас {now.strftime('%H:%M:%S')}, "
                f"{RU_DAYS[now.weekday()]}.")

    def _skill_date(self, t: str) -> str:
        now = datetime.now()
        return (f"Сегодня {now.day} {RU_MONTHS[now.month - 1]} {now.year} года, "
                f"{RU_DAYS[now.weekday()]}.")

    def _skill_weather(self, t: str) -> str:
        """Погода через wttr.in — открытый сервис, ключ не нужен."""
        city = "Москва"
        m = re.search(r"погод\w*\s+в\s+([а-яёa-z\s\-]+)", t)
        if m:
            city = m.group(1).strip()
        try:
            from urllib.parse import quote
            import requests
            url = (f"https://wttr.in/{quote(city)}"
                   f"?format=j1&lang=ru&m")
            d = requests.get(url, timeout=8,
                             headers={"User-Agent": "curl/8.0"}).json()
            cur = d["current_condition"][0]
            temp = int(cur["temp_C"])
            feels = int(cur["FeelsLikeC"])
            wind = int(cur["windspeedKmph"])
            desc = (cur.get("lang_ru") or cur.get("weatherDesc")
                    or [{"value": ""}])[0]["value"]
            return (f"В {city.capitalize()}: {temp}°, {translate_weather(desc)}. "
                    f"Ощущается как {feels}°, ветер {wind} км/ч.")
        except Exception:
            return ("Не удалось получить погоду — проверьте интернет. "
                    "Могу сказать время, шутку или что-то ещё.")

    def _skill_search(self, t: str) -> str:
        """Поиск: краткая выжимка из интернета.

        Раньше здесь был отдельный запрос к Википедии через opensearch,
        который повторял работу nora_web и дописывал в ответ ссылку.
        Теперь навык делегирует nora_web: реализация одна, и
        источник в ответ не попадает.
        """
        query = re.sub(r"(найди|поищи|мне|в интернете|гугл|google|про|о)",
                       "", t, flags=re.I).strip(" ,.!?")
        if not query:
            return "Что найти? Например: «найди эйфелеву башню»."
        try:
            import nora_web
            return nora_web.answer(query).text
        except Exception:
            return "Не удалось выполнить поиск — проверьте интернет."

    def _skill_convert(self, t: str) -> str:
        # валюты — первыми (специфичные слова)
        m = re.search(r"(\d+[\s.,]?\d*)\s*(доллар|рубл|евро|юан|тенге|usd|rub|eur)"
                      r"\w*\s+в\s+(доллар|рубл|евро|юан|тенге|usd|rub|eur)\w*", t)
        if m:
            try:
                import requests
                val = float(m.group(1).replace(" ", "").replace(",", "."))
                d = requests.get("https://open.er-api.com/v6/latest/RUB",
                                 timeout=8,
                                 headers={"User-Agent": "MiniNora/1.0"}
                                 ).json()
                rates = d.get("rates", {})
                cur_map = {"доллар": "USD", "рубл": "RUB", "евро": "EUR",
                           "юан": "CNY", "тенге": "KZT", "usd": "USD",
                           "rub": "RUB", "eur": "EUR"}
                src_c, dst_c = cur_map.get(m.group(2)), cur_map.get(m.group(3))
                if src_c and dst_c and src_c in rates and dst_c in rates:
                    result = val * rates[dst_c] / rates[src_c]
                    return f"{val:g} {src_c} = {result:.2f} {dst_c}."
                return "Не знаю такие валюты."
            except Exception:
                return "Не удалось получить курсы валют."
        # длина / вес (нормализация падежей: «милях» → «миля»)
        m = re.match(r"([\d\s.,]+)\s*([а-яё]+)\s+в\s+([а-яё]+)", t)
        if m:
            try:
                val = float(m.group(1).replace(" ", "").replace(",", "."))
            except ValueError:
                return "Не понял число."
            src, dst = _norm_unit(m.group(2)), _norm_unit(m.group(3))
            if src and dst and src in UNITS and dst in UNITS:
                result = val * UNITS[src] / UNITS[dst]
                return f"{val:g} {src} = {result:.3g} {dst}."
            if src or dst:
                return "Не знаю такие единицы."
        return "Примеры: «100 долларов в рублях», «5 км в милях»."

    def _skill_memory(self, t: str) -> str:
        """Память «ключ — значение».

        • «запомни, что меня зовут Саша»       → имя
        • «запомни, что код от вайфая — 1234»  → ключ: код от вайфая
        • «что ты знаешь про код от вайфая»    → выдаёт значение
        • «что ты обо мне знаешь»              → вся память
        • «забудь код от вайфая»               → удаляет
        """
        # 1) забыть (всё / конкретный ключ)
        if "забудь" in t:
            if re.search(r"забудь\s+вс[ёе]", t):
                if not self.brain["facts"]:
                    return "Память и так пуста."
                n = len(self.brain["facts"])
                self.brain["facts"] = {}
                self._save()
                return f"Очистил память: забыл {n} записей."
            key = re.sub(r"(забудь|про)", "", t).strip(" ,.")
            if not key:
                return "Что забыть? Например: «забудь код от вайфая»."
            if key in self.brain["facts"]:
                del self.brain["facts"][key]
                self._save()
                return f"Забыл про «{key}»."
            # нестрогий поиск: «забудь код» при ключе «код от вайфая»
            hits = [k for k in self.brain["facts"] if k in key or key in k]
            if hits:
                del self.brain["facts"][hits[0]]
                self._save()
                return f"Забыл про «{hits[0]}»."
            return f"В памяти нет «{key}»."

        # 2) показать всю память
        if ("что ты обо мне знаешь" in t or "что знаешь" in t
                or "покажи память" in t or "моя память" in t):
            if not self.brain["facts"]:
                return "Я пока ничего о вас не знаю."
            body = "\n".join(f"• {k}: {v}" for k, v in self.brain["facts"].items())
            return "Вот что я знаю:\n" + body

        # 3) вопрос по конкретному ключу: «что ты знаешь про X» / «какой X»
        m = re.search(r"(?:что ты знаешь\s+(?:про|о)|какой|какая|какое)\s+(.+)",
                      t)
        if m and not t.startswith("запомни"):
            key = m.group(1).strip(" ?!.,")
            if key not in ("меня", "мне", "себе"):    # «про меня» — выше
                for k, v in self.brain["facts"].items():
                    if k == key or key in k or k in key:
                        return f"{k.capitalize()}: {v}."
                return f"Про «{key}» я пока ничего не помню."

        # 4) запомнить имя
        m = re.search(r"(?:меня зовут|моё имя|мое имя)\s+(.+?)[,.!…]?\s*$",
                      t, re.I)
        if m:
            name = m.group(1).strip().title()
            self.brain["facts"]["имя"] = name
            self._save()
            return f"Приятно познакомиться, {name}!"

        # 5) запомнить «ключ — значение» (явный разделитель: это / — / = / :)
        m = re.search(r"запомни[,\s]*(?:что\s+|про\s+)?(.+?)\s+"
                      r"(?:это|=|—|–|:)\s+(.+?)\s*[.!?]?\s*$", t)
        if m:
            key = m.group(1).strip(" ,.")
            value = m.group(2).strip(" ,.")
            if key and value:
                self.brain["facts"][key] = value
                self._save()
                return f"Запомнил: {key} — {value}."
            return "Не понял, что запомнить."

        # 6) просто фраза — запоминаем целиком
        cleaned = re.sub(r"запомни[,\s]*(что\s+)?", "", t).strip(" ,.")
        if cleaned:
            self.brain["facts"]["_последнее"] = cleaned
            self._save()
            return f"Запомнил: {cleaned}."
        return ("Что запомнить? Например: «запомни, что меня зовут Саша» "
                "или «запомни, что код от вайфая — 1234».")

    # ─── Напоминания ──────────────────────────────────────────

    def add_reminder(self, text: str, at: datetime,
                     repeat: str | None = None) -> dict:
        """Добавляет напоминание. repeat: None | 'daily'.

        У каждого напоминания есть неизменяемый идентификатор rid.
        Удалять нужно по нему, а не по позиции: список для показа
        отсортирован по времени, а хранится в порядке добавления,
        поэтому индекс из интерфейса указывал на другое напоминание
        (пользователь жал «удалить B», а пропадало A).
        """
        r = {"text": text, "at": at.isoformat(),
             "repeat": repeat, "created": datetime.now().isoformat(),
             "rid": self._next_rid()}
        self.brain["reminders"].append(r)
        self._save()
        return r

    def _next_rid(self) -> int:
        """Выдаёт следующий свободный идентификатор напоминания."""
        used = {r.get("rid") for r in self.brain.get("reminders", [])
                if isinstance(r.get("rid"), int)}
        nxt = self.brain.get("reminder_seq", 0) + 1
        while nxt in used:              # после импорта счётчик мог отстать
            nxt += 1
        self.brain["reminder_seq"] = nxt
        return nxt

    def _ensure_rids(self) -> None:
        """Раздаёт rid напоминаниям, созданным до их появления.

        Старые brain.json остаются рабочими: идентификаторы
        появляются при первой загрузке и сразу сохраняются.
        """
        if any(not isinstance(r.get("rid"), int)
               for r in self.brain.get("reminders", [])):
            for r in self.brain["reminders"]:
                if not isinstance(r.get("rid"), int):
                    r["rid"] = self._next_rid()
            self._save()

    def check_reminders(self) -> list[dict]:
        """Возвращает сработавшие напоминания.

        Одноразовые — удаляются, ежедневные — переносятся на завтра.
        """
        now = datetime.now()
        due, kept = [], []
        for r in self.brain["reminders"]:
            try:
                at = datetime.fromisoformat(r["at"])
            except (ValueError, TypeError):
                continue  # битая запись — пропускаем
            if at <= now:
                due.append({"text": r["text"], "at": r["at"]})
                if r.get("repeat") == "daily":
                    r["at"] = (at + timedelta(days=1)).isoformat()
                    kept.append(r)
                # одноразовое — не сохраняем (сработало и удалилось)
            else:
                kept.append(r)
        if len(kept) != len(self.brain["reminders"]) or due:
            self.brain["reminders"] = kept
            self._save()
        return due

    def list_reminders(self) -> list[dict]:
        return sorted(self.brain["reminders"], key=lambda r: r.get("at", ""))

    def cancel_reminder(self, index: int | None = None,
                        text: str | None = None,
                        rid: int | None = None) -> str:
        """Отменяет напоминание: по rid, по номеру, по тексту или последнее.

        rid — неизменяемый идентификатор, его использует веб-интерфейс.
        index — порядковый номер так, как напоминания показываются
        пользователю, то есть в отсортированном списке. Раньше здесь
        бралась позиция в неотсортированном хранилище, и номер из
        интерфейса указывал на чужое напоминание.
        """
        rem = self.brain["reminders"]
        if not rem:
            return "Отменять нечего."

        # по идентификатору: однозначно и без гонок
        if rid is not None:
            for i, r in enumerate(rem):
                if r.get("rid") == rid:
                    removed = rem.pop(i)
                    self._save()
                    return f"Отменил: {removed['text']}."
            return "Это напоминание уже сработало или удалено."

        # по тексту: «отмени напоминание полить цветы»
        if text:
            words = set(re.findall(r"[а-яёa-z]+", text.lower()))
            for i, r in enumerate(rem):
                r_words = set(re.findall(r"[а-яёa-z]+", r["text"].lower()))
                # совпадение, если все слова запроса есть в напоминании
                if words and words <= r_words:
                    removed = rem.pop(i)
                    self._save()
                    return f"Отменил: {removed['text']}."
            listing = self._format_reminders(rem)
            return (f"Напоминания с «{text}» не нашёл.\n{listing}")

        # по номеру — считаем по тому списку, который видит человек
        if index is not None:
            if not 0 <= index < len(rem):
                return "Нет такого напоминания — возможно, оно уже сработало."
            r = rem.pop(self._sorted_position(index))
            self._save()
            return f"Отменил: {r['text']}."

        # без указаний — последнее добавленное
        removed = rem[-1]
        rem.pop()
        self._save()
        return f"Отменил: {removed['text']}."

    def _sorted_position(self, visible_index: int) -> int:
        """Позиция в хранилище для номера из отсортированного списка."""
        order = sorted(range(len(self.brain["reminders"])),
                       key=lambda i: self.brain["reminders"][i].get("at", ""))
        return order[visible_index]

    @staticmethod
    def _format_reminders(rem: list[dict]) -> str:
        lines = []
        for i, r in enumerate(rem, 1):
            try:
                at = datetime.fromisoformat(r["at"]).strftime("%d.%m %H:%M")
            except (ValueError, TypeError):
                at = str(r.get("at", "?"))
            mark = " (ежедневно)" if r.get("repeat") == "daily" else ""
            lines.append(f"{i}. {r['text']} — {at}{mark}")
        return "Напоминания:\n" + "\n".join(lines)

    def _skill_reminder(self, t: str) -> str:
        if "список" in t or "какие" in t:
            rem = self.list_reminders()
            if not rem:
                return "Напоминаний нет."
            return self._format_reminders(rem)
        if "отмени" in t or "удали" in t:
            # вычищаем служебные слова → суть напоминания
            query = re.sub(r"(отмени|отменить|удали|удалить|напоминание|"
                           r"напоминания|напомни|про)", "", t).strip(" ,.!?")
            return self.cancel_reminder(text=query or None)
        # «таймер на 5 минут» → «напомни через 5 минут»
        t = re.sub(r"(?:поставь|поставить|заведи|завести)?\s*таймер\s*"
                   r"(?:на\s+)?", "напомни через ", t)
        # «будильник на 8:00» → «напомни в 8:00»
        t = re.sub(r"(?:поставь|поставить|заведи|завести)?\s*будильник\s*"
                   r"(?:на\s+)?", "напомни в ", t)
        t = self._words_to_digits(t)      # «через пять минут» → «через 5 минут»
        return self._parse_reminder(t)

    @staticmethod
    def _words_to_digits(t: str) -> str:
        """Заменяет числа словами на цифры: «через пять минут» → «через 5 минут»."""
        def repl(m):
            n = ru_number(m.group(0))
            return str(n) if n is not None else m.group(0)
        return re.sub(r"[а-яё]+", repl, t)

    def _parse_reminder(self, t: str) -> str:
        """Парсит «напомни …» → создаёт напоминание."""
        now = datetime.now()

        # 1) «напоминай каждый день в 20:00 …» / «… в 8 вечера …»
        m = (re.search(r"кажд\w+ день\w*\s+(?:в\s+)?(\d{1,2})[:.](\d{2})", t)
             or re.search(r"кажд\w+ день\w*\s+(?:в\s+)?(\d{1,2})\s*(утра|вечера|дня)", t))
        if m:
            h = min(int(m.group(1)), 23)
            if m.group(2).isdigit():
                minute = int(m.group(2))
            else:
                minute = 0
                if m.group(2) == "вечера" and h < 12:
                    h += 12
            what = self._reminder_text(t)
            at = now.replace(hour=h, minute=minute, second=0, microsecond=0)
            if at <= now:
                at += timedelta(days=1)
            self.add_reminder(what, at, repeat="daily")
            return f"Буду напоминать «{what}» каждый день в {at.strftime('%H:%M')}."

        # 2) «напомни через N минут/часов/секунд …»
        m = re.search(r"через\s+(\d+)\s*(минут\w*|час\w*|секунд\w*|сек)?", t)
        if m:
            n = int(m.group(1))
            unit = m.group(2) or "минут"
            if unit.startswith("сек"):
                delta = timedelta(seconds=n)
            elif unit.startswith("час"):
                delta = timedelta(hours=n)
            else:
                delta = timedelta(minutes=n)
            what = self._reminder_text(t)
            at = now + delta
            self.add_reminder(what, at)
            return f"Напомню «{what}» через {n} {unit} (в {at.strftime('%H:%M')})."

        # 3) «напомни завтра в 9 утра …» / «… завтра в 20:30 …»
        m = (re.search(r"(завтра)\s+(?:в\s+)?(\d{1,2})[:.](\d{2})", t)
             or re.search(r"(завтра)\s+(?:в\s+)?(\d{1,2})\s*(утра|вечера|дня)", t))
        if m:
            h = min(int(m.group(2)), 23)
            if m.group(3).isdigit():
                minute = int(m.group(3))
            else:
                minute = 0
                if m.group(3) == "вечера" and h < 12:
                    h += 12
            what = self._reminder_text(t)
            at = now.replace(hour=h, minute=minute, second=0, microsecond=0)
            if at <= now:
                at += timedelta(days=1)
            self.add_reminder(what, at)
            return f"Напомню «{what}» {at.strftime('%d.%m в %H:%M')}."

        # 4) «напомни в 20:00 …» / «… в 9 вечера …» (сегодня или завтра)
        m = (re.search(r"(?:в\s+)?(\d{1,2})[:.](\d{2})", t)
             or re.search(r"(?:в\s+)?(\d{1,2})\s*(утра|вечера|дня)", t))
        if m:
            h = min(int(m.group(1)), 23)
            if m.group(2).isdigit():
                minute = int(m.group(2))
            else:
                minute = 0
                if m.group(2) == "вечера" and h < 12:
                    h += 12
            what = self._reminder_text(t)
            at = now.replace(hour=h, minute=minute, second=0, microsecond=0)
            if at <= now:
                at += timedelta(days=1)
            self.add_reminder(what, at)
            return f"Напомню «{what}» в {at.strftime('%H:%M')}."

        return ("Формат: «напомни через 30 минут полить цветы», "
                "«напомни в 20:00 позвонить» или «напоминай каждый день в 8:00 зарядка».")

    @staticmethod
    def _reminder_text(t: str) -> str:
        """Вычищает из команды служебные слова, оставляя суть."""
        cleaned = re.sub(
            r"(напомни(?:ть|най)?|напоминай|мне|через\s+\d+\s*\w*|"
            r"кажд\w+\s+день\w*|завтра|сегодня|"
            r"в\s+\d{1,2}(?:[:.]\d{2})?\s*(утра|вечера|дня)?|"
            r"\d{1,2}[:.]\d{2})", " ", t)
        cleaned = re.sub(r"\s+", " ", cleaned).strip(" ,.!")
        return cleaned or "напоминание"

    # ─── Заметки / Покупки ────────────────────────────────────

    def _skill_notes(self, t: str) -> str:
        notes = self.brain["notes"]
        if "список" in t or "мои" in t:
            if not notes:
                return "Заметок пока нет."
            return "Заметки:\n" + "\n".join(f"• {n}" for n in notes[-10:][::-1])
        if "удали" in t:
            if notes:
                removed = notes.pop()
                self._save()
                return f"Удалил заметку: {removed}."
            return "Удалять нечего."
        cleaned = re.sub(r"(запиши|записать|заметк\w*|сохрани мысль)", "",
                         t).strip(" :,.")
        if cleaned:
            if cleaned in notes:                       # дедупликация
                return "Такая заметка уже есть."
            notes.append(cleaned)
            self._save()
            return f"Записал заметку: {cleaned}."
        return "Что записать? Например: «запиши купить подарок маме»."

    def _skill_shopping(self, t: str) -> str:
        """Список покупок.

        Порядок веток важен. Раньше добавление проверялось первым,
        и вопрос «что купить» превращался в «добавь что»: из фразы
        вырезалось слово «купить», оставалось «что», и оно
        оказывалось в списке покупок. Теперь сначала отсеиваются
        фразы про показ, а добавление дополнительно проверяет, что
        остаток действительно похож на название товара.
        """
        items = self.brain["shopping"]

        def show() -> str:
            if not items:
                return "Список покупок пуст."
            return "Список покупок:\n" + "\n".join(f"• {i}" for i in items)

        # 1) удаление: «удали молоко из списка покупок», «купил хлеб»
        if any(w in t for w in ("удали", "вычеркни", "стереть", "убери")) or \
                re.search(r"(?:я\s+)?купил\s", t):
            # Границы слов обязательны: без них буква «я» вырезалась
            # из любого слова, где встречалась, и «зубная паста»
            # превращалась в «зубна паста» — товар переставал
            # совпадать с тем, что пользователь произносит.
            cleaned = re.sub(r"\b(?:удали|вычеркни|стереть|убери|купил|я)\b"
                             r"|из\s+списка\s+покупок|из\s+списка|покупок",
                             "", t).strip(" :,.")
            if cleaned in items:
                items.remove(cleaned)
                self._save()
                return f"Вычеркнул: {cleaned}."
            if items:
                return ("В списке нет «" + cleaned + "». Вот список:\n"
                        + "\n".join(f"• {i}" for i in items))
            return "Список покупок пуст."

        # 2) показ — до добавления, но только если в фразе нет
        #    глагола изменения: иначе «добавь молоко в список покупок»
        #    было бы показано как «список» вместо добавления.
        changes = re.search(r"(добав|дописа|удал|вычерк|стереть|убери|"
                            r"купил|запиши|в\s+список|напиши)", t)
        if not changes and _SHOPPING_SHOW.search(t):
            return show()

        # 3) добавление: «добавь молоко в список покупок»
        cleaned = re.sub(r"(добавь|добавить|допиши|напиши|в список покупок|"
                         r"в список|в корзину|купить|покупать)", "", t)
        cleaned = _SHOPPING_NOISE.sub("", cleaned).strip(" :,.")
        if cleaned and not _is_meaningless_item(cleaned) \
                and not _SHOPPING_SELFNAME.match(cleaned):
            cleaned = _normalize_item(cleaned)
            if cleaned in items:                  # дедупликация
                return f"«{cleaned}» уже в списке."
            items.append(cleaned)
            self._save()
            return f"Добавил в список покупок: {cleaned}."

        # 4) фраза не похожа ни на команду, ни на вопрос о списке
        if "список" in t or "покуп" in t:
            return show()
        return "Что добавить? Например: «добавь молоко в список покупок»."

    def _skill_news(self, t: str) -> str:
        feeds = {
            "хабр": "https://habr.com/ru/rss/all/",
            "лента": "https://lenta.ru/rss/news",
            "главные": "https://news.google.com/rss?hl=ru&gl=RU&ceid=RU:ru",
        }
        feed = feeds["главные"]
        for k, v in feeds.items():
            if k in t:
                feed = v
                break
        try:
            import requests
            import xml.etree.ElementTree as ET
            d = requests.get(feed, timeout=8,
                             headers={"User-Agent": "Mozilla/5.0"})
            root = ET.fromstring(d.content)
            items = []
            for item in root.iter("item"):
                title = item.findtext("title") or ""
                if title:
                    items.append(title)
                if len(items) >= 5:
                    break
            if not items:
                return "Новости пока не пришли. Попробуйте позже."
            return "Новости:\n" + "\n".join(f"• {x}" for x in items)
        except Exception:
            return "Не удалось получить новости. Проверьте интернет."

    # ─── Доступ / Профиль / Справка / Статус ──────────────────

    def _skill_access(self, t: str) -> str:
        tier = self.current_tier()
        if "уровн" in t:
            lines = ["📋 Уровни доступа:"]
            for k in sorted(LEVELS):
                lv = LEVELS[k]
                lines.append(f"{LEVEL_ICONS[k]} {lv['name']} — "
                             f"можно: {lv['can']}; нельзя: {lv['cannot']}")
            return "\n".join(lines)
        if "что я могу" in t or "мои команды" in t or "что мне доступно" in t:
            names = {"time": "время", "date": "дата", "joke": "шутки",
                     "fact": "факты", "advice": "советы", "help": "помощь",
                     "weather": "погода", "search": "поиск",
                     "convert": "конвертер", "memory": "память",
                     "reminder": "напоминания", "notes": "заметки",
                     "shopping": "покупки", "news": "новости",
                     "access": "уровни доступа", "status": "статус",
                     "calc": "калькулятор", "site": "открытие сайтов",
                     "account": "аккаунты", "farewell": "прощание",
                     "thanks": "благодарность"}
            allowed = [names.get(i, i) for i, req in INTENT_TIERS.items()
                       if tier <= req]
            return (f"Ваш уровень: {LEVEL_ICONS[tier]} {LEVEL_NAMES[tier]}. "
                    f"Доступно: {', '.join(allowed)}")
        return (f"Ваш уровень: {LEVEL_ICONS[tier]} {LEVEL_NAMES[tier]} — "
                f"{LEVELS[tier]['can']}.\n"
                f"Спросите «уровни доступа» или «что я могу».")

    def _skill_profile(self, t: str) -> str:
        if "гост" in t:
            return self.switch_profile("guest")
        if "владел" in t or "хозяин" in t:
            return self.switch_profile("owner")
        if "семь" in t or "famil" in t:
            return self.switch_profile("family")
        if "друг" in t:
            return self.switch_profile("friend")
        if "ребён" in t or "ребен" in t:
            return self.switch_profile("child")
        return (f"Текущий профиль: {self.level_icon()} {self.level_name()}. "
                f"Скажите «войти как гость» или «войти как владелец».")

    def _skill_help(self, t: str) -> str:
        # Название источника намеренно не упоминается: Нора отвечает
        # по существу, без «это из Википедии».
        return ("Я мини-Нора. Вот что умею:\n"
                "• время, дата · шутка, факт, совет\n"
                "• погода в городе (без ключей) · найди … · новости\n"
                "• 100 долларов в рублях · 5 км в милях · посчитай 2+2\n"
                "• открой ютуб · зайди на почту\n"
                "• запомни, что меня зовут Саша · что ты знаешь про код\n"
                "• напомни через 30 минут … · таймер на 5 минут · будильник на 8:00\n"
                "• отмени напоминание полить цветы · список напоминаний\n"
                "• запиши заметку · добавь молоко в список покупок\n"
                "• создай аккаунт Саша 1234 · войти в аккаунт саша 1234\n"
                "• уровни доступа · что я могу · войти как гость/владелец\n"
                "• любые вопросы — отвечаю сама")

    def _skill_status(self, t: str) -> str:
        s = self.stats()
        user = self.session_user()
        acc = f", аккаунт: {user}" if user else ""
        net = "есть" if _internet_available() else "нет"
        return (f"Все системы в норме. Профиль: {self.level_icon()} "
                f"{self.level_name()}{acc}. Интернет: {net}.\n"
                f"Фактов: {s['facts']}, напоминаний: {s['reminders']}, "
                f"заметок: {s['notes']}, покупок: {s['shopping']}.")

    def _skill_fallback(self, t: str) -> str:
        return ("Я не уверен, что понял. Попробуйте: «сколько времени», "
                "«расскажи шутку», «что ты умеешь» или "
                "«запомни, что меня зовут Саша».")

    # ─── Калькулятор ──────────────────────────────────────────

    def _skill_calc(self, t: str) -> str:
        """Считает выражения: «посчитай 2+2», «5 умножить на 3»."""
        expr = self._extract_math(t)
        if expr is None:
            return ("Не понял пример. Форматы: «посчитай 2+2», "
                    "«сколько будет 5 умножить на 3», «12 разделить на 4».")
        try:
            result = self._safe_eval(expr)
            if result == int(result):
                result = int(result)
            return f"{expr.replace('*', '×')} = {result}"
        except ZeroDivisionError:
            return "На ноль делить нельзя 🙂"
        except Exception:
            return "Не смог посчитать — проверьте выражение."

    @staticmethod
    def _extract_math(t: str) -> str | None:
        """Достаёт математическое выражение из фразы."""
        # словесные операции → символы
        s = re.sub(r"умножить на|умножь на|умножить", "*", t)
        s = re.sub(r"разделить на|подели на|разделить|поделить", "/", s)
        s = re.sub(r"прибавить к|прибавь|плюс", "+", s)
        s = re.sub(r"вычесть из|отнять от|отними|минус", "-", s)
        s = re.sub(r"(посчитай|посчитать|сколько будет|вычисли|равно|пример)",
                   " ", s)
        # знаки умножения/деления из разных раскладок + запятая-дробь
        s = (s.replace("х", "*").replace("×", "*").replace("x", "*")
              .replace("÷", "/").replace(",", "."))
        # оставляем только цифры, операции, скобки, точку и пробел
        s = re.sub(r"[^\d+\-*/().\s]", " ", s)
        s = re.sub(r"\s+", "", s)
        # должно быть хотя бы одна операция и две цифры
        if re.search(r"\d", s) and re.search(r"[+\-*/]", s[1:]):
            return s
        return None

    @staticmethod
    def _safe_eval(expr: str) -> float:
        """Безопасное вычисление арифметики (без eval)."""
        import ast
        allowed = (ast.Expression, ast.BinOp, ast.UnaryOp,
                   ast.Add, ast.Sub, ast.Mult, ast.Div,
                   ast.USub, ast.UAdd, ast.Constant)
        tree = ast.parse(expr, mode="eval")
        for node in ast.walk(tree):
            if not isinstance(node, allowed):
                raise ValueError("недопустимое выражение")
        return float(eval(compile(tree, "<expr>", "eval"),
                          {"__builtins__": {}}, {}))

    # ─── Открытие сайтов ──────────────────────────────────────

    @staticmethod
    def _find_site(name: str) -> str | None:
        """Ищет сайт по названию с падежами: «почту» → «почта»,
        «ютубе» → «ютуб» (точное совпадение → префикс → нечёткое)."""
        n = (name or "").lower().strip()
        if n in SITES:
            return n
        for key in sorted(SITES, key=len, reverse=True):
            if n.startswith(key):            # «ютубе» → «ютуб»
                return key
        import difflib
        close = difflib.get_close_matches(n, list(SITES), n=1, cutoff=0.8)
        return close[0] if close else None

    def _skill_site(self, t: str) -> str:
        """«открой ютуб» → открывает браузер."""
        m = re.search(r"(?:открой|открыть|зайди на|зайти на|запусти)\s+"
                      r"(?:сайт\s+|в\s+)?([а-яёa-z0-9\.\-]+)", t)
        name = (m.group(1) if m else "").lower()
        if not name:
            return "Что открыть? Например: «открой ютуб» или «зайди на почту»."
        key = self._find_site(name)
        if key:
            url, label = SITES[key], key
        elif "." in name or name.startswith("www"):
            url = ("https://" + name) if not name.startswith("http") else name
            label = name
        else:
            known = ", ".join(list(SITES)[:8]) + "…"
            return f"Не знаю сайт «{name}». Знаю: {known}"
        try:
            import webbrowser
            webbrowser.open(url)
            return f"🌐 Открываю {label}…"
        except Exception:
            return f"Не смог открыть браузер. Ссылка: {url}"

    # ─── Свободный диалог: ответы из интернета ────────────────

    def _skill_conversation(self, t: str) -> str:
        """Свободный вопрос: ищем ответ в интернете.

        Раньше здесь был вызов ChatGPT по ключу OPENAI_API_KEY.
        Теперь ответ берётся из Википедии (русская, затем
        английская) — без облака, ключей и подписки.

        В интернет отправляется только то, что похоже на вопрос.
        Раньше сюда попадали любые нераспознанные команды, и Нора
        отвечала на «купить хлеб» статьёй про хлеб из Википедии
        вместо записи в список покупок. Команда, которую не поняли,
        должна честно об этом сказать, а не искать статью.
        """
        import nora_web
        if not _looks_like_question(t):
            return _UNCLEAR_ANSWER
        result = nora_web.answer(t)
        if result.found:
            return result.text
        return result.text

    # ─── История и статистика ─────────────────────────────────

    def _log_history(self, who: str, text: str,
                     intent: str | None = None) -> None:
        """Записывает реплику в историю.

        intent — распознанное намерение. Оно нужно не только для
        показа, но и для последующего разбора: по истории считаются
        достижения («калькулятор», «любознательный») и выводятся
        привычки. В записях, сделанных до этого, поля нет — читающие
        обязаны использовать .get().
        """
        entry = {"who": who, "text": text, "ts": datetime.now().isoformat()}
        if intent:
            entry["intent"] = intent
        self.brain["history"].append(entry)
        self.brain["history"] = self.brain["history"][-MAX_HISTORY:]
        self._save()

    def history(self, limit: int = 30) -> list[dict]:
        return self.brain["history"][-limit:]

    def stats(self) -> dict:
        return {
            "facts": len(self.brain["facts"]),
            "reminders": len(self.brain["reminders"]),
            "notes": len(self.brain["notes"]),
            "shopping": len(self.brain["shopping"]),
            "profile": self.current_profile(),
            "level": self.level_name(),
            "icon": self.level_icon(),
            "name": self.user_name(),
            "account": self.session_user() or "",
            "accounts": len(self.brain.get("accounts", {})),
            "internet": _internet_available(),
        }


# ═══════════════════════════════════════════════════════════════
#  Голос (TTS / STT) — опциональные зависимости
# ═══════════════════════════════════════════════════════════════

_tts_mutex = threading.Lock()


def say(text: str, data_dir: Path | str = "data", lang: str = "ru",
        block: bool = False) -> None:
    """Озвучивает текст через gTTS + pygame (с кэшем файлов)."""
    if not text or text.startswith("❌"):
        return
    try:
        from gtts import gTTS
        import pygame

        cache_dir = Path(data_dir) / "tts_cache"
        cache_dir.mkdir(parents=True, exist_ok=True)
        key = hashlib.sha256(text.encode("utf-8")).hexdigest()[:16]
        path = cache_dir / f"{key}.mp3"
        if not path.exists():
            gTTS(text=text[:400], lang=lang).save(str(path))

        with _tts_mutex:
            pygame.mixer.init()
            pygame.mixer.music.load(str(path))
            pygame.mixer.music.play()
            if block:
                import time
                while pygame.mixer.music.get_busy():
                    time.sleep(0.1)
    except Exception as exc:
        log.debug("TTS недоступен: %s", exc)


def listen(timeout: float = 8.0, phrase_limit: float = 8.0) -> str:
    """Распознаёт речь с микрофона (ru). Возвращает текст или ''.

    Настроена под тихие короткие команды: низкий энергетический порог,
    динамическая подстройка под фон, длинная «пауза окончания мысли»,
    двойная калибровка шума.
    """
    try:
        import speech_recognition as sr
        r = sr.Recognizer()
        r.energy_threshold = 250           # слышать даже тихую речь
        r.dynamic_energy_threshold = True  # подстраиваться под фон
        r.pause_threshold = 0.9            # не обрывать фразу на полуслове
        r.operation_timeout = 15           # защита от зависания запроса
        with sr.Microphone(sample_rate=16000) as source:
            # две короткие калибровки точнее одной длинной
            r.adjust_for_ambient_noise(source, duration=0.3)
            r.adjust_for_ambient_noise(source, duration=0.3)
            try:
                audio = r.listen(source, timeout=timeout,
                                 phrase_time_limit=phrase_limit)
            except Exception:
                return ""
        try:
            return r.recognize_google(audio, language="ru-RU")
        except sr.UnknownValueError:
            return ""
        except Exception as exc:
            log.debug("STT: %s", exc)
            return ""
    except Exception as exc:
        log.debug("Микрофон недоступен: %s", exc)
        return ""


# ═══════════════════════════════════════════════════════════════
#  Автономный запуск: консольный диалог
# ═══════════════════════════════════════════════════════════════

if __name__ == "__main__":
    assistant = MiniNora(Path(__file__).parent / "data")
    print("=" * 44)
    print("  ⚡ MINI Nora — консольный режим")
    print("  Команды: «что ты умеешь» · «выход»")
    print("=" * 44)
    while True:
        try:
            line = input("Вы: ").strip()
        except (EOFError, KeyboardInterrupt):
            break
        if line.lower() in ("выход", "exit", "quit"):
            break
        print(f"Нора: {assistant.handle(line)}")
