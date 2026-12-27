#!/usr/bin/env python3
"""mini_nora.py — веб-сервер мини-Норы (Flask).

Тонкая обёртка над ядром nora_core.MiniNora: вся бизнес-логика (NLU,
навыки, память, уровни доступа) живёт в ядре и в nora_analytics.
Здесь только HTTP-слой, авторизация и доставка событий в браузер.

Запуск:
    python3 mini_nora.py                    # только этот компьютер
    python3 mini_nora.py 8100               # другой порт
    python3 mini_nora.py --host 0.0.0.0     # доступ с телефона (+токен)
    python3 mini_nora.py --open             # сразу открыть браузер

Безопасность: по умолчанию сервер слушает только 127.0.0.1, поэтому
из интернета он недоступен. Любое расширение до сети требует токена —
иначе любой в локальной сети смог бы читать память и переключать
профили. Токен выдаётся автоматически и печатается при запуске.

API:
    GET    /                      — интерфейс
    POST   /api/chat              — {text} → ответ Норы
    GET    /api/profile           — текущий профиль
    POST   /api/profile           — {name} — сменить уровень доступа
    GET    /api/status            — время, дата, статистика
    GET    /api/reminders         — список и сработавшие напоминания
    GET    /api/history           — последние реплики
    GET    /api/stream            — живые события (SSE)
    GET    /api/insights          — что Нора заметила о вас
    GET    /api/achievements      — достижения и прогресс
    GET    /api/mood              — история настроения
    GET    /api/skills            — что умеет Нора
    GET    /api/nlu              — устаревший путь, заменён на POST
    POST   /api/nlu              — разбор реплики (для отладки)
    GET    /api/export            — выгрузка памяти в JSON
    GET    /api/transcript        — выгрузка переписки в текст
    POST   /api/import            — загрузка памяти из JSON
"""

from __future__ import annotations

import argparse
import errno
import ipaddress
import json
import logging
import secrets
import sys
import threading
import time
import webbrowser
from collections import deque
from datetime import datetime
from pathlib import Path

from flask import Flask, Response, jsonify, render_template, request

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))

import nora_analytics  # noqa: E402
from nora_core import (INTENT_LABELS, PATTERNS, RU_DAYS,  # noqa: E402
                       RU_MONTHS, SKILL_EXAMPLES, MiniNora)

log = logging.getLogger("mini-nora.web")

# ═══════════════════════════════════════════════════════════════
#  Ядро приложения
# ═══════════════════════════════════════════════════════════════

assistant = MiniNora(BASE / "data")
app = Flask(__name__)

# Standalone Mini Nora bundles do not include the full server packages.
if (BASE.parent / "home" / "nora_ha.py").is_file():
    sys.path.insert(0, str(BASE.parent))
    from home_routes import register_home
    register_home(app)

# Тело запроса ограничено. Раньше ограничения не было: в /api/import
# файл читался целиком в память, а в /api/chat строка любой длины
# уходила в историю и на диск, что давало раздувание процесса.
app.config["MAX_CONTENT_LENGTH"] = 8 * 1024 * 1024

# Токен доступа. None — сервер слушает только localhost, и проверка
# не нужна. Как только хост становится не-localhost, токен обязателен.
ACCESS_TOKEN: str | None = None


# ═══════════════════════════════════════════════════════════════
#  Авторизация
# ═══════════════════════════════════════════════════════════════

def is_loopback(host: str) -> bool:
    """Можно ли обращаться к серверу только с этой машины.

    Пустая строка сюда намеренно НЕ входит: поведение её разбора
    зависит от системы (на macOS getaddrinfo("") даёт 127.0.0.1, на
    других может дать 0.0.0.0 — то есть сервер на всех интерфейсах
    без токена). Рассчитывать на это нельзя.
    """
    if host in {"127.0.0.1", "localhost", "::1"}:
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def _presented_token() -> str:
    """Токен из запроса: заголовок для API, query — для входа в браузере."""
    return (request.headers.get("X-Nora-Token")
            or request.args.get("token")
            or "")


def require_token() -> tuple[Response, int] | None:
    """Отклоняет запрос без верного токена (если токен задан)."""
    if ACCESS_TOKEN is None:
        return None
    # compare_digest — сравнение за постоянное время: защита от подбора
    # токена по времени ответа. Сравниваем БАЙТЫ: на строках из
    # не-ASCII символов (кириллица, эмодзи) compare_digest бросает
    # TypeError, и вместо ответа 401 клиент получал 500.
    given = _presented_token()
    if secrets.compare_digest(given.encode("utf-8"),
                              ACCESS_TOKEN.encode("utf-8")):
        return None
    # Отказ логируется на уровне debug: сканер в сети даёт тысячи
    # записей в секунду, и warning вытеснял полезные сообщения.
    log.debug("Запрос без токена с %s: %s", request.remote_addr, request.path)
    return jsonify({"error": "Нужен токен доступа"}), 401


# Статика и service worker не содержат секретов, а токен в них
# передать нельзя: в <link> и <script> не подставишь ни заголовок,
# ни query. Раньше они тоже охранялись токеном, и в режиме сети
# страница отдавалась, а стили и скрипты отдавали 401 — интерфейс
# выходил бесцветным и нерабочим.
_PUBLIC_PATHS = ("/static/", "/sw.js", "/favicon.ico")


@app.before_request
def _guard() -> tuple[Response, int] | None:
    if request.path.startswith(_PUBLIC_PATHS):
        return None
    return require_token()


# ═══════════════════════════════════════════════════════════════
#  Живые события (SSE)
# ═══════════════════════════════════════════════════════════════

class EventBus:
    """Рассылка событий всем подключённым клиентам.

    Клиент (браузер) держит номер последнего прочитанного события и при
    переподключении просит «дай всё после N». Поэтому переподключение
    не теряет напоминания — в отличие от очереди, которую клиент
    забирает и тем самым у другого клиента её уже нет.

    Буфер ограничен: если клиент отвалился надолго, старые события
    просто забываются, а память не растёт бесконечно.
    """

    def __init__(self, maxlen: int = 200) -> None:
        self._events: deque[dict] = deque(maxlen=maxlen)
        self._seq = 0
        self._cv = threading.Condition()

    def publish(self, kind: str, payload: dict) -> None:
        with self._cv:
            self._seq += 1
            self._events.append({"id": self._seq, "kind": kind,
                                 "payload": payload})
            self._cv.notify_all()

    def since(self, last_id: int, timeout: float = 15.0) -> list[dict]:
        """Ждёт новых событий и возвращает их. Пустой список — по таймауту."""
        with self._cv:
            if not self._after(last_id):
                self._cv.wait(timeout)
            return [e for e in self._events if e["id"] > last_id]

    def _after(self, last_id: int) -> list[dict]:
        return [e for e in self._events if e["id"] > last_id]

    @property
    def last_id(self) -> int:
        with self._cv:
            return self._seq


bus = EventBus()


# ─── Фоновая проверка напоминаний ────────────────────────────

def reminder_watcher(interval: int = 15) -> None:
    """Проверяет напоминания и публикует сработавшие в шину событий.

    Поток демона: не мешает приложению завершиться. Ошибки логируются,
    а не проглатываются — молча пропавший планировщик невозможно отладить.
    """
    while True:
        try:
            for item in assistant.check_reminders():
                log.info("Напоминание сработало: %s", item.get("text"))
                bus.publish("reminder", item)
        except Exception:
            log.exception("Сбой в потоке напоминаний — повторю через %sс",
                          interval)
        time.sleep(interval)


_watcher: threading.Thread | None = None


def start_watcher() -> None:
    """Запускает планировщик напоминаний, если он ещё не работает."""
    global _watcher
    if _watcher and _watcher.is_alive():
        return
    _watcher = threading.Thread(target=reminder_watcher, daemon=True,
                                name="nora-reminders")
    _watcher.start()


# ═══════════════════════════════════════════════════════════════
#  Вспомогательное
# ═══════════════════════════════════════════════════════════════

def _json_body() -> dict:
    """Тело запроса как словарь; битый JSON не должен ронять сервер."""
    data = request.get_json(silent=True)
    return data if isinstance(data, dict) else {}


def _format_when(value) -> str:
    """ISO-дата → «14:30» или «14.03 14:30» для интерфейса."""
    try:
        dt = datetime.fromisoformat(str(value))
    except (ValueError, TypeError):
        return str(value or "—")
    if dt.date() == datetime.now().date():
        return dt.strftime("%H:%M")
    return dt.strftime("%d.%m %H:%M")


def _check_achievements() -> list[dict]:
    """Пересчитывает достижения и запоминает новые.

    Новые достижения отправляются в шину — интерфейс показывает
    всплывающее поздравление.
    """
    brain = assistant.brain
    stats = nora_analytics.collect_stats(brain, brain.get("history") or [])
    unlocked = set(brain.get("achievements") or [])
    result = nora_analytics.evaluate_achievements(stats, unlocked)

    new = [a for a in result if a["just_unlocked"]]
    if new:
        brain["achievements"] = sorted(unlocked | {a["id"] for a in new})
        assistant.save()
        for item in new:
            log.info("Достижение: %s", item["name"])
            bus.publish("achievement", item)
    return result


def _brain_snapshot() -> dict:
    """Общая картина для дашборда: память, настроение, достижения."""
    brain = assistant.brain
    history = brain.get("history") or []
    stats = nora_analytics.collect_stats(brain, history)
    return {
        "stats": stats,
        "mood": nora_analytics.mood_timeline(history),
        "achievements": _check_achievements(),
        "insights": nora_analytics.analyze_insights(history, brain),
        "streak": nora_analytics.days_streak(
            nora_analytics.active_days(history)),
    }


# ═══════════════════════════════════════════════════════════════
#  Страница
# ═══════════════════════════════════════════════════════════════

@app.route("/")
def index() -> str:
    return render_template(
        "index.html",
        token_required=ACCESS_TOKEN is not None,
        token=ACCESS_TOKEN or "",
    )


@app.route("/sw.js")
def service_worker() -> Response:
    """Отдаём service worker с корня, а не из /static/.

    Область действия worker'а по умолчанию — та папка, где он лежит.
    Из /static/ он не видел бы главную страницу и кэшировать её не
    смог бы. С корня область становится всей "/".
    """
    return Response(
        (BASE / "static" / "sw.js").read_text(encoding="utf-8"),
        mimetype="application/javascript",
        headers={"Cache-Control": "no-cache",
                 "Service-Worker-Allowed": "/"},
    )


# ═══════════════════════════════════════════════════════════════
#  Основные эндпоинты
# ═══════════════════════════════════════════════════════════════

@app.route("/api/chat", methods=["POST"])
def api_chat():
    text = (_json_body().get("text") or "").strip()
    if not text:
        return jsonify({"error": "Пустое сообщение"}), 400

    result = assistant.process(text)
    payload = {
        "reply": result["reply"],
        "intent": result["intent"],
        "intent_label": INTENT_LABELS.get(result["intent"], result["intent"]),
        "profile": result["level"],
        "icon": result["icon"],
        "elapsed_ms": result["elapsed_ms"],
        "achievements": _check_achievements(),
    }
    # Прогресс достижений меняет интерфейс сразу после ответа,
    # без отдельного запроса — так список не «отстаёт» от диалога.
    return jsonify(payload)


@app.route("/api/profile", methods=["GET", "POST"])
def api_profile():
    if request.method == "POST":
        name = (_json_body().get("name") or "").strip().lower()
        if not name:
            return jsonify({"error": "Не указан профиль"}), 400
        # Ответ ядра нельзя отбрасывать: для неизвестного имени оно
        # сообщает «не знаю профиль» и ничего не меняет, а веб
        # раньше отвечал 200 с текущим профилем — клиент не мог
        # отличить успех от отказа и не показывал ошибку.
        reply = assistant.switch_profile(name)
        if "не знаю профиль" in reply.lower():
            return jsonify({"error": reply, "ok": False}), 400
    return jsonify({
        "profile": assistant.current_profile(),
        "level": assistant.level_name(),
        "icon": assistant.level_icon(),
        "name": assistant.user_name(),
        "account": assistant.session_user() or "",
        "tiers": _tiers_payload(),
    })


def _tiers_payload() -> list[dict]:
    """Лестница доступа: профиль → что можно и нельзя.

    Приходит из ядра, поэтому меню в интерфейсе не может
    разойтись с реальными правами: описания уровней хранятся в
    одном месте — рядом с самими правилами доступа.
    """
    from nora_core import LEVELS, PROFILE_TIERS

    names = {
        "owner": "Владелец", "family": "Семья", "friend": "Друг",
        "guest": "Гость", "child": "Ребёнок",
    }
    return [{
        "profile": profile,
        "label": names.get(profile, profile),
        "tier": tier,
        "level": LEVELS[tier]["name"],
        "can": LEVELS[tier]["can"],
        "cannot": LEVELS[tier]["cannot"],
    } for profile, tier in PROFILE_TIERS.items()]


@app.route("/api/status")
def api_status():
    now = datetime.now()
    hour = now.hour
    if 5 <= hour < 12:
        greeting = "Доброе утро"
    elif 12 <= hour < 18:
        greeting = "Добрый день"
    elif 18 <= hour < 23:
        greeting = "Добрый вечер"
    else:
        greeting = "Доброй ночи"
    return jsonify({
        "greeting": greeting,
        "name": assistant.user_name(),
        "time": now.strftime("%H:%M:%S"),
        "date": f"{now.day} {RU_MONTHS[now.month - 1]} {now.year}",
        "weekday": RU_DAYS[now.weekday()],
        "stats": assistant.stats(),
    })


def _reminders_payload() -> list[dict]:
    """Напоминания в виде, пригодном для интерфейса.

    id — устойчивый идентификатор напоминания (rid), а не позиция
    в отсортированном списке. Позиция не годится: между показом
    и кликом список может измениться, и тогда удалялось бы чужое
    напоминание.
    """
    return [{
        "id": r.get("rid"),
        "text": r.get("text", ""),
        "at": _format_when(r.get("at")),
        "raw_at": r.get("at"),
        "repeat": r.get("repeat"),
    } for r in assistant.list_reminders()]


@app.route("/api/reminders")
def api_reminders():
    return jsonify({"list": _reminders_payload()})


@app.route("/api/reminders", methods=["POST"])
def api_reminder_create():
    """Создание напоминания из интерфейса: {text, at}."""
    data = _json_body()
    text = (data.get("text") or "").strip()
    when = (data.get("at") or "").strip()
    if not text or not when:
        return jsonify({"error": "Нужны текст и время"}), 400
    try:
        at = datetime.fromisoformat(when)
    except ValueError:
        return jsonify({"error": f"Не понял время «{when}»"}), 400
    assistant.add_reminder(text, at, data.get("repeat") or None)
    return jsonify({"ok": True, "list": _reminders_payload()})


@app.route("/api/reminders/<int:index>", methods=["DELETE"])
def api_reminder_delete(index: int):
    """Удаление напоминания.

    Здесь index — это id из ответа /api/reminders, то есть
    устойчивый идентификатор, а не позиция в списке. Позиция
    устаревала между показом и кликом, и удалялось чужое
    напоминание; несуществующий id тоже молча удалял первое.
    """
    before = len(assistant.brain["reminders"])
    reply = assistant.cancel_reminder(rid=index)
    if len(assistant.brain["reminders"]) == before:
        # Ничего не удалилось: напоминание уже исчезло. Это не
        # ошибка сервера, но и не успех — сообщаем честно.
        return jsonify({"reply": reply, "ok": False,
                        "list": _reminders_payload()}), 404
    return jsonify({"reply": reply, "ok": True,
                    "list": _reminders_payload()})


@app.route("/api/history")
def api_history():
    # limit ограничиваем сверху: неотдаваем весь файл разом.
    try:
        limit = min(200, max(1, int(request.args.get("limit", 30))))
    except ValueError:
        limit = 30
    return jsonify(assistant.history(limit=limit))


# ═══════════════════════════════════════════════════════════════
#  Новые эндпоинты: аналитика
# ═══════════════════════════════════════════════════════════════

@app.route("/api/dashboard")
def api_dashboard():
    """Всё для главного экрана одним запросом — вместо пяти."""
    return jsonify(_brain_snapshot())


@app.route("/api/insights")
def api_insights():
    brain = assistant.brain
    return jsonify({"insights": nora_analytics.analyze_insights(
        brain.get("history") or [], brain)})


@app.route("/api/achievements")
def api_achievements():
    return jsonify({"achievements": _check_achievements()})


@app.route("/api/mood")
def api_mood():
    history = assistant.brain.get("history") or []
    points = nora_analytics.mood_timeline(history)
    scored = [p["score"] for p in points if p["score"] != 0.0]
    avg = round(sum(scored) / len(scored), 3) if scored else 0.0
    label, icon = nora_analytics.mood_label(avg)
    return jsonify({"average": avg, "label": label, "icon": icon,
                    "points": points})


@app.route("/api/skills")
def api_skills():
    """Что умеет Нора — данные, а не хардкод в шаблоне."""
    items = []
    for (intent, _pattern) in PATTERNS:
        if intent == "conversation":
            continue
        items.append({
            "intent": intent,
            "label": INTENT_LABELS.get(intent, intent),
            "example": SKILL_EXAMPLES.get(intent, "—"),
        })
    items.sort(key=lambda i: i["label"])
    return jsonify({"skills": items, "total": len(items)})


@app.route("/api/nlu", methods=["POST"])
def api_nlu():
    """Показывает, как Нора разобрала реплику. Для отладки и конференции.

    Метод — POST, а текст берётся из тела запроса, а не из query.
    Эндпоинт не просто разбирает реплику, а выполняет её: пишет
    историю, добавляет покупки, переключает профиль. С GET он был
    вызываем с любого сайта одним лишь <img src="…/api/nlu?text=…">,
    без права читать ответ: побочный эффект уже происходит. С POST
    и чтением из тела такой вызов требует preflight-запроса, на
    который сервер не отвечает.
    """
    text = str((_json_body() or {}).get("text") or "").strip()
    if not text:
        return jsonify({"error": "Нужно поле text в теле запроса"}), 400
    result = assistant.process(text)
    return jsonify({
        "text": text,
        "reply": result["reply"],
        "intent": result["intent"],
        "intent_label": INTENT_LABELS.get(result["intent"], result["intent"]),
        "icon": result["icon"],
        "elapsed_ms": result["elapsed_ms"],
    })


# ═══════════════════════════════════════════════════════════════
#  Экспорт и импорт памяти
# ═══════════════════════════════════════════════════════════════

@app.route("/api/export")
def api_export():
    """Отдаём файлом, чтобы кнопка «Сохранить» работала без JS."""
    stamp = datetime.now().strftime("%Y%m%d-%H%M")
    body = nora_analytics.export_memory(assistant.brain)
    return Response(
        body,
        mimetype="application/json",
        headers={"Content-Disposition":
                 f'attachment; filename="mini-nora-{stamp}.json"'},
    )


@app.route("/api/transcript")
def api_transcript():
    """Выгружает переписку обычным текстом.

    Память выгружалась в JSON для переноса на другое устройство,
    а прочитать саму беседу было нельзя. Формат .txt — его можно
    открыть где угодно, показать на конференции или вставить в
    документ, не думая о JSON.
    """
    try:
        limit = min(1000, max(1, int(request.args.get("limit", 300))))
    except (TypeError, ValueError):
        limit = 300
    stamp = datetime.now().strftime("%Y%m%d-%H%M")

    header = [
        "=" * 58,
        "  ПЕРЕПИСКА С МИНИ-НОРОЙ",
        "=" * 58,
        f"  Выгружено: {datetime.now().strftime('%d.%m.%Y %H:%M')}",
        f"  Профиль:   {assistant.level_icon()} {assistant.level_name()}",
        f"  Записей:   {len(assistant.history(limit))}",
        "=" * 58,
        "",
    ]
    lines = list(header)
    for item in assistant.history(limit):
        who = "Вы" if item.get("who") == "user" else "Нора"
        when = str(item.get("ts", ""))[11:16]
        lines.append(f"[{when}] {who}: {item.get('text', '')}")
        lines.append("")
    lines.append("=" * 58)

    return Response(
        "\n".join(lines),
        # charset дописывает сам Flask: если указать его здесь,
        # заголовок приходит как "text/plain; charset=utf-8; charset=utf-8"
        mimetype="text/plain",
        headers={"Content-Disposition":
                 f'attachment; filename="mini-nora-{stamp}.txt"'},
    )


@app.route("/api/import", methods=["POST"])
def api_import():
    """Загружает память из файла. Секреты (PIN) не восстанавливаются."""
    data = _json_body()
    payload = data.get("memory") or data.get("data")
    if payload is None and request.files:
        payload = next(iter(request.files.values())).read().decode(
            "utf-8", errors="replace")

    if payload is None:
        return jsonify({"error": "Пустой файл"}), 400

    result = nora_analytics.import_memory(payload)
    if not result["ok"]:
        return jsonify({"error": result["error"]}), 400

    incoming = result["data"]
    brain = assistant.brain
    # Профили и PIN-аккаунты не трогаем: перенос памяти не должен
    # ни добавлять, ни стирать учётные записи на устройстве.
    for key in ("facts", "notes", "shopping", "history"):
        if key in incoming:
            brain[key] = incoming[key]
    assistant.save()
    log.info("Импортирована память: фактов %s", len(brain.get("facts") or {}))
    return jsonify({"ok": True, "stats": assistant.stats()})


# ═══════════════════════════════════════════════════════════════
#  Поток событий
# ═══════════════════════════════════════════════════════════════

@app.route("/api/stream")
def api_stream():
    """SSE: напоминания и достижения приезжают в открытую вкладку.

    Браузер сам переподключается, поэтому клиент хранит номер последнего
    события и досылает его в Last-Event-ID: пропущенное за время обрыва
    связи не теряется.
    """
    try:
        last = int(request.headers.get("Last-Event-ID")
                   or request.args.get("last") or 0)
    except ValueError:
        last = 0

    def stream():
        nonlocal last
        # Сразу отдаём текущее время, чтобы часы в интерфейсе
        # поехали без дополнительного запроса.
        #
        # Служебный кадр намеренно идёт БЕЗ поля id. Раньше он
        # занимал номер из счётчика шины, и тогда первое настоящее
        # событие получало тот же id, который браузер уже запомнил
        # как Last-Event-ID, — и отсекалось навсегда, вместе с
        # каждым переподключением. Служебные кадры не двигают last.
        yield _sse("status", {"time": datetime.now().strftime("%H:%M:%S")},
                   None)
        while True:
            events = bus.since(last, timeout=15.0)
            if not events:
                # Ничего не произошло — держим соединение комбайном,
                # иначе прокси и браузер режут поток по таймауту.
                yield ": ping\n\n"
                continue
            for event in events:
                last = event["id"]
                yield _sse(event["kind"], event["payload"], event["id"])

    return Response(stream(), mimetype="text/event-stream",
                    headers={"Cache-Control": "no-cache",
                             "X-Accel-Buffering": "no",
                             "Connection": "keep-alive"})


def _sse(kind: str, data: dict, event_id: int | None) -> str:
    """Один кадр SSE.

    id нужен настоящим событиям — по нему работает возобновление
    после обрыва. Служебные кадры (первое «время») идут без id:
    подставив им номер из счётчика шины, мы занимали тот же id,
    который получит следующее реальное событие, и браузер отбрасывал
    его как уже виденное — навсегда.
    """
    body = json.dumps(data, ensure_ascii=False)
    head = f"id: {event_id}\n" if event_id is not None else ""
    return f"{head}event: {kind}\ndata: {body}\n\n"


# ═══════════════════════════════════════════════════════════════
#  Обработка ошибок
# ═══════════════════════════════════════════════════════════════

@app.errorhandler(404)
def not_found(_exc):
    return jsonify({"error": "Не найдено"}), 404


@app.errorhandler(405)
def method_not_allowed(_exc):
    # Без этого Flask отдаёт HTML-страницу Werkzeug, а остальные
    # ошибки — JSON. Клиент ждёт JSON на всех маршрутах, и попытка
    # разобрать ответ падает.
    return jsonify({"error": "Такой запрос здесь не поддерживается"}), 405


@app.errorhandler(413)
def too_large(_exc):
    return jsonify({"error": "Слишком большой запрос"}), 413


@app.after_request
def _security_headers(resp: Response) -> Response:
    """Заголовки безопасности.

    Без X-Frame-Options интерфейс можно встроить в iframe с
    чужого сайта, а в нём есть кнопки смены профиля и удаления
    напоминаний — кликабельный CSRF.
    """
    resp.headers.setdefault("X-Frame-Options", "DENY")
    resp.headers.setdefault("X-Content-Type-Options", "nosniff")
    resp.headers.setdefault("Referrer-Policy", "no-referrer")
    return resp


@app.errorhandler(500)
def server_error(exc):
    # Логируем настоящую причину, наружу отдаём нейтральный текст:
    # traceback на экране пользователя — это утечка внутренностей.
    log.exception("Внутренняя ошибка: %s", exc)
    return jsonify({"error": "Что-то пошло не так"}), 500


# ═══════════════════════════════════════════════════════════════
#  Запуск
# ═══════════════════════════════════════════════════════════════

def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Веб-версия мини-Норы")
    parser.add_argument("port", nargs="?", type=int, default=None,
                        help="порт (по умолчанию 8100)")
    parser.add_argument("--port", dest="port_flag", type=int, default=None,
                        help="порт; перекрывает позиционный аргумент")
    parser.add_argument("--host", default="127.0.0.1",
                        help="интерфейс (по умолчанию только этот компьютер)")
    parser.add_argument("--token", default=None,
                        help="токен доступа (создаётся автоматически)")
    parser.add_argument("--open", action="store_true",
                        help="открыть браузер после запуска")
    parser.add_argument("--debug", action="store_true", help="режим отладки")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    global ACCESS_TOKEN

    args = parse_args(argv)
    # Порт можно задать и позиционно, и флагом — флаг главнее.
    # Раньше `args.port or 8100` проглатывал и 0, и пустое значение.
    port = args.port_flag if args.port_flag is not None else (
        8100 if args.port is None else args.port)
    if not 1 <= port <= 65535:
        print(f"  Порт должен быть от 1 до 65535, а указан {port}.")
        return 1
    logging.basicConfig(
        level=logging.DEBUG if args.debug else logging.INFO,
        format="%(asctime)s  %(levelname)-7s %(name)s: %(message)s",
        datefmt="%H:%M:%S",
    )

    ACCESS_TOKEN = args.token
    if not is_loopback(args.host) and not ACCESS_TOKEN:
        # Открыть наружу без токена — значит отдать любому в сети
        # память и управление ассистентом. Отказываем.
        ACCESS_TOKEN = secrets.token_urlsafe(12)
        log.warning("Сервер доступен из сети — создан токен доступа")

    if args.debug and not is_loopback(args.host):
        # Отладочная консоль Werkzeug обслуживается уровнем WSGI и
        # полностью обходит проверку токена: /__debugger__ даёт
        # выполнение произвольного Python в процессе сервера.
        # В сети с этим отказываем.
        print("\n  --debug нельзя совмещать с доступом из сети: "
              "отладочная консоль обходит токен.\n"
              "  Запустите на localhost (--host 127.0.0.1) "
              "или уберите --debug.")
        return 1

    start_watcher()
    if not args.debug and "nora_start_home" in app.extensions:
        app.extensions["nora_start_home"]()

    url = f"http://{'localhost' if is_loopback(args.host) else args.host}:{port}"
    print("=" * 58)
    print("  ⚡  MINI NORA")
    print("=" * 58)
    print(f"  Адрес:       {url}")
    if ACCESS_TOKEN:
        print(f"  Токен:       {ACCESS_TOKEN}")
        print("  Ссылка:      "
              f"{url}/?token={ACCESS_TOKEN}")
        print("  ⚠ Не выдавайте токен посторонним — он даёт полный доступ")
    else:
        print("  Режим:       только этот компьютер")
    print("  Остановка:   Ctrl+C")
    print("=" * 58)

    if args.open:
        target = f"{url}/?token={ACCESS_TOKEN}" if ACCESS_TOKEN else url
        opener = threading.Timer(1.0, webbrowser.open, args=(target,))
        opener.daemon = True      # не задерживаем выход из-за таймера
        opener.start()

    try:
        app.run(host=args.host, port=port, debug=args.debug,
                threaded=True, use_reloader=False)
    except KeyboardInterrupt:
        print("\n  Останавливаюсь…")
    except OSError as exc:
        # OSError — базовый класс: сюда попадают и занятый порт,
        # и порт вне диапазона, и несуществующий хост. Раньше для всех
        # случаев печаталось «порт занят», и для --port 99999
        # подсказка «попробуйте 100000» была бессмысленной.
        log.error("Не удалось запустить на %s:%s — %s", args.host, port, exc)
        if not 1 <= port <= 65535:
            print(f"\n  Порт должен быть от 1 до 65535, а указан {port}.")
        elif exc.errno == errno.EADDRINUSE:
            print(f"\n  Порт {port} уже занят. Попробуйте: "
                  f"python3 mini_nora.py {port + 1}")
        else:
            print(f"\n  Не удалось занять {args.host}:{port} — {exc}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
