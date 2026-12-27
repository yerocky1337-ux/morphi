"""nora_analytics.py — аналитика поведения пользователя.

Это то, что отличает ассистента от калькулятора: Нора не просто отвечает,
а наблюдает. Модуль строит три вещи, которые интересно показать на сцене
конференции:

1. **Настроение** (`mood`) — по тексту реплик определяется эмоциональная
   окраска и ведётся её история. На фронтенде рисуется как sparkline:
   видно, как менялось настроение пользователя за неделю.

2. **Привычки** (`insights`) — из истории диалога выводятся закономерности:
   «вы просили напомнить о воде 12 раз, всегда утром», «чаще всего вы
   спрашиваете про погоду». Это честный подсчёт по фактам, а не выдумка.

3. **Достижения** (`achievements`) — геймификация, даёт повод пользователю
   исследовать возможности ассистента. Каждое достижение — проверяемое
   условие, а не флажок, который ставится вручную.

Модуль ничего не знает про HTTP и не трогает файлы: он получает данные и
возвращает выводы. Всё хранится в одном месте — brain.json, рядом с
остальной памятью, поэтому переносится вместе с пользователем.

Запуск отдельно:  python3 nora_analytics.py — показать демонстрацию.
"""

from __future__ import annotations

import json
import logging
import re
from collections import Counter
from datetime import datetime, timedelta
from typing import Any, Iterable

log = logging.getLogger("mini-nora.analytics")

# ═══════════════════════════════════════════════════════════════
#  Настроение
# ═══════════════════════════════════════════════════════════════

# Словари-маркеры с весами. Полярность: +1 — позитив, -1 — негатив.
MOOD_LEXICON: dict[str, float] = {
    # радость
    "отлично": 0.9, "super": 0.9, "супер": 0.9, "круто": 0.9, "класс": 0.8,
    "здорово": 0.8, "прекрасно": 0.9, "люблю": 0.8, "обожаю": 0.9,
    "нравится": 0.7, "спасибо": 0.7, "благодарю": 0.7, "радость": 0.9,
    "счастлив": 0.9, "ура": 0.8, "победа": 0.7, "получилось": 0.7,
    "работает": 0.6, "красиво": 0.7, "вкусно": 0.7, "успех": 0.8,
    # спокойствие
    "спокойно": 0.4, "нормально": 0.3, "ок": 0.3, "хорошо": 0.5,
    "понял": 0.3, "согласен": 0.3, "понял что": 0.3,
    # тревога
    "устал": -0.6, "устала": -0.6, "тяжело": -0.7, "сложно": -0.5,
    "не понимаю": -0.6, "не работает": -0.8, "сломалось": -0.8,
    "ошибка": -0.6, "проблема": -0.6, "беспокоит": -0.6, "волнуюсь": -0.6,
    "боюсь": -0.7, "страшно": -0.7, "дедлайн": -0.4, "проблемы": -0.6,
    # раздражение
    "бесит": -0.9, "раздражает": -0.8, "опять": -0.5, "достало": -0.8,
    "не надо": -0.6, "хватит": -0.7, "зря": -0.6, "почему ты": -0.4,
    "неверно": -0.7, "неправильно": -0.7, "глупо": -0.8, "разочарован": -0.8,
}

# Веса по времени суток: настроение меняется вместе с биоритмами,
# поэтому одна и та же фраза утром и ночью — разный сигнал.
_CIRCADIAN_WEIGHT = {
    range(0, 6): -0.1,     # ночь: бодрость не в счёт
    range(6, 12): 0.15,    # утро: бодрость
    range(12, 18): 0.0,    # день: нейтрально
    range(18, 23): 0.1,    # вечер: мягче
}

MOOD_LABELS = {
    0.5: ("отличное", "😄"),
    0.15: ("хорошее", "🙂"),
    -0.15: ("нейтральное", "😐"),
    -0.5: ("напряжённое", "😕"),
    -1.1: ("плохое", "😞"),
}


def _circadian_weight(hour: int) -> float:
    for hours, weight in _CIRCADIAN_WEIGHT.items():
        if hour in hours:
            return weight
    return 0.0


def score_text(text: str) -> float:
    """Оценка тональности текста: от -1.0 (плохо) до +1.0 (отлично).

    Считается по словарю-маркеру. Нейтральный текст даёт 0.0, поэтому
    пустой или нейтральный диалог не рисует ложных перепадов.
    """
    t = (text or "").lower()
    if not t.strip():
        return 0.0

    score, hits = 0.0, 0
    for word, weight in MOOD_LEXICON.items():
        # Границы слов: «не работает» должно ловить и «не работает»,
        # и «работает» — но не «отработать».
        if re.search(rf"(?<!\w){re.escape(word)}(?!\w)", t):
            score += weight
            hits += 1

    if not hits:
        return 0.0
    # Нормируем: несколько маркеров не должны уводить шкалу за пределы.
    return max(-1.0, min(1.0, score / max(2.0, hits ** 0.5)))


def mood_label(score: float) -> tuple[str, str]:
    """Человеческое название и иконка для численной оценки."""
    for threshold, (label, icon) in sorted(MOOD_LABELS.items(), reverse=True):
        if score >= threshold:
            return label, icon
    return "неизвестно", "❔"


# ═══════════════════════════════════════════════════════════════
#  Достижения
# ═══════════════════════════════════════════════════════════════

# Каждое достижение — чистая функция от накопленной статистики.
# Так условие нельзя «включить» руками: прогресс считается из истории.
ACHIEVEMENTS: list[dict[str, Any]] = [
    {
        "id": "first_words",
        "name": "Первые слова",
        "icon": "💬",
        "desc": "Поговорить с Норой",
        "goal": 1,
        "counter": "turns",
    },
    {
        "id": "chatterbox",
        "name": "Болтун",
        "icon": "🗣️",
        "desc": "50 сообщений подряд",
        "goal": 50,
        "counter": "turns",
    },
    {
        "id": "memory_keeper",
        "name": "Хранитель памяти",
        "icon": "🧠",
        "desc": "Запомнить 5 фактов о себе",
        "goal": 5,
        "counter": "facts",
    },
    {
        "id": "reminder_master",
        "name": "Мастер напоминаний",
        "icon": "⏰",
        "desc": "Создать 10 напоминаний",
        "goal": 10,
        "counter": "reminders_created",
    },
    {
        "id": "organizer",
        "name": "Организатор",
        "icon": "📝",
        "desc": "10 заметок в списке",
        "goal": 10,
        "counter": "notes",
    },
    {
        "id": "shopper",
        "name": "Покупатель",
        "icon": "🛒",
        "desc": "Добавить 10 позиций в список покупок",
        "goal": 10,
        "counter": "shopping",
    },
    {
        "id": "night_owl",
        "name": "Сова",
        "icon": "🦉",
        "desc": "Поговорить после полуночи",
        "goal": 1,
        "counter": "night_talks",
    },
    {
        "id": "early_bird",
        "name": "Рассвет",
        "icon": "🌅",
        "desc": "Поговорить до 7 утра",
        "goal": 1,
        "counter": "early_talks",
    },
    {
        "id": "explorer",
        "name": "Исследователь",
        "icon": "🧭",
        "desc": "Попробовать 8 разных навыков",
        "goal": 8,
        "counter": "intents_used",
    },
    {
        "id": "polyglot_calculator",
        "name": "Калькулятор",
        "icon": "🧮",
        "desc": "Посчитать 5 раз",
        "goal": 5,
        "counter": "calc_used",
    },
    {
        "id": "curious",
        "name": "Любознательный",
        "icon": "🔍",
        "desc": "5 раз попросить найти информацию",
        "goal": 5,
        "counter": "search_used",
    },
    {
        "id": "week_together",
        "name": "Неделя вместе",
        "icon": "📅",
        "desc": "7 дней общения подряд",
        "goal": 7,
        "counter": "days_active",
    },
]


def evaluate_achievements(stats: dict[str, Any],
                          unlocked: Iterable[str] = ()) -> list[dict[str, Any]]:
    """Считает прогресс по всем достижениям.

    stats — словарь счётчиков (turns, facts, notes…). unlocked — id тех,
    что уже получены (чтобы не сыпать одно и то же уведомление).
    """
    have = set(unlocked)
    result = []
    for spec in ACHIEVEMENTS:
        current = int(stats.get(spec["counter"], 0) or 0)
        goal = int(spec["goal"])
        result.append({
            "id": spec["id"],
            "name": spec["name"],
            "icon": spec["icon"],
            "desc": spec["desc"],
            "current": min(current, goal),
            "goal": goal,
            "done": current >= goal,
            "just_unlocked": current >= goal and spec["id"] not in have,
            # Проценты для кольца прогресса в интерфейсе.
            "percent": 100 if current >= goal else int(current / goal * 100),
        })
    return result


# ═══════════════════════════════════════════════════════════════
#  Анализ привычек
# ═══════════════════════════════════════════════════════════════

# Часы суток → название для понятной подписи в интерфейсе.
# У каждого времени две формы: винительная («утро») для перечисления
# и предложная («утром») для оборота «вы активнее в…». Без этого
# получается «вы активнее в утро».
DAY_PARTS = [
    (range(0, 5), "глухая ночь", "глухой ночью"),
    (range(5, 9), "раннее утро", "ранним утром"),
    (range(9, 12), "утро", "утром"),
    (range(12, 17), "день", "днём"),
    (range(17, 22), "вечер", "вечером"),
    (range(22, 24), "поздний вечер", "поздним вечером"),
]


def _part_of_day(hour: int) -> tuple[str, str]:
    """Возвращает (винительная, предложная) формы названия времени суток."""
    for hours, nominative, prepositional in DAY_PARTS:
        if hour in hours:
            return nominative, prepositional
    return "день", "днём"


def plural_ru(number: int, one: str, few: str, many: str) -> str:
    """Русское склонение числительных: 1 раз, 2 раза, 5 раз.

    Правило: 1 и 11-14 → одна форма, 2-4 и 12-14 → вторая, остальное →
    третья. Без этого в интерфейсе мелькает «3 раз».
    """
    n = abs(number) % 100
    if 11 <= n <= 14:
        return many
    n %= 10
    if n == 1:
        return one
    if 2 <= n <= 4:
        return few
    return many


def analyze_insights(history: list[dict], brain: dict | None = None) -> list[dict]:
    """Выводит закономерности из истории диалога.

    Возвращает список карточек {icon, title, text, weight} — от самых
    заметных к самым тихим. Если данных мало, честно говорит об этом,
    а не придумывает выводы.
    """
    brain = brain or {}
    insights: list[dict] = []
    turns = [h for h in history if h.get("who") == "user"]

    if not turns:
        return [{
            "icon": "🌱",
            "title": "Пока рано делать выводы",
            "text": "Поговорите со мной ещё немного — и я начну "
                    "замечать ваши привычки.",
            "weight": 0,
        }]

    # ─── Когда вы активнее всего ───
    hours = Counter()
    for turn in turns:
        ts = _parse_ts(turn.get("ts"))
        if ts:
            hours[ts.hour] += 1

    if hours:
        peak_hour, peak_count = hours.most_common(1)[0]
        total = sum(hours.values())
        share = int(peak_count / total * 100)
        if share >= 25 and peak_count >= 3:
            _, prepositional = _part_of_day(peak_hour)
            insights.append({
                "icon": "🕐",
                "title": f"Вы активнее {prepositional}",
                "text": f"{share}% ваших сообщений приходится на "
                        f"{peak_hour:02d}:00–{peak_hour + 1:02d}:00. "
                        f"Удобное время для напоминаний.",
                "weight": share,
            })

    # ─── Самая частая тема ───
    from nora_core import PATTERNS  # локальный импорт: избегаем цикла

    topics = Counter()
    for turn in turns:
        text = (turn.get("text") or "").lower()
        for intent, pattern in PATTERNS:
            if intent == "conversation":
                continue
            if re.search(pattern, text):
                topics[intent] += 1
                break

    if topics:
        top_intent, top_count = topics.most_common(1)[0]
        from nora_core import INTENT_LABELS
        label = INTENT_LABELS.get(top_intent, top_intent)
        if top_count >= 3:
            insights.append({
                "icon": "🎯",
                "title": f"Вы часто просите: {label.lower()}",
                "text": f"{top_count} "
                        f"{plural_ru(top_count, 'раз', 'раза', 'раз')} "
                        f"за историю. Я могу делать это быстрее — "
                        f"просто скажите «{label.lower()}».",
                "weight": top_count,
            })

    # ─── Повторяющиеся темы в напоминаниях ───
    reminders = brain.get("reminders") or []
    if len(reminders) >= 3:
        words = Counter()
        for r in reminders:
            for word in re.findall(r"[а-яёa-z]{4,}", (r.get("text") or "").lower()):
                words[word] += 1
        repeated = [(w, c) for w, c in words.most_common(6) if c >= 2]
        if repeated:
            top_word, top_count = repeated[0]
            insights.append({
                "icon": "🔁",
                "title": f"«{top_word.capitalize()}» — ваша постоянная тема",
                "text": f"Вы заводили напоминания про это {top_count} "
                        f"{plural_ru(top_count, 'раз', 'раза', 'раз')}. "
                        f"Возможно, стоит сделать это регулярным?",
                "weight": top_count * 10,
            })

    # ─── Настроение в динамике ───
    scores = [score_text(t.get("text", "")) for t in turns[-30:]]
    scored = [s for s in scores if s != 0.0]
    if len(scored) >= 3:
        first, last = sum(scored[:len(scored) // 2]), sum(scored[len(scored) // 2:])
        delta = last - first
        if abs(delta) > 0.8:
            rising = delta > 0
            insights.append({
                "icon": "📈" if rising else "📉",
                "title": "Настроение " + ("растёт" if rising else "падает"),
                "text": ("В последних разговорах вы звучите заметно бодрее."
                         if rising else
                         "В последних разговорах вы звучите уставше. "
                         "Может, стоит отдохнуть?"),
                "weight": abs(delta) * 20,
            })

    if not insights:
        insights.append({
            "icon": "🌤️",
            "title": "Всё спокойно",
            "text": "Я пока не вижу устойчивых закономерностей — "
                    "расскажите больше, и я присмотрюсь.",
            "weight": 1,
        })

    insights.sort(key=lambda i: i.get("weight", 0), reverse=True)
    return insights[:6]


# ═══════════════════════════════════════════════════════════════
#  Сводная статистика
# ═══════════════════════════════════════════════════════════════

def collect_stats(brain: dict, history: list[dict] | None = None) -> dict[str, Any]:
    """Собирает счётчики для достижений и общей статистики."""
    history = history if history is not None else (brain.get("history") or [])
    turns = [h for h in history if h.get("who") == "user"]

    hours = Counter()
    days = set()
    intents = Counter()
    for turn in turns:
        ts = _parse_ts(turn.get("ts"))
        if ts:
            hours[ts.hour] += 1
            days.add(ts.date().isoformat())
        if turn.get("intent"):
            intents[turn["intent"]] += 1

    scores = [score_text(t.get("text", "")) for t in turns]
    recent = scores[-30:]

    return {
        "turns": len(turns),
        "facts": len(brain.get("facts") or {}),
        "reminders_created": len(brain.get("reminders") or []),
        "reminders_done": len(brain.get("reminders_done") or []),
        "notes": len(brain.get("notes") or []),
        "shopping": len(brain.get("shopping") or []),
        "days_active": len(days),
        "night_talks": sum(1 for h in hours if h >= 0 and h < 5),
        "early_talks": sum(1 for h in hours if 5 <= h < 7),
        "intents_used": len(intents),
        "top_intents": intents.most_common(5),
        "calc_used": intents.get("calc", 0),
        "search_used": intents.get("search", 0) + intents.get("news", 0),
        "mood_avg": round(sum(recent) / len(recent), 3) if recent else 0.0,
        "mood_recent": [round(s, 3) for s in recent[-40:]],
        "peak_hour": hours.most_common(1)[0][0] if hours else None,
    }


def _parse_ts(value: Any) -> datetime | None:
    """Мягкий разбор даты: в истории встречаются и строки, и None."""
    if isinstance(value, datetime):
        return value
    if not value:
        return None
    try:
        return datetime.fromisoformat(str(value))
    except ValueError:
        return None


def mood_timeline(history: list[dict], limit: int = 30) -> list[dict]:
    """История настроения по репликам — для графика на фронтенде."""
    turns = [h for h in history if h.get("who") == "user"][-limit:]
    points = []
    for turn in turns:
        score = score_text(turn.get("text", ""))
        ts = _parse_ts(turn.get("ts"))
        points.append({
            "ts": ts.isoformat() if ts else None,
            "label": ts.strftime("%d.%m %H:%M") if ts else "—",
            "score": score,
            "mood": mood_label(score)[0],
            "icon": mood_label(score)[1],
        })
    return points


# ═══════════════════════════════════════════════════════════════
#  Экспорт и импорт памяти
# ═══════════════════════════════════════════════════════════════

EXPORT_VERSION = 1


def export_memory(brain: dict) -> str:
    """Выгружает память в переносимый JSON.

    Секреты (PIN-и аккаунтов) исключаются: файл предназначен для переноса
    на другое устройство, а не для пересылки.
    """
    safe = {k: v for k, v in brain.items() if k not in ("accounts", "session")}
    if "accounts" in brain:
        safe["accounts"] = {
            name: {k: v for k, v in acc.items() if k != "pin_hash"}
            for name, acc in (brain.get("accounts") or {}).items()
        }
    return json.dumps({
        "app": "mini-nora",
        "export_version": EXPORT_VERSION,
        "exported_at": datetime.now().isoformat(),
        "data": safe,
    }, ensure_ascii=False, indent=2)


def import_memory(payload: str | dict) -> dict[str, Any]:
    """Разбирает выгруженный файл. Возвращает {ok, data} или {ok: False, error}."""
    try:
        parsed = json.loads(payload) if isinstance(payload, str) else payload
    except json.JSONDecodeError as exc:
        return {"ok": False, "error": f"Файл повреждён: {exc}"}

    if not isinstance(parsed, dict):
        return {"ok": False, "error": "Ожидался объект JSON"}

    data = parsed.get("data") if "data" in parsed else parsed
    if not isinstance(data, dict):
        return {"ok": False, "error": "В файле нет раздела «data»"}

    version = parsed.get("export_version", 0)
    if version > EXPORT_VERSION:
        return {"ok": False,
                "error": f"Файл из более новой версии ({version}), "
                         f"установлена {EXPORT_VERSION}"}

    if "facts" not in data:
        return {"ok": False, "error": "В файле нет раздела «facts»"}

    problem = _validate_memory_shape(data)
    if problem:
        return {"ok": False, "error": problem}

    return {"ok": True, "data": _normalize_memory(data)}


# Форма разделов памяти, которую импортировать разрешено.
# Без этой проверки в brain.json попадал мусор: {"facts": "строка"}
# ломает user_name() с AttributeError, а {"history": {...}} —
# history() с TypeError. Приложение перестаёт отвечать на /api/status,
# /api/chat и /api/history, и чинить это можно только вручную.
_MEMORY_SHAPE: dict[str, tuple[type, ...]] = {
    "facts": (dict,),
    "notes": (list,),
    "shopping": (list,),
    "history": (list,),
    "reminders": (list,),
    "accounts": (dict,),
    "achievements": (dict,),
    "profile": (str,),
    "session": (str, type(None)),
}
_MEMORY_LIMITS = {
    "facts": 200, "notes": 2000, "shopping": 2000,
    "history": 5000, "reminders": 500, "accounts": 50,
}


def _validate_memory_shape(data: dict) -> str | None:
    """Проверяет типы и размеры разделов. Возвращает текст ошибки."""
    for key, allowed in _MEMORY_SHAPE.items():
        if key not in data:
            continue
        value = data[key]
        if not isinstance(value, allowed):
            names = "/".join(t.__name__ for t in allowed)
            return (f"Раздел «{key}» должен быть типа {names}, "
                    f"а пришли {type(value).__name__}")
    for key, limit in _MEMORY_LIMITS.items():
        value = data.get(key)
        if isinstance(value, (list, dict)) and len(value) > limit:
            return (f"Слишком много записей в «{key}»: {len(value)} "
                    f"при максимуме {limit}")

    # Внутри списков тоже проверяем: список мусора ломает код так же.
    for key in ("notes", "shopping", "history", "reminders"):
        for item in data.get(key) or []:
            if not isinstance(item, (dict, str)):
                return (f"В разделе «{key}» встретилась запись типа "
                        f"{type(item).__name__} — ожидался объект")
    return None


def _normalize_memory(data: dict) -> dict:
    """Приводит разделы к тому виду, с которым работает ядро.

    Заметки и покупки ядро хранит строками. В старых выгрузках они
    встречались объектами ({"text": …}) — такие файлы не отбрасываем,
    а приводим к строкам: замена заметки на её текст сохраняет
    содержимое, а отказ от импорта оставил бы человека без переноса
    памяти на новое устройство.
    """
    out = dict(data)
    for key in ("notes", "shopping"):
        items = out.get(key)
        if not isinstance(items, list):
            continue
        fixed = []
        for item in items:
            if isinstance(item, str):
                fixed.append(item)
            elif isinstance(item, dict):
                text = item.get("text") or item.get("note") or ""
                if isinstance(text, str) and text.strip():
                    fixed.append(text.strip())
            # остальное (числа, None) отбрасываем: это не заметка
        out[key] = fixed
    return out


def active_days(history: list[dict]) -> list[str]:
    """Даты (ISO), в которые пользователь что-то говорил.

    Порядок — от ранней к поздней, без повторов: по этому списку
    считается серия дней подряд.
    """
    days: list[str] = []
    for turn in history:
        if turn.get("who") != "user":
            continue
        ts = _parse_ts(turn.get("ts"))
        if ts:
            day = ts.date().isoformat()
            if day not in days:
                days.append(day)
    return days


def days_streak(days: Iterable[str]) -> int:
    """Текущая серия дней подряд, включая сегодняшний.

    Считает непрерывность: пропущенный день обнуляет счётчик.
    """
    parsed = set()
    for day in days:
        if not isinstance(day, str):
            continue
        try:
            parsed.add(datetime.fromisoformat(day).date())
        except ValueError:
            continue
    if not parsed:
        return 0

    today = datetime.now().date()
    # Серия считается от сегодня или от вчера: если сегодня ещё не
    # общались, вчерашний день всё равно держит счётчик.
    cursor = today if today in parsed else today - timedelta(days=1)
    streak = 0
    while cursor in parsed:
        streak += 1
        cursor -= timedelta(days=1)
    return streak


# ═══════════════════════════════════════════════════════════════
#  Демонстрация
# ═══════════════════════════════════════════════════════════════

if __name__ == "__main__":
    print("=" * 58)
    print("  nora_analytics — демонстрация")
    print("=" * 58)

    print("\n▸ Определение настроения:")
    for phrase in [
        "отлично, всё работает, спасибо!",
        "опять не работает, это бесит",
        "сегодня",
        "не понимаю что ты делаешь, раздражает",
    ]:
        score = score_text(phrase)
        label, icon = mood_label(score)
        print(f"   {score:+.2f}  {icon} {label:14} {phrase[:38]}")

    print("\n▸ Достижения (демо-статистика):")
    demo_stats = {
        "turns": 57, "facts": 3, "reminders_created": 4, "notes": 2,
        "shopping": 11, "intents_used": 6, "calc_used": 2,
        "search_used": 4, "days_active": 5,
    }
    for a in evaluate_achievements(demo_stats):
        bar = "█" * (a["percent"] // 10) + "░" * (10 - a["percent"] // 10)
        mark = "✓" if a["done"] else " "
        print(f"  {mark} {a['icon']} {a['name']:22} {bar} {a['current']}/{a['goal']}")

    print("\n▸ Анализ привычек:")
    demo_history = [
        {"who": "user", "text": "напомни через 5 минут выпить воду",
         "ts": datetime.now().replace(hour=9, minute=10).isoformat(),
         "intent": "reminder"},
        {"who": "user", "text": "сколько времени", "ts": datetime.now().replace(hour=9, minute=20).isoformat(), "intent": "time"},
        {"who": "user", "text": "напомни через 10 минут выпить воду",
         "ts": datetime.now().replace(hour=9, minute=30).isoformat(), "intent": "reminder"},
        {"who": "user", "text": "какая погода", "ts": datetime.now().replace(hour=9, minute=40).isoformat(), "intent": "weather"},
        {"who": "user", "text": "напомни через 5 минут выпить воду",
         "ts": datetime.now().replace(hour=10, minute=5).isoformat(), "intent": "reminder"},
        {"who": "bot", "text": "Хорошо", "ts": datetime.now().isoformat()},
    ]
    for insight in analyze_insights(demo_history):
        print(f"   {insight['icon']} {insight['title']}")
        print(f"      {insight['text']}")
