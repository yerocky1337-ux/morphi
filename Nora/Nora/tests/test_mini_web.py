"""Тесты веб-слоя mini_Nora: API, безопасность, аналитика.

Проверяем то, что нельзя увидеть на глаз: что токен действительно
защищает эндпоинты, что импорт не затирает аккаунты, что память
не утекает в экспорт, что события доезжают до всех клиентов.

Запуск:  .venv/bin/python -m pytest tests/test_mini_web.py -v
"""

import json
import re
import sys
import threading
from datetime import datetime, timedelta
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
MINI = ROOT / "mini_Nora"
if str(MINI) not in sys.path:
    sys.path.insert(0, str(MINI))

import nora_analytics  # noqa: E402
import mini_nora  # noqa: E402
from nora_core import PATTERNS  # noqa: E402


@pytest.fixture
def app_ctx(tmp_path, monkeypatch):
    """Подменяем память на временную, чтобы тесты не трогали brain.json."""
    brain_file = tmp_path / "brain.json"
    monkeypatch.setattr(mini_nora.assistant, "brain_file", brain_file)
    monkeypatch.setattr(mini_nora.assistant, "brain", {})
    mini_nora.assistant._load()
    mini_nora.ACCESS_TOKEN = None
    return mini_nora.assistant


@pytest.fixture
def client(app_ctx):
    return mini_nora.app.test_client()


# ─── Настроение ───────────────────────────────────────────────

class TestMood:
    def test_positive_text(self):
        assert nora_analytics.score_text("отлично, спасибо, круто") > 0.3

    def test_negative_text(self):
        assert nora_analytics.score_text("опять сломалось, это бесит") < -0.3

    def test_neutral_text_is_zero(self):
        assert nora_analytics.score_text("сегодня") == 0.0

    def test_empty_text(self):
        assert nora_analytics.score_text("") == 0.0
        assert nora_analytics.score_text(None) == 0.0

    def test_score_bounded(self):
        # Много маркеров не уводят шкалу за пределы [-1, 1].
        wild = "бесит раздражает устал сломалось " * 20
        assert -1.0 <= nora_analytics.score_text(wild) <= 1.0

    def test_word_boundaries(self):
        # «отработать» не должно считаться за «отлично».
        assert nora_analytics.score_text("отработать смену") == 0.0

    def test_mood_label(self):
        label, icon = nora_analytics.mood_label(0.9)
        assert "отлич" in label and icon
        assert "плох" in nora_analytics.mood_label(-0.9)[0]

    def test_timeline(self):
        history = [
            {"who": "user", "text": "отлично", "ts": datetime.now().isoformat()},
            {"who": "bot", "text": "рада", "ts": datetime.now().isoformat()},
        ]
        points = nora_analytics.mood_timeline(history)
        # Реплики Норы в график не попадают — только реплики человека.
        assert len(points) == 1
        assert points[0]["score"] > 0
        assert points[0]["label"] != "—"

    def test_timeline_ignores_broken_dates(self):
        history = [{"who": "user", "text": "ок", "ts": "не дата"}]
        assert nora_analytics.mood_timeline(history)[0]["label"] == "—"

    def test_timeline_limit(self):
        history = [{"who": "user", "text": "ок", "ts": datetime.now().isoformat()}
                   for _ in range(100)]
        assert len(nora_analytics.mood_timeline(history, limit=10)) == 10


# ─── Склонение ────────────────────────────────────────────────

class TestPlural:
    @pytest.mark.parametrize("n,expected", [
        (1, "раз"), (2, "раза"), (4, "раза"), (5, "раз"),
        (11, "раз"), (12, "раз"), (14, "раз"), (21, "раз"),
        (22, "раза"), (25, "раз"), (101, "раз"), (111, "раз"),
    ])
    def test_forms(self, n, expected):
        assert nora_analytics.plural_ru(n, "раз", "раза", "раз") == expected

    def test_negative(self):
        assert nora_analytics.plural_ru(-3, "раз", "раза", "раз") == "раза"


# ─── Достижения ───────────────────────────────────────────────

class TestAchievements:
    @pytest.fixture
    def stats_with_progress(self):
        """Прогресс, при котором открывается сразу несколько достижений."""
        return {"turns": 100, "facts": 6, "notes": 12, "shopping": 11}

    def test_progress_tracks_stats(self):
        result = nora_analytics.evaluate_achievements({"turns": 25})
        first_words = next(a for a in result if a["id"] == "first_words")
        chatterbox = next(a for a in result if a["id"] == "chatterbox")
        assert first_words["done"] is True
        assert chatterbox["current"] == 25
        assert chatterbox["percent"] == 50

    def test_not_unlocked_twice(self, stats_with_progress):
        # Сначала получаем всё новое, потом «повторяем» с этим списком —
        # так работает реальный код, и уведомлений второй раз быть не должно.
        first = nora_analytics.evaluate_achievements(stats_with_progress,
                                                     unlocked=[])
        got = {a["id"] for a in first if a["just_unlocked"]}
        assert got, "при таком прогрессе что-то должно открыться"
        again = nora_analytics.evaluate_achievements(stats_with_progress,
                                                     unlocked=got)
        assert not any(a["just_unlocked"] for a in again)

    def test_current_capped_at_goal(self):
        result = nora_analytics.evaluate_achievements({"turns": 9999})
        assert max(a["current"] for a in result) <= max(a["goal"] for a in result)

    def test_empty_stats_no_crash(self):
        result = nora_analytics.evaluate_achievements({})
        assert all(a["percent"] == 0 for a in result)

    def test_all_counters_exist(self):
        # Каждый счётчик достижения должен реально появляться в stats.
        stats = nora_analytics.collect_stats({}, [])
        for spec in nora_analytics.ACHIEVEMENTS:
            assert spec["counter"] in stats, spec["counter"]


# ─── Анализ привычек ──────────────────────────────────────────

class TestInsights:
    def _turn(self, text, hour=10):
        ts = datetime.now().replace(hour=hour, minute=0, second=0,
                                    microsecond=0).isoformat()
        return {"who": "user", "text": text, "ts": ts}

    def test_empty_history_is_honest(self):
        result = nora_analytics.analyze_insights([])
        assert len(result) == 1
        assert "рано" in result[0]["title"]

    def test_detects_peak_hour(self):
        history = [self._turn("привет", 9) for _ in range(5)]
        result = nora_analytics.analyze_insights(history)
        assert any("утром" in i["title"] for i in result)

    def test_grammar_uses_prepositional_case(self):
        # «в утро» — грамматическая ошибка, должно быть «утром».
        history = [self._turn("привет", 9) for _ in range(5)]
        joined = " ".join(i["title"] for i in
                          nora_analytics.analyze_insights(history))
        assert "в утро" not in joined

    def test_sorted_by_weight(self):
        history = [self._turn("напомни воду", 9) for _ in range(6)]
        result = nora_analytics.analyze_insights(history)
        weights = [i["weight"] for i in result]
        assert weights == sorted(weights, reverse=True)

    def test_limit(self):
        history = [self._turn("привет", 9) for _ in range(30)]
        assert len(nora_analytics.analyze_insights(history)) <= 6

    def test_no_error_on_garbage_history(self):
        result = nora_analytics.analyze_insights(
            [{"who": "user", "text": None, "ts": 12345}])
        assert isinstance(result, list) and result


# ─── Статистика и серии ───────────────────────────────────────

class TestStats:
    def test_counts_turns_only(self):
        history = [{"who": "user", "text": "a", "ts": datetime.now().isoformat()},
                   {"who": "bot", "text": "b", "ts": datetime.now().isoformat()}]
        assert nora_analytics.collect_stats({"history": history})["turns"] == 1

    def test_missing_history_ok(self):
        assert nora_analytics.collect_stats({})["turns"] == 0

    def test_active_days_dedup(self):
        now = datetime.now().isoformat()
        history = [{"who": "user", "text": "a", "ts": now} for _ in range(5)]
        assert len(nora_analytics.active_days(history)) == 1

    def test_streak_consecutive(self):
        days = [(datetime.now() - timedelta(days=i)).date().isoformat()
                for i in range(4)]
        assert nora_analytics.days_streak(days) == 4

    def test_streak_broken_by_gap(self):
        assert nora_analytics.days_streak(["2020-01-01", "2020-01-05"]) == 0

    def test_streak_empty(self):
        assert nora_analytics.days_streak([]) == 0

    def test_streak_ignores_garbage(self):
        assert nora_analytics.days_streak(["не дата", None]) == 0


# ─── Экспорт и импорт ─────────────────────────────────────────

class TestMemoryTransfer:
    def _brain(self):
        return {"facts": {"имя": "Никита"}, "notes": [{"text": "a"}],
                "accounts": {"Никита": {"level": 0, "pin_hash": "SECRET"}}}

    def test_export_excludes_pin(self):
        blob = nora_analytics.export_memory(self._brain())
        assert "SECRET" not in blob

    def test_export_round_trip(self):
        blob = nora_analytics.export_memory(self._brain())
        result = nora_analytics.import_memory(blob)
        assert result["ok"] is True
        assert result["data"]["facts"]["имя"] == "Никита"

    def test_export_accepts_plain_brain(self):
        # Старый brain.json без обёртки тоже должен приниматься.
        result = nora_analytics.import_memory({"facts": {"a": "b"}})
        assert result["ok"] is True

    def test_import_broken_json(self):
        result = nora_analytics.import_memory("{битое")
        assert result["ok"] is False
        assert "повреждён" in result["error"]

    def test_import_future_version(self):
        result = nora_analytics.import_memory(
            {"export_version": 999, "data": {"facts": {}}})
        assert result["ok"] is False
        assert "новой версии" in result["error"]

    def test_import_without_facts(self):
        assert nora_analytics.import_memory({})["ok"] is False

    def test_import_not_a_dict(self):
        assert nora_analytics.import_memory("[1,2,3]")["ok"] is False


# ─── Шина событий ─────────────────────────────────────────────

class TestEventBus:
    def test_publish_and_read(self):
        bus = mini_nora.EventBus()
        bus.publish("reminder", {"text": "попей воды"})
        events = bus.since(0, timeout=0.1)
        assert len(events) == 1
        assert events[0]["kind"] == "reminder"
        assert events[0]["id"] == 1

    def test_ids_increase(self):
        bus = mini_nora.EventBus()
        for i in range(3):
            bus.publish("tick", {"i": i})
        ids = [e["id"] for e in bus.since(0, timeout=0.1)]
        assert ids == sorted(ids) and len(ids) == 3

    def test_resume_from_last_id(self):
        # Клиент переподключается и не должен получать старое повторно.
        bus = mini_nora.EventBus()
        bus.publish("a", {})
        first = bus.since(0, timeout=0.1)
        bus.publish("b", {})
        second = bus.since(first[-1]["id"], timeout=0.1)
        assert [e["kind"] for e in second] == ["b"]

    def test_bounded_buffer(self):
        bus = mini_nora.EventBus(maxlen=5)
        for i in range(20):
            bus.publish("tick", {"i": i})
        events = bus.since(0, timeout=0.1)
        assert len(events) == 5  # старые забыты, память не растёт

    def test_timeout_returns_empty(self):
        bus = mini_nora.EventBus()
        assert bus.since(0, timeout=0.05) == []

    def test_waiter_woken_by_publish(self):
        # Поток-клиент спит, публикация обязана его разбудить.
        bus = mini_nora.EventBus()
        got = []

        def reader():
            got.extend(bus.since(0, timeout=3.0))

        t = threading.Thread(target=reader, daemon=True)
        t.start()
        threading.Timer(0.1, lambda: bus.publish("wake", {})).start()
        t.join(timeout=3)
        assert len(got) == 1


# ─── Безопасность ─────────────────────────────────────────────

class TestSecurity:
    def test_localhost_needs_no_token(self, client):
        assert client.get("/api/status").status_code == 200

    def test_token_blocks_without_value(self, client, monkeypatch):
        monkeypatch.setattr(mini_nora, "ACCESS_TOKEN", "secret-token")
        assert client.get("/api/status").status_code == 401

    def test_token_blocks_wrong_value(self, client, monkeypatch):
        monkeypatch.setattr(mini_nora, "ACCESS_TOKEN", "secret-token")
        r = client.get("/api/status", headers={"X-Nora-Token": "wrong"})
        assert r.status_code == 401

    def test_token_in_header_passes(self, client, monkeypatch):
        monkeypatch.setattr(mini_nora, "ACCESS_TOKEN", "secret-token")
        r = client.get("/api/status", headers={"X-Nora-Token": "secret-token"})
        assert r.status_code == 200

    def test_token_in_query_passes(self, client, monkeypatch):
        # Так открывается страница в браузере на телефоне.
        monkeypatch.setattr(mini_nora, "ACCESS_TOKEN", "secret-token")
        assert client.get("/?token=secret-token").status_code == 200

    def test_token_protects_chat(self, client, monkeypatch):
        monkeypatch.setattr(mini_nora, "ACCESS_TOKEN", "secret-token")
        assert client.post("/api/chat", json={"text": "привет"}).status_code == 401

    def test_error_does_not_leak_internals(self, client, monkeypatch):
        # В тексте ошибки не должно быть деталей реализации.
        monkeypatch.setattr(mini_nora, "ACCESS_TOKEN", "secret-token")
        body = client.get("/api/export").get_data(as_text=True)
        assert "Traceback" not in body
        assert "secret-token" not in body

    def test_loopback_detection(self):
        assert mini_nora.is_loopback("127.0.0.1") is True
        assert mini_nora.is_loopback("localhost") is True
        assert mini_nora.is_loopback("0.0.0.0") is False

    def test_lan_mode_generates_token(self, monkeypatch, capsys):
        monkeypatch.setattr(mini_nora.app, "run", lambda **kw: None)
        monkeypatch.setattr(mini_nora, "start_watcher", lambda: None)
        mini_nora.main(["--host", "0.0.0.0", "--port", "8199"])
        assert mini_nora.ACCESS_TOKEN is not None
        assert mini_nora.ACCESS_TOKEN in capsys.readouterr().out

    def test_lan_mode_keeps_given_token(self, monkeypatch, capsys):
        monkeypatch.setattr(mini_nora.app, "run", lambda **kw: None)
        monkeypatch.setattr(mini_nora, "start_watcher", lambda: None)
        mini_nora.main(["--host", "0.0.0.0", "--token", "мой-токен"])
        assert mini_nora.ACCESS_TOKEN == "мой-токен"

    def test_localhost_stays_tokenless(self, monkeypatch):
        monkeypatch.setattr(mini_nora.app, "run", lambda **kw: None)
        monkeypatch.setattr(mini_nora, "start_watcher", lambda: None)
        mini_nora.main([])
        assert mini_nora.ACCESS_TOKEN is None


# ─── Эндпоинты ────────────────────────────────────────────────

class TestChatEndpoint:
    def test_reply(self, client):
        r = client.post("/api/chat", json={"text": "привет"})
        assert r.status_code == 200
        assert r.get_json()["reply"]

    def test_has_metadata(self, client):
        body = client.post("/api/chat", json={"text": "какая погода"}
                           ).get_json()
        assert body["intent_label"]
        assert isinstance(body["elapsed_ms"], (int, float))
        assert "achievements" in body

    def test_empty_message_rejected(self, client):
        r = client.post("/api/chat", json={"text": "   "})
        assert r.status_code == 400

    def test_broken_json_does_not_crash(self, client):
        r = client.post("/api/chat", data="{битое",
                        content_type="application/json")
        assert r.status_code == 400

    def test_missing_body(self, client):
        assert client.post("/api/chat").status_code == 400


class TestProfileEndpoint:
    def test_get(self, client):
        body = client.get("/api/profile").get_json()
        assert body["profile"] == "owner"
        assert body["icon"]

    def test_switch(self, client):
        body = client.post("/api/profile", json={"name": "guest"}).get_json()
        assert body["profile"] == "guest"

    def test_switch_requires_name(self, client):
        assert client.post("/api/profile", json={}).status_code == 400

    def test_switch_normalizes_case(self, client):
        body = client.post("/api/profile", json={"name": " GUEST "}).get_json()
        assert body["profile"] == "guest"

    def test_returns_tier_ladder(self, client):
        # Меню уровней рисуется из этих данных. Если бы интерфейс
        # описывал права своими словами, он рано или поздно стал бы
        # врать о том, что Нора умеет.
        tiers = client.get("/api/profile").get_json()["tiers"]
        assert len(tiers) == 5

    def test_tiers_match_core_rules(self, client):
        from nora_core import LEVELS, PROFILE_TIERS
        tiers = {t["profile"]: t for t in
                 client.get("/api/profile").get_json()["tiers"]}
        assert set(tiers) == set(PROFILE_TIERS)
        for profile, tier in PROFILE_TIERS.items():
            assert tiers[profile]["tier"] == tier
            assert tiers[profile]["can"] == LEVELS[tier]["can"]
            assert tiers[profile]["level"] == LEVELS[tier]["name"]

    def test_tier_descriptions_not_empty(self, client):
        for tier in client.get("/api/profile").get_json()["tiers"]:
            assert tier["label"] and tier["can"]
            assert tier["can"] != tier["cannot"]


class TestReminderEndpoint:
    def _soon(self):
        return (datetime.now() + timedelta(hours=1)).isoformat()

    def test_create_and_list(self, client):
        r = client.post("/api/reminders",
                        json={"text": "выпить воду", "at": self._soon()})
        assert r.status_code == 200
        assert r.get_json()["list"][0]["text"] == "выпить воду"

    def test_formatted_time(self, client):
        client.post("/api/reminders", json={"text": "x", "at": self._soon()})
        item = client.get("/api/reminders").get_json()["list"][0]
        assert ":" in item["at"]

    def test_bad_time_rejected(self, client):
        r = client.post("/api/reminders", json={"text": "x", "at": "завтра"})
        assert r.status_code == 400

    def test_missing_fields_rejected(self, client):
        assert client.post("/api/reminders", json={"text": "x"}).status_code == 400

    def test_delete(self, client):
        client.post("/api/reminders", json={"text": "x", "at": self._soon()})
        # Удалять нужно по id из ответа, а не по позиции.
        rid = client.get("/api/reminders").get_json()["list"][0]["id"]
        r = client.delete(f"/api/reminders/{rid}")
        assert r.status_code == 200
        assert r.get_json()["list"] == []

    def test_delete_removes_the_right_reminder(self, client):
        """Пользователь удаляет то, что видит, — а не другое.

        Регрессия: список показывается отсортированным по времени,
        а удаление шло по позиции в неотсортированном хранилище.
        Если A добавлено раньше B, но B наступает раньше, то
        интерфейс показывал B под номером 0, а пропадало A.
        """
        later = (datetime.now() + timedelta(minutes=90)).isoformat()
        soon = (datetime.now() + timedelta(minutes=30)).isoformat()
        client.post("/api/reminders", json={"text": "A", "at": later})
        client.post("/api/reminders", json={"text": "B", "at": soon})
        shown = client.get("/api/reminders").get_json()["list"]
        assert [x["text"] for x in shown] == ["B", "A"], \
            f"ожидалась сортировка по времени, получено {shown}"
        # Удаляем первый (B) — должен исчезнуть именно B.
        r = client.delete(f"/api/reminders/{shown[0]['id']}")
        assert r.status_code == 200
        left = client.get("/api/reminders").get_json()["list"]
        assert [x["text"] for x in left] == ["A"], \
            f"удали не то напоминание: осталось {left}"

    def test_delete_unknown_id_does_not_remove_other(self, client):
        """Несуществующий id не должен сносить другое напоминание.

        Регрессия: cancel_reminder при индексе вне диапазона
        молча удалял первое напоминание и отвечал 200.
        """
        client.post("/api/reminders", json={"text": "A", "at": self._soon()})
        r = client.delete("/api/reminders/9999")
        assert r.status_code == 404
        assert r.get_json()["ok"] is False
        left = client.get("/api/reminders").get_json()["list"]
        assert [x["text"] for x in left] == ["A"], \
            f"чужое напоминание снесено: {left}"

    def test_ids_are_stable_across_sorts(self, client):
        """id не меняется при добавлении более раннего напоминания."""
        soon = (datetime.now() + timedelta(minutes=30)).isoformat()
        later = (datetime.now() + timedelta(minutes=90)).isoformat()
        client.post("/api/reminders", json={"text": "A", "at": later})
        id_a = client.get("/api/reminders").get_json()["list"][0]["id"]
        client.post("/api/reminders", json={"text": "B", "at": soon})
        after = client.get("/api/reminders").get_json()["list"]
        assert [x["text"] for x in after] == ["B", "A"]
        assert after[1]["id"] == id_a, "id A изменился после сортировки"
        client.delete(f"/api/reminders/{id_a}")
        left = client.get("/api/reminders").get_json()["list"]
        assert [x["text"] for x in left] == ["B"]

    def test_empty_list(self, client):
        assert client.get("/api/reminders").get_json()["list"] == []


class TestHistoryEndpoint:
    def test_default_limit(self, client):
        client.post("/api/chat", json={"text": "привет"})
        assert len(client.get("/api/history").get_json()) <= 30

    def test_limit_capped(self, client):
        # limit=9999 не должен вывалить весь файл в ответ.
        client.post("/api/chat", json={"text": "привет"})
        assert len(client.get("/api/history?limit=9999").get_json()) <= 200

    def test_broken_limit_falls_back(self, client):
        r = client.get("/api/history?limit=абв")
        assert r.status_code == 200

    def test_negative_limit(self, client):
        assert client.get("/api/history?limit=-5").status_code == 200


class TestAnalyticsEndpoints:
    def test_insights(self, client):
        body = client.get("/api/insights").get_json()
        assert isinstance(body["insights"], list) and body["insights"]

    def test_achievements(self, client):
        body = client.get("/api/achievements").get_json()
        assert body["achievements"]
        assert all("percent" in a for a in body["achievements"])

    def test_mood(self, client):
        body = client.get("/api/mood").get_json()
        assert "label" in body and "icon" in body

    def test_dashboard_shape(self, client):
        body = client.get("/api/dashboard").get_json()
        assert set(body) == {"stats", "mood", "achievements", "insights",
                             "streak"}

    def test_achievement_persists(self, client, app_ctx):
        # Первое сообщение открывает «Первые слова» — и это переживает
        # повторный запрос, то есть попало в brain.json.
        client.post("/api/chat", json={"text": "привет"})
        body = client.get("/api/achievements").get_json()
        done = {a["id"] for a in body["achievements"] if a["done"]}
        assert "first_words" in done
        assert "first_words" in app_ctx.brain["achievements"]


class TestSkillsEndpoint:
    def test_lists_skills(self, client):
        body = client.get("/api/skills").get_json()
        assert body["total"] >= 20
        assert all(s["label"] for s in body["skills"])

    def test_no_conversation_fallback(self, client):
        intents = {s["intent"] for s in client.get("/api/skills").get_json()["skills"]}
        assert "conversation" not in intents

    def test_every_intent_has_example(self, client):
        known = {name for name, _ in PATTERNS} - {"conversation"}
        skills = client.get("/api/skills").get_json()["skills"]
        assert {s["intent"] for s in skills} == known

    def test_examples_are_valid(self, client):
        # Главная проверка: пример из интерфейса обязан реально
        # распознаваться. Иначе панель обещает несуществующие команды.
        patterns = dict(PATTERNS)
        for skill in client.get("/api/skills").get_json()["skills"]:
            example = skill["example"].strip("«»")
            assert re.search(patterns[skill["intent"]], example, re.I), (
                f"{skill['intent']}: «{example}» не распознаётся")

    def test_both_uis_share_one_source(self):
        # Примеры команд лежат в ядре. Если веб и десктоп заведут
        # свои копии, они рано или поздно разойдутся, и одно из
        # приложений начнёт обещать несуществующие команды.
        import nora_gui
        from nora_core import SKILL_EXAMPLES as core_examples

        assert not hasattr(nora_gui, "_local_examples")
        assert nora_gui.SKILL_EXAMPLES is core_examples
        page_skills = mini_nora.app.test_client().get(
            "/api/skills").get_json()["skills"]
        for skill in page_skills:
            assert skill["example"] == core_examples[skill["intent"]]


class TestNluEndpoint:
    def test_explains_parsing(self, client):
        body = client.post("/api/nlu", json={"text": "какая погода"}).get_json()
        assert body["intent"] == "weather"
        assert body["intent_label"] == "погода"

    def test_requires_text(self, client):
        assert client.post("/api/nlu", json={}).status_code == 400

    def test_empty_text(self, client):
        assert client.post("/api/nlu", json={"text": "  "}).status_code == 400

    def test_get_is_not_allowed(self, client):
        """GET больше не принимается: эндпоинт исполняет команду.

        С GET любой сайт мог вызвать его одним <img src="…?text=…">,
        и Нора выполняла бы команду (переключить профиль, добавить
        покупку) без ведома пользователя — ответ никто не читает,
        но побочный эффект уже происходит.
        """
        assert client.get("/api/nlu?text=какая погода").status_code == 405


class TestTransferEndpoints:
    def test_export_is_download(self, client):
        r = client.get("/api/export")
        assert r.status_code == 200
        assert "attachment" in r.headers["Content-Disposition"]
        assert json.loads(r.get_data(as_text=True))["app"] == "mini-nora"

    def test_import_restores_memory(self, client):
        blob = json.dumps({"data": {"facts": {"имя": "Тест"},
                                    "notes": [{"text": "из импорта"}]}})
        r = client.post("/api/import", json={"memory": blob})
        assert r.status_code == 200
        assert r.get_json()["stats"]["facts"] == 1

    def test_import_keeps_accounts(self, client, app_ctx):
        # Перенос памяти не должен ни добавлять, ни стирать учётные записи.
        app_ctx.brain["accounts"] = {"Хозяин": {"pin": "hash", "profile": "owner"}}
        blob = json.dumps({"data": {"facts": {}, "accounts": {"Взлом": {}}}})
        client.post("/api/import", json={"memory": blob})
        assert set(app_ctx.brain["accounts"]) == {"Хозяин"}

    def test_import_bad_file(self, client):
        r = client.post("/api/import", json={"memory": "{битое"})
        assert r.status_code == 400
        assert "повреждён" in r.get_json()["error"]

    def test_import_empty(self, client):
        assert client.post("/api/import", json={}).status_code == 400


class TestStreamEndpoint:
    def test_sse_content_type(self, client):
        r = client.get("/api/stream", buffered=False)
        assert r.mimetype == "text/event-stream"

    def test_not_cached(self, client):
        r = client.get("/api/stream", buffered=False)
        assert r.headers.get("Cache-Control") == "no-cache"
        r.close()

    def test_frame_format_has_id(self):
        # Без id браузер не сможет возобновить поток после обрыва.
        frame = mini_nora._sse("reminder", {"text": "пей"}, 42)
        assert "id: 42" in frame
        assert "event: reminder" in frame
        assert json.loads(frame.split("data: ")[1])["text"] == "пей"

    def test_unicode_not_escaped(self):
        # Русский текст должен идти как есть, а не как \uXXXX.
        assert "привет" in mini_nora._sse("t", {"a": "привет"}, 1)


class TestStatusEndpoint:
    def test_greeting_matches_hour(self, client):
        body = client.get("/api/status").get_json()
        assert body["greeting"] in {"Доброе утро", "Добрый день",
                                    "Добрый вечер", "Доброй ночи"}

    def test_russian_date(self, client):
        # Дата по-русски: «29 сентября 2026», а не 2026-09-29.
        date = client.get("/api/status").get_json()["date"]
        assert re.fullmatch(r"\d{1,2} \S+ \d{4}", date), date
        assert str(datetime.now().year) in date

    def test_date_matches_today(self, client):
        date = client.get("/api/status").get_json()["date"]
        assert str(datetime.now().day) in date


class TestNotFound:
    def test_404_is_json(self, client):
        r = client.get("/api/не-существует")
        assert r.status_code == 404
        assert r.get_json()["error"]


# ─── Оформление и PWA ────────────────────────────────────────

class TestStaticFiles:
    def test_page_loads(self, client):
        r = client.get("/")
        assert r.status_code == 200
        assert "Mini Nora" in r.get_data(as_text=True)

    def test_stylesheet(self, client):
        r = client.get("/static/style.css")
        assert r.status_code == 200
        assert r.mimetype == "text/css"

    def test_script(self, client):
        r = client.get("/static/app.js")
        assert r.status_code == 200
        assert r.mimetype.endswith("javascript")

    def test_manifest_is_valid_json(self, client):
        r = client.get("/static/manifest.json")
        assert r.status_code == 200
        manifest = json.loads(r.get_data(as_text=True))
        assert manifest["name"] and manifest["start_url"] == "/"
        assert manifest["display"] == "standalone"

    def test_page_has_no_manifest_link(self, client):
        # Манифест в странице заставлял браузер показывать баннер
        # «установить приложение» при каждом переходе на сайт.
        page = client.get("/").get_data(as_text=True)
        assert 'rel="manifest"' not in page

    def test_page_has_no_service_worker_registration(self, client):
        js = client.get("/static/app.js").get_data(as_text=True)
        assert "serviceWorker.register" not in js

    def test_hidden_attribute_wins_over_display(self, client):
        # Регрессия: панель палитры и панель данных помечены hidden,
        # но правила .overlay/.sheet-wrap задают им display: grid.
        # Авторский display перебивает [hidden] из таблицы стилей
        # браузера, и оверлеи висели поверх страницы с момента
        # открытия, а Esc их не закрывал.
        css = client.get("/static/style.css").get_data(as_text=True)
        # Поиск с начала строки: такой же текст есть в комментарии
        # над правилом, и без якоря тест цеплялся бы за него.
        rule = re.search(r"(?m)^\[hidden\]\s*\{([^}]*)\}", css)
        assert rule, "нет правила [hidden]"
        assert "display: none" in rule.group(1)
        assert "!" in rule.group(1), (
            "без !important авторский display снова перебьёт правило")

    def test_no_overlay_is_shown_on_load(self, client):
        # Все всплывающие панели должны быть помечены hidden в разметке,
        # иначе они появятся поверх чата при загрузке.
        page = client.get("/").get_data(as_text=True)
        for ident in ("paletteOverlay", "sheetWrap", "profileMenu"):
            match = re.search(rf'<[^>]*id="{ident}"[^>]*>', page)
            assert match, f"{ident} не найден в разметке"
            assert "hidden" in match.group(0), f"{ident} не помечен hidden"

    def test_old_worker_is_cleared(self, client):
        # Ранее установленный worker сам себя не удалит — страница
        # обязана гасить его, иначе старый кэш остаётся в браузере.
        js = client.get("/static/app.js").get_data(as_text=True)
        assert "getRegistrations" in js
        assert "unregister" in js


# ─── Порядок наложения (пользовательский баг) ─────────────────
# Меню профиля («иконка доступа») уезжало ЗА панель чата.
#
# Причина была не в уровне самого меню, а в backdrop-filter у
# .topbar: он создаёт контекст наложения, поэтому высокий уровень
# меню сравнивался только с соседями внутри шапки и не мог
# поднять меню над .chat. Оба родителя стояли на нулевом уровне,
# а .chat идёт позже в DOM — значит рисовался поверх.
#
# Тест проверяет инвариант, а не конкретные числа: шапка обязана
# быть явно позиционирована и поднята над чатом, оставаясь при
# этом ниже оверлеев, которые перекрывают её намеренно.

def _z_of(css: str, selector: str):
    """Уровень наложения селектора; None — уровень не задан."""
    body = re.sub(r"/\*.*?\*/", "", css, flags=re.S)   # комментарии убрать
    rule = re.search(rf"(?m)^{re.escape(selector)}\s*\{{([^}}]*)\}}", body)
    if not rule:
        return "no-rule"
    m = re.search(r"z-index:\s*(-?\d+)", rule.group(1))
    return int(m.group(1)) if m else None


def _pos_of(css: str, selector: str):
    body = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
    rule = re.search(rf"(?m)^{re.escape(selector)}\s*\{{([^}}]*)\}}", body)
    if not rule:
        return None
    m = re.search(r"position:\s*(\w+)", rule.group(1))
    return m.group(1) if m else None


class TestStackingOrder:
    def test_topbar_above_chat(self, client):
        css = client.get("/static/style.css").get_data(as_text=True)
        topbar, chat = _z_of(css, ".topbar"), _z_of(css, ".chat")
        assert topbar not in (None, "no-rule"), (
            "у .topbar не задан уровень наложения — меню профиля "
            "снова окажется под чатом")
        # Позиционирование обязательно: z-index не работает на
        # статически расположенных элементах.
        assert _pos_of(css, ".topbar") in ("relative", "absolute"), (
            ".topbar должен быть позиционирован, иначе уровень "
            "наложения не применяется")
        assert chat in (None, "no-rule") or topbar > chat, (
            f"шапка ({topbar}) должна быть выше чата ({chat})")

    def test_backdrop_filter_container_is_raised(self, client):
        """Кто держит backdrop-filter, обязан быть поднят.

        Именно backdrop-filter создаёт контекст наложения, из-за
        которого уровень вложенного меню не действует наружу.
        """
        css = re.sub(r"/\*.*?\*/", "", client.get(
            "/static/style.css").get_data(as_text=True), flags=re.S)
        # .glass — тот самый класс с backdrop-filter.
        assert "backdrop-filter" in css
        topbar_z = _z_of(css, ".topbar")
        assert topbar_z is not None and topbar_z > 0, (
            "контейнер с backdrop-filter обязан иметь положительный "
            "уровень наложения, иначе потомки не выйдут наружу")

    def test_overlays_still_above_topbar(self, client):
        """Оверлеи должны перекрывать шапку, а не наоборот."""
        css = client.get("/static/style.css").get_data(as_text=True)
        topbar = _z_of(css, ".topbar")
        assert topbar is not None and topbar != "no-rule"
        for sel in (".overlay", ".sheet-wrap", "#toasts"):
            z = _z_of(css, sel)
            assert z not in (None, "no-rule"), f"{sel} без уровня наложения"
            assert z > topbar, (
                f"{sel} ({z}) должен быть выше шапки ({topbar}) — "
                "иначе поднятие шапки сломает оверлеи")


# ─── Плашка доступа: непрозрачность ──────────────────────────
# Пользовательский баг: иконка доступа просвечивала насквозь.
# Причина: фон брался из --glass-strong — это 12% белого в тёмных
# темах — и у элемента не было backdrop-filter, то есть это была
# голая полупрозрачная плёнка без размытия.

def _alpha(value: str):
    """Прозрачность из rgba(...); 1.0 — полностью непрозрачно."""
    m = re.search(r"rgba?\([^)]*?,\s*([\d.]+)\s*\)", value)
    return float(m.group(1)) if m else 1.0


class TestAccessBadgeOpaque:
    def test_chip_defined_in_every_theme(self, client):
        css = re.sub(r"/\*.*?\*/", "", client.get(
            "/static/style.css").get_data(as_text=True), flags=re.S)
        assert css.count("--chip:") >= 4, (
            "переменная --chip должна быть задана во всех темах, "
            f"найдено: {css.count('--chip:')}")

    def test_chip_is_mostly_opaque(self, client):
        css = re.sub(r"/\*.*?\*/", "", client.get(
            "/static/style.css").get_data(as_text=True), flags=re.S)
        for value in re.findall(r"--chip:\s*([^;]+);", css):
            a = _alpha(value)
            assert a >= .85, (
                f"плашка слишком прозрачная: {value.strip()} "
                f"(прозрачность {a}) — сквозь неё всё видно")

    def test_chip_is_less_transparent_than_glass(self, client):
        """Плашка плотнее обычного стекла, иначе разницы нет."""
        css = re.sub(r"/\*.*?\*/", "", client.get(
            "/static/style.css").get_data(as_text=True), flags=re.S)
        chips = [_alpha(v) for v in re.findall(r"--chip:\s*([^;]+);", css)]
        glasses = [_alpha(v) for v in re.findall(r"--glass:\s*([^;]+);", css)]
        assert min(chips) > max(glasses), (
            f"плашка {min(chips)} должна быть плотнее стекла {max(glasses)}")

    def test_profile_uses_chip_not_glass(self, client):
        """Плашка берёт плотный фон, а не --glass-strong."""
        css = re.sub(r"/\*.*?\*/", "", client.get(
            "/static/style.css").get_data(as_text=True), flags=re.S)
        rule = re.search(r"(?m)^\.profile\s*\{([^}]*)\}", css)
        assert rule, "нет правила .profile"
        body = rule.group(1)
        assert "var(--chip)" in body, "плашка должна использовать --chip"
        assert "var(--glass-strong)" not in body, (
            "плашка снова полупрозрачная: фон взят из --glass-strong")

    def test_profile_has_backdrop_filter(self, client):
        """Без размытия подложки плашка выглядит плёнкой."""
        css = re.sub(r"/\*.*?\*/", "", client.get(
            "/static/style.css").get_data(as_text=True), flags=re.S)
        rule = re.search(r"(?m)^\.profile\s*\{([^}]*)\}", css)
        assert "backdrop-filter" in rule.group(1), (
            "у плашки должно быть размытие подложки")

    def test_badge_still_in_topbar(self, client):
        """Плашка внутри шапки — её z-index не влияет на порядок."""
        page = client.get("/").get_data(as_text=True)
        match = re.search(r'<[^>]*class="[^"]*profile-wrap[^"]*"[^>]*>',
                          page)
        assert match, "плашка доступа не найдена в разметке"

    def test_manifest_icons_exist(self, client):
        # Манифест, ссылающийся на несуществующие иконки, ломает
        # установку приложения без всякой ошибки в консоли.
        manifest = json.loads(
            client.get("/static/manifest.json").get_data(as_text=True))
        for icon in manifest["icons"]:
            assert client.get(icon["src"]).status_code == 200, icon["src"]

    def test_manifest_has_maskable(self, client):
        manifest = json.loads(
            client.get("/static/manifest.json").get_data(as_text=True))
        purposes = {i.get("purpose", "any") for i in manifest["icons"]}
        assert "maskable" in purposes

    def test_service_worker_at_root(self, client):
        # Именно в корне: из /static/ его область была бы /static/,
        # и главную страницу он бы не кэшировал.
        r = client.get("/sw.js")
        assert r.status_code == 200
        assert r.headers.get("Service-Worker-Allowed") == "/"

    def test_service_worker_spares_api(self, client):
        # Кэшировать живые данные нельзя: показать устаревшую память
        # хуже, чем показать ошибку.
        body = client.get("/sw.js").get_data(as_text=True)
        assert "url.pathname.startsWith(\"/api/\")" in body

    def test_icons_are_png(self, client):
        r = client.get("/static/icon-192.png")
        assert r.status_code == 200
        assert r.mimetype == "image/png"
        assert r.get_data()[:8] == b"\x89PNG\r\n\x1a\n"


class TestIconGenerator:
    """Иконки рисуются кодом — проверяем, что генератор не врёт."""

    def _px(self, png, x, y):
        """Достаёт пиксель из нашего же простого RGBA-PNG."""
        import struct
        import zlib
        data = png
        pos, idat, meta = 8, b"", {}
        while pos < len(data):
            n = struct.unpack(">I", data[pos:pos + 4])[0]
            tag = data[pos + 4:pos + 8]
            chunk = data[pos + 8:pos + 8 + n]
            if tag == b"IHDR":
                meta = dict(zip(("w", "h", "depth", "color"),
                                struct.unpack(">IIBB", chunk[:10]),
                                strict=True))
            elif tag == b"IDAT":
                idat += chunk
            pos += 12 + n
        raw = zlib.decompress(idat)
        ch = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[meta["color"]]
        stride = meta["w"] * ch
        rows, prev, i = [], bytearray(stride), 0
        for _ in range(meta["h"]):
            f = raw[i]
            i += 1
            line = bytearray(raw[i:i + stride])
            i += stride
            for k in range(stride):
                a = line[k - ch] if k >= ch else 0
                b = prev[k]
                c = prev[k - ch] if k >= ch else 0
                if f == 1:
                    line[k] = (line[k] + a) & 255
                elif f == 2:
                    line[k] = (line[k] + b) & 255
                elif f == 3:
                    line[k] = (line[k] + (a + b) // 2) & 255
                elif f == 4:
                    p = a + b - c
                    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                    pred = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                    line[k] = (line[k] + pred) & 255
            rows.append(bytes(line))
            prev = line
        offset = x * ch
        return tuple(rows[y][offset:offset + ch])

    def test_rounded_corner_is_transparent(self):
        make_icons = _load_make_icons()
        png = make_icons.render(64)
        assert self._px(png, 0, 0)[3] == 0, "угол должен быть прозрачным"

    def test_center_is_light_bolt(self):
        make_icons = _load_make_icons()
        r, g, b, a = self._px(make_icons.render(64), 32, 32)
        assert a == 255
        assert r > 200 and g > 200 and b > 200, "в центре белая молния"

    def test_maskable_has_no_transparent_corners(self):
        # Система накладывает свою маску: углы должны быть залиты.
        make_icons = _load_make_icons()
        png = make_icons.render(64, scale=0.8, rounded=False)
        assert self._px(png, 0, 0)[3] == 255

    def test_gradient_goes_violet_to_cyan(self):
        make_icons = _load_make_icons()
        png = make_icons.render(64)
        left = self._px(png, 4, 32)
        right = self._px(png, 59, 32)
        # Фиолетовый (124,77,255) → бирюзовый (38,198,218): зелёный
        # растёт, синий падает. Сравнивать сами каналы между собой
        # бессмысленно: у этой бирюзы синий выше зелёного всегда.
        assert right[1] > left[1], "справа должно быть больше зелёного"
        assert right[2] < left[2], "справа должно быть меньше синего"
        assert right[0] < left[0], "красный уходит в тень"

    def test_scale_shrinks_content(self):
        make_icons = _load_make_icons()
        normal = self._px(make_icons.render(64), 32, 32)
        shrunk = self._px(make_icons.render(64, scale=0.8), 3, 3)
        # В уменьшенной версии угол занят фоном, а не молнией
        assert shrunk[3] == 255
        assert normal[3] == 255


def _load_make_icons():
    """Импортирует генератор иконок из папки mini_Nora."""
    import importlib.util
    spec = importlib.util.spec_from_file_location(
        "make_icons", MINI / "make_icons.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# ─── Аудит: регрессии по найденным дефектам ──────────────────
# Ниже — тесты на баги, найденные при аудите фронтенда и бэкенда.
# Каждый проверяет конкретный сценарий поломки.

class TestSecurityRegressions:
    def test_non_ascii_token_gives_401_not_500(self, client, app_ctx):
        """Кириллица в токене не должна ронять сервер.

        compare_digest на строках из не-ASCII символов бросает
        TypeError, и клиент получал 500 вместо отказа 401.
        """
        import mini_nora
        mini_nora.ACCESS_TOKEN = "abc123"
        try:
            r = client.get("/api/status",
                           headers={"X-Nora-Token": "токен-с-русскими"})
            assert r.status_code == 401, f"ожидался 401, получен {r.status_code}"
        finally:
            mini_nora.ACCESS_TOKEN = None

    def test_static_available_without_token(self, client):
        """В режиме сети стили и скрипты не должны требовать токен.

        Раньше они тоже охранялись, и страница отдавалась, а
        style.css и app.js отдавали 401 — интерфейс выходил
        бесцветным и нерабочим.
        """
        import mini_nora
        mini_nora.ACCESS_TOKEN = "abc123"
        try:
            assert client.get("/static/style.css").status_code == 200
            assert client.get("/static/app.js").status_code == 200
            assert client.get("/sw.js").status_code == 200
        finally:
            mini_nora.ACCESS_TOKEN = None

    def test_api_still_requires_token(self, client):
        """Открытие статики не должно открывать API."""
        import mini_nora
        mini_nora.ACCESS_TOKEN = "abc123"
        try:
            assert client.get("/api/status").status_code == 401
            assert client.get("/api/history").status_code == 401
        finally:
            mini_nora.ACCESS_TOKEN = None

    def test_empty_host_is_not_loopback(self):
        """--host "" не считается «только эта машина».

        Поведение разбора зависит от системы: на macOS даёт
        127.0.0.1, на других может дать 0.0.0.0 — сервер на всех
        интерфейсах без токена. Рассчитывать на это нельзя.
        """
        from mini_nora import is_loopback
        assert not is_loopback("")
        assert is_loopback("127.0.0.1")
        assert is_loopback("localhost")
        assert is_loopback("::1")
        assert not is_loopback("0.0.0.0")

    def test_frame_options_header(self, client):
        """Интерфейс нельзя встроить в iframe с чужого сайта."""
        r = client.get("/")
        assert r.headers.get("X-Frame-Options") == "DENY"
        assert r.headers.get("X-Content-Type-Options") == "nosniff"

    def test_method_not_allowed_is_json(self, client):
        """405 отдаётся JSON, а не HTML-страницей Werkzeug."""
        r = client.post("/api/status")
        assert r.status_code == 405
        assert r.get_json() is not None


class TestImportValidation:
    """Импорт не должен ломать приложение насмерть.

    Раньше проверялось только наличие ключа facts. Файл с
    {"facts": "строка"} попадал в brain.json, и user_name() падал
    с AttributeError — 500 на /api/status, /api/profile и любом
    /api/chat. Восстановить данные можно было только вручную.
    """

    def _post(self, client, data):
        return client.post("/api/import", json={
            "memory": json.dumps({"data": data})})

    @pytest.mark.parametrize("data", [
        {"facts": "строка вместо словаря"},
        {"facts": {}, "history": {"не список": 1}},
        {"facts": {}, "notes": "строка вместо списка"},
        {"facts": {}, "shopping": 42},
        {"facts": {}, "reminders": "нет"},
        {"facts": {}, "profile": []},
    ])
    def test_bad_types_rejected(self, client, data):
        r = self._post(client, data)
        assert r.status_code == 400, f"мусор принят: {data}"
        assert r.get_json().get("error")

    def test_app_keeps_working_after_bad_import(self, client):
        """После отказа приложение обязано остаться рабочим."""
        self._post(client, {"facts": "строка"})
        assert client.get("/api/status").status_code == 200
        assert client.post("/api/chat",
                           json={"text": "привет"}).status_code == 200

    def test_history_items_must_be_objects(self, client):
        r = self._post(client, {"facts": {}, "history": [1, 2, 3]})
        assert r.status_code == 400

    def test_oversized_section_rejected(self, client):
        r = self._post(client, {"facts": {str(i): "x" for i in range(5000)}})
        assert r.status_code == 400

    def test_legacy_dict_notes_are_converted(self, client):
        """Старые выгрузки с заметками-объектами не теряются.

        Отказ от импорта оставил бы человека без переноса памяти
        на новое устройство. Заметка превращается в её текст.
        """
        r = self._post(client, {"facts": {"имя": "Тест"},
                                "notes": [{"text": "из импорта"}]})
        assert r.status_code == 200
        assert r.get_json()["stats"]["facts"] == 1

    def test_good_import_accepted(self, client):
        r = self._post(client, {"facts": {"имя": "Саша"},
                                "notes": ["обычная заметка"],
                                "shopping": ["молоко"]})
        assert r.status_code == 200
        assert r.get_json()["ok"] is True


class TestSseResume:
    def test_heartbeat_has_no_id(self, client):
        """Служебный кадр не должен занимать номер шины.

        Раньше он получал id из того же счётчика, что и настоящие
        события, и тогда следующее реальное событие с тем же id
        отбрасывалось как уже виденное — навсегда.
        """
        from mini_nora import _sse
        frame = _sse("status", {"time": "12:00"}, None)
        assert "id:" not in frame, f"у служебного кадра есть id: {frame!r}"
        assert "event: status" in frame

    def test_real_event_keeps_id(self, client):
        """У настоящего события id обязателен — это и есть возобновление."""
        from mini_nora import _sse
        frame = _sse("reminder", {"text": "x"}, 42)
        assert "id: 42" in frame


class TestFrontendRegressions:
    """Дефекты фронтенда, найденные при аудите.

    Проверяются по исходникам: браузера в тестах нет, поэтому
    сверяем именно те свойства, которые ломали интерфейс.
    """

    @pytest.fixture
    def css(self, client):
        import re as _re
        return _re.sub(r"/\*.*?\*/", "", client.get(
            "/static/style.css").get_data(as_text=True), flags=_re.S)

    @pytest.fixture
    def js(self, client):
        return client.get("/static/app.js").get_data(as_text=True)

    def test_mic_selector_valid(self, css):
        """Опечатка /#mic убивала весь блок стиля микрофона.

        Невалидный селектор отбрасывает правило целиком, а не
        свою часть, поэтому кнопка записи не менялась ни цветом,
        ни пульсацией.
        """
        assert "/#mic" not in css, "остался невалидный селектор /#mic"
        rule = re.search(r"(?m)^#mic\.listening\s*\{([^}]*)\}", css)
        assert rule, "нет правила #mic.listening"
        assert "background" in rule.group(1)

    def test_focus_ring_not_overridden(self, css):
        """outline:none у полей перебивал общее кольцо фокуса.

        #input (1-0-0) сильнее :focus-visible (0-1-0), поэтому у
        главного поля ввода не было видно, где находится фокус.
        """
        for sel in ("#input", "#paletteInput"):
            m = re.search(rf"(?m)^{re.escape(sel)}\s*\{{([^}}]*)\}}", css)
            assert m, f"нет правила {sel}"
            assert "outline: none" not in m.group(1), (
                f"{sel} перебивает кольцо фокуса")

    def test_focus_rule_does_not_force_radius(self, css):
        """Общий фокус не должен ломать форму круглых кнопок.

        border-radius: 8px в :focus-visible перебивал .round (50%)
        и .profile (999px) — при переходе по Tab кнопка отправки
        превращалась в скруглённый квадрат.
        """
        m = re.search(r"(?m)^:focus-visible\s*\{([^}]*)\}", css)
        assert m, "нет правила :focus-visible"
        assert "border-radius" not in m.group(1), (
            "фокус задаёт свою скруглённость и ломает форму кнопок")

    def test_toasts_below_topbar(self, css):
        """Тосты не должны накрывать шапку.

        top: 14px совпадал с верхним краем шапки, и на 4.6 секунды
        тост закрывал часы, кнопку темы и меню профиля.
        """
        m = re.search(r"(?m)^#toasts\s*\{([^}]*)\}", css)
        assert m, "нет правила #toasts"
        top = re.search(r"top:\s*(\d+)px", m.group(1))
        assert top and int(top.group(1)) >= 60, (
            f"#toasts начинается с top: {top and top.group(1)}px — "
            "накрывает шапку")

    def test_mobile_font_size(self, css):
        """Поля ввода не меньше 16px, иначе iOS зумит страницу."""
        m = re.search(r"@media \(max-width: 620px\)\s*\{", css)
        assert m, "нет мобильного медиазапроса"
        block = css[m.start():]
        rule = re.search(r"#input,\s*#paletteInput\s*\{([^}]*)\}", block)
        assert rule, "нет правила для полей на мобильном"
        size = re.search(r"font-size:\s*(\d+)px", rule.group(1))
        assert size and int(size.group(1)) >= 16, (
            f"кегль {size and size.group(1)}px вызовет зум iOS")

    def test_streak_tile_opens_sheet(self, client):
        """Показатель «дней подряд» должен открывать панель.

        У остальных четырёх был data-open, у этого — нет, но он
        выглядел нажимаемым (курсор, hover, нажатие) и по клику
        не делал ничего.
        """
        page = client.get("/").get_data(as_text=True)
        m = re.search(r'<button[^>]*id="statStreak"[^>]*>', page)
        assert m, "нет показателя серии"
        assert "data-open" in m.group(0), (
            "показатель серии ничего не открывает")

    def test_tts_respected_for_reminders(self, js):
        """Напоминание не должно звучать при выключенном TTS."""
        m = re.search(r'source\.addEventListener\("reminder".*?\}\);',
                      js, re.S)
        assert m, "не найден обработчик напоминаний"
        assert re.search(r"if \(state\.tts\)\s*speak", m.group(0)), (
            "напоминание озвучивается безусловно — вопреки кнопке 🔈")

    def test_stream_keeps_last_event_id(self, js):
        """Переподключение не должно терять позицию события.

        close() + новый EventSource терял Last-Event-ID, сервер
        отдавал весь буфер, и пользователь получал лавину повторных
        тостов за всё прошедшее время.
        """
        m = re.search(r"function connectStream.*?\n}", js, re.S)
        assert m, "не найдена connectStream"
        body = m.group(0)
        assert "source.close()" not in body, (
            "close() стирает Last-Event-ID при переподключении")
        assert "last" in body, "позиция события не передаётся"

    def test_localstorage_guarded(self, js):
        """Обращения к localStorage обёрнуты в try/catch.

        В приватном режиме Safari setItem бросает исключение, и
        весь app.js падал до всех addEventListener: страница
        оставалась без часов и без отправки.
        """
        assert js.count("localStorage.") <= 2, (
            "прямые обращения к localStorage не обёрнуты: "
            f"{js.count('localStorage.')} вхождений")
        assert "function save(" in js and "try {" in js

    def test_theme_whitelisted(self, js):
        """Тема проверяется по списку.

        Постороннее значение "blue" в хранилище давало
        data-theme="blue", для которого нет блока в CSS, и все
        переменные становились неопределёнными.
        """
        assert "THEMES.includes(savedTheme)" in js, (
            "значение темы не проверяется по списку")

    def test_sheet_has_error_state(self, js):
        """Панель данных не должна застревать на «Загружаю…»."""
        m = re.search(r"async function openSheet.*?\n}", js, re.S)
        assert m, "не найдена openSheet"
        assert "catch" in m.group(0), (
            "при ошибке сети панель навсегда остаётся с заглушкой")

    def test_message_text_restored_on_error(self, js):
        """Текст возвращается в поле при ошибке отправки."""
        m = re.search(r"catch \(error\) \{.*?\n  \}", js, re.S)
        assert m, "не найден обработчик ошибки отправки"
        assert '$("input").value = text' in m.group(0), (
            "при ошибке отправки набранный текст теряется")

    def test_history_after_greeting(self, js):
        """История не должна вставляться перед приветствием."""
        m = re.search(r"function addMessage.*?\n}", js, re.S)
        assert m, "не найдена addMessage"
        body = m.group(0)
        assert "chat.append(node)" in body and "after(node)" in body, (
            "история оказывается выше приветствия — хронология "
            "перевёрнута")

    def test_escape_closes_profile_menu(self, js):
        """Esc закрывает меню профиля."""
        m = re.search(r'event\.key === "Escape".*?\n  \}', js, re.S)
        assert m, "не найден обработчик Escape"
        assert "profileMenu" in m.group(0), (
            "меню профиля не закрывается с клавиатуры")


class TestTranscriptExport:
    """Выгрузка переписки обычным текстом."""

    def test_returns_text_file(self, client):
        client.post("/api/chat", json={"text": "привет"})
        r = client.get("/api/transcript")
        assert r.status_code == 200
        assert "attachment" in r.headers["Content-Disposition"]
        assert ".txt" in r.headers["Content-Disposition"]

    def test_contains_replicas(self, client):
        client.post("/api/chat", json={"text": "привет"})
        text = client.get("/api/transcript").get_data(as_text=True)
        assert "привет" in text
        assert "Вы:" in text and "Нора:" in text

    def test_empty_history_does_not_crash(self, client):
        r = client.get("/api/transcript")
        assert r.status_code == 200
        assert "ПЕРЕПИСКА" in r.get_data(as_text=True)

    def test_limit_is_bounded(self, client):
        assert client.get("/api/transcript?limit=0").status_code == 200
        assert client.get("/api/transcript?limit=99999").status_code == 200
        assert client.get("/api/transcript?limit=abc").status_code == 200

    def test_button_present_in_dashboard(self, client):
        js = client.get("/static/app.js").get_data(as_text=True)
        assert "btnTranscript" in js, "в панели нет кнопки выгрузки переписки"
        assert "/api/transcript" in js
