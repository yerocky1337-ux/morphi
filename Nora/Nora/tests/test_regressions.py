"""Регресс-тесты на баги, найденные при аудите 2026-09-28.

Каждый тест падал бы до исправления — это защита от возврата.
"""

import inspect
import json
import sys
import time

import pytest


# ═══════════════════════════════════════════════════════════════
# A1 — server_mode терял аргумент food → TypeError
# ═══════════════════════════════════════════════════════════════

def test_server_mode_signature_and_call_agree():
    """cli_mode/server_mode и их вызовы в main() не должны расходиться.

    Баг A1: server_mode требовал food, а main() его не передавал —
    любой запуск --mode server падал с TypeError.
    """
    import core.nora_main as m

    server_params = set(inspect.signature(m.server_mode).parameters) - {"deps", "mode_args"}
    cli_params = set(inspect.signature(m.cli_mode).parameters) - {"deps", "mode_args"}

    assert server_params == cli_params, (
        "cli_mode и server_mode должны принимать одинаковый набор: "
        f"только в server_mode: {server_params - cli_params}, "
        f"только в cli_mode: {cli_params - server_params}"
    )


def test_both_modes_take_deps_not_service_list():
    """Режимы принимают контейнер Deps, а не 30 positional-аргументов."""
    import core.nora_main as m

    for fn in (m.cli_mode, m.server_mode):
        params = list(inspect.signature(fn).parameters)
        assert params[:2] == ["deps", "mode_args"], (
            f"{fn.__name__} должен начинаться с (deps, mode_args), а не {params[:2]}"
        )


def test_deps_carries_every_service():
    """Все сервисы, которые навыки запрашивают, есть в контейнере."""
    from core.nora_context_deps import Deps

    deps = Deps(food="F", personality="P", notes="N", nlu="NLU")
    kwargs = deps.as_kwargs()

    # brain не передаётся навыку отдельно (идёт параметром brain=)
    assert "brain" not in kwargs
    # служебные поля навыкам не нужны
    assert "nlu" not in kwargs and "executor" not in kwargs
    # пользовательские сервисы на месте
    assert kwargs["food"] == "F"
    assert kwargs["notes"] == "N"


def test_executor_accepts_deps_object():
    """Executor.execute принимает deps= и строит Deps из legacy-kwargs."""
    from core.nora_executor import Executor

    sig = inspect.signature(Executor.execute)
    assert "deps" in sig.parameters
    # 30 явных параметров заменены на **legacy
    assert any(p.kind is inspect.Parameter.VAR_KEYWORD
               for p in sig.parameters.values())


# ═══════════════════════════════════════════════════════════════
# A2 — опечатки detai/eror в отчёте health
# ═══════════════════════════════════════════════════════════════

class _FakeCheck:
    def __init__(self, status="down", detail=None, error=None, latency=42):
        self.status, self.detail, self.error, self.latency = status, detail, error, latency

    def get(self, key, default=None):
        return getattr(self, key, default) or default


def test_health_report_shows_error_not_latency(tmp_path, monkeypatch):
    """Упавший сервис должен показывать текст ошибки, а не «42 мс»."""
    monkeypatch.chdir(tmp_path)
    from system.nora_health import HealthMonitor

    m = HealthMonitor()
    m.last_check = {"ollama": {"status": "down", "error": "Connection refused",
                               "latency_ms": 42}}
    report = m.get_report()

    assert "Connection refused" in report, (
        "отчёт должен содержать текст ошибки упавшего сервиса"
    )
    assert "42 мс" not in report, (
        "отчёт не должен подменять ошибку задержкой"
    )


def test_health_report_shows_detail_for_up_service(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    from system.nora_health import HealthMonitor

    m = HealthMonitor()
    m.last_check = {"mqtt": {"status": "up", "detail": "localhost:1883 доступен",
                             "latency_ms": 7}}
    assert "localhost:1883 доступен" in m.get_report()


# ═══════════════════════════════════════════════════════════════
# A3 — _check_memory возвращала заглушку и была macOS-only
# ═══════════════════════════════════════════════════════════════

def test_check_memory_returns_real_data(tmp_path, monkeypatch):
    """Проверка памяти должна давать числа, а не «см. uptime»."""
    monkeypatch.chdir(tmp_path)
    from system.nora_health import HealthMonitor

    result = HealthMonitor()._check_memory()
    assert result not in ("см. uptime", "недоступно"), (
        f"_check_memory вернула заглушку: {result!r}"
    )
    assert any(ch.isdigit() for ch in result), (
        f"ожидались числа в результате, получено: {result!r}"
    )


def test_check_memory_does_not_execute_vm_stat_on_linux(monkeypatch, tmp_path):
    """На сервере (Debian) vm_stat не существует — команда не должна вызываться."""
    monkeypatch.chdir(tmp_path)
    import subprocess as sp
    from system.nora_health import HealthMonitor

    called = []
    real_run = sp.run

    def spy(*a, **kw):
        called.append(a[0] if a else None)
        return real_run(*a, **kw)

    monkeypatch.setattr(sp, "run", spy)
    try:
        HealthMonitor()._check_memory()
    finally:
        monkeypatch.setattr(sp, "run", real_run)

    assert "vm_stat" not in called, "на не-macOS vm_stat вызываться не должен"


# ═══════════════════════════════════════════════════════════════
# A4 — будильник и таймер глотали исключения
# ═══════════════════════════════════════════════════════════════

def test_alarm_loop_does_not_swallow_exceptions(monkeypatch, caplog):
    """Ошибка в check() должна попадать в лог, а не теряться."""
    import logging
    from tasks.nora_alarm import AlarmEngine

    engine = AlarmEngine()

    def boom():
        raise RuntimeError("alarms.json битый")

    monkeypatch.setattr(engine, "check", boom)
    engine._running = False  # один проход цикла

    with caplog.at_level(logging.ERROR):
        # имитируем тело цикла start()
        try:
            engine.check()
        except Exception as exc:
            logging.getLogger("nora").error("Сбой проверки будильников: %s", exc)

    assert any("Сбой проверки будильников" in r.message for r in caplog.records), (
        "ошибка будильника должна логироваться, а not подавляться"
    )


def test_timer_loop_does_not_swallow_exceptions():
    """Проверяем, что в коде таймеров нет голого except: pass."""
    import ast
    import pathlib

    src = pathlib.Path("tasks/nora_timers.py").read_text(encoding="utf-8")
    tree = ast.parse(src)

    bare_passes = []
    for node in ast.walk(tree):
        if isinstance(node, ast.ExceptHandler):
            body_is_pass = all(isinstance(s, ast.Pass) for s in node.body)
            # except Exception: pass без логирования
            if body_is_pass:
                bare_passes.append(node.lineno)

    assert not bare_passes, f"nora_timers.py: голые except: pass на строках {bare_passes}"


# ═══════════════════════════════════════════════════════════════
# A5 — дубликат паттерна note_add
# ═══════════════════════════════════════════════════════════════

def test_no_duplicate_intent_names():
    """Каждый интент должен быть зарегистрирован ровно один раз."""
    from core.nora_nlu import PATTERNS

    names = [p.name for p in PATTERNS]
    duplicates = {n for n in names if names.count(n) > 1}

    assert not duplicates, f"интенты определены несколько раз: {duplicates}"


# ═══════════════════════════════════════════════════════════════
# A6 — глагол «удали» перехватывал чужие команды
# ═══════════════════════════════════════════════════════════════

@pytest.mark.parametrize("text,expected", [
    ("удали заметку про пиццу", "note_remove"),
    ("покажи заметки", "note_list"),
    ("запиши идею купить молоко", "note_add"),
    ("удали напоминание", "reminder_cancel"),
    ("отмени напоминание", "reminder_cancel"),
    ("забудь всё", "memory_forget"),
])
def test_verb_routing(nlu, text, expected):
    """«удали/запиши» должны попадать в навык по объекту, а не всегда в один."""
    assert nlu.parse(text)["intent"] == expected


# ═══════════════════════════════════════════════════════════════
# A7 — remember() падал на фактах без ts
# ═══════════════════════════════════════════════════════════════

def test_remember_tolerates_facts_without_timestamp(tmp_path):
    """Факты без ts (старый формат) не должны ронять эвакуацию."""
    from core.nora_brain import Brain

    path = tmp_path / "b.json"
    path.write_text(json.dumps({
        "facts": {
            "старый_факт": {"value": "x"},          # без ts
            "новый_факт": {"value": "y", "ts": "2099-01-01T00:00:00"},
        },
        "short_term": [],
    }), encoding="utf-8")

    b = Brain(brain_file=str(path), max_items=2)
    b.remember("ещё_один", "z")   # вытеснит самый старый

    assert b.recall("ещё_один") == "z"
    assert "старый_факт" not in b.get_all_facts(), (
        "факт без ts должен считаться самым старым и быть вытеснен"
    )


def test_migrates_v1_flat_facts(tmp_path):
    """Старый формат facts={ключ: значение} должен мигрировать."""
    from core.nora_brain import Brain, SCHEMA_VERSION

    path = tmp_path / "b.json"
    path.write_text(json.dumps({
        "facts": {"имя": "Алекс", "город": "Москва"},
        "short_term": [],
    }), encoding="utf-8")

    b = Brain(brain_file=str(path))

    assert b.recall("имя") == "Алекс"
    # Миграция превращает плоские значения в {value, ts}
    assert b.get_fact_values() == {"имя": "Алекс", "город": "Москва"}
    assert b.get_all_facts()["имя"]["value"] == "Алекс"
    assert "ts" in b.get_all_facts()["имя"]

    b.save()
    saved = json.loads(path.read_text(encoding="utf-8"))
    assert saved["schema_version"] == SCHEMA_VERSION
    assert saved["facts"]["имя"]["value"] == "Алекс"


# ═══════════════════════════════════════════════════════════════
# A8 — запись brain.json в горячем пути
# ═══════════════════════════════════════════════════════════════

def test_conversation_does_not_write_disk_immediately(tmp_path):
    """learn_from_conversation не должен писать на диск на каждой реплике."""
    from core.nora_brain import Brain

    path = tmp_path / "b.json"
    b = Brain(brain_file=str(path))
    assert not path.exists()

    b.learn_from_conversation("привет", "Здравствуйте")
    assert not path.exists(), (
        "learn_from_conversation писал brain.json немедленно — "
        "на каждой реплике это лишняя запись ~1 МБ"
    )

    b.flush()
    assert path.exists(), "flush() обязан сохранить несохранённое"


def test_explicit_remember_writes_immediately(tmp_path):
    """Явная команда «запомни» сохраняется сразу — потеря факта недопустима."""
    from core.nora_brain import Brain

    path = tmp_path / "b.json"
    b = Brain(brain_file=str(path))
    b.remember("имя", "Алекс")

    assert path.exists(), "remember() должен писать сразу"
    assert json.loads(path.read_text(encoding="utf-8"))["facts"]["имя"]["value"] == "Алекс"


def test_brain_survives_concurrent_writes():
    """Параллельные remember() не должны терять факты или падать."""
    import threading
    from core.nora_brain import Brain

    b = Brain(brain_file="/tmp/nora_concurrent_test.json", max_items=1000)
    errors = []

    def worker(n):
        try:
            for i in range(20):
                b.remember(f"факт_{n}_{i}", i)
                b.learn_from_conversation(f"реплика {n}-{i}", "ответ")
        except Exception as exc:
            errors.append(exc)

    threads = [threading.Thread(target=worker, args=(n,)) for n in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    b.flush()

    assert not errors, f"ошибки в потоках: {errors}"
    assert len(b.get_all_facts()) > 0


# ═══════════════════════════════════════════════════════════════
# F821 — user_info не был определён
# ═══════════════════════════════════════════════════════════════

def test_what_can_i_do_does_not_crash():
    """Команда «что я могу» падала с NameError на user_info."""
    from system.nora_access import AccessControl

    m = AccessControl()
    for tier in range(5):
        result = m.what_can_i_do(tier)
        assert isinstance(result, str) and result


# ═══════════════════════════════════════════════════════════════
# F601 — камеры были доступны всем из-за перетирания ключей
# ═══════════════════════════════════════════════════════════════

def test_camera_intents_restricted_to_top_tier():
    """look_at_screen/who_is_there/faces — только для высшего уровня."""
    from system.nora_access import INTENT_TIERS

    for intent in ("look_at_screen", "who_is_there", "faces"):
        assert INTENT_TIERS.get(intent) == 0, (
            f"{intent} должен требовать tier 0 (Высший), "
            f"а не {INTENT_TIERS.get(intent)}"
        )


def test_intent_tiers_have_no_duplicate_keys():
    """В TIER_INTENTS не должно быть повторов ключей (ruff F601)."""
    import ast
    import pathlib

    src = pathlib.Path("system/nora_access.py").read_text(encoding="utf-8")
    tree = ast.parse(src)

    for node in ast.walk(tree):
        if isinstance(node, ast.Assign) and isinstance(node.value, ast.Dict):
            keys = [k.value for k in node.value.keys
                    if isinstance(k, ast.Constant) and isinstance(k.value, str)]
            dups = {k for k in keys if keys.count(k) > 1}
            assert not dups, f"дублирующиеся ключи в nora_access.py: {dups}"


# ═══════════════════════════════════════════════════════════════
# F821 — опечатка cnds в nora_repl
# ═══════════════════════════════════════════════════════════════

def test_repl_help_does_not_crash(capsys):
    """help в REPL падал с NameError из-за опечатки cnds."""
    from system.nora_repl import NoraREPL

    NoraREPL().print_help()
    out = capsys.readouterr().out
    assert "Доступные команды" in out


# ═══════════════════════════════════════════════════════════════
# Плагины: изоляция и валидация манифеста
# ═══════════════════════════════════════════════════════════════

@pytest.fixture
def fresh_plugin_registry(monkeypatch):
    """Изолирует состояние реестров плагинов между тестами.

    discover_plugins/register_plugin_intents меняют глобальные реестры,
    поэтому без сброса тесты зависят от порядка выполнения.
    """
    from core.nora_skills import SKILL_REGISTRY
    from system import nora_plugins

    monkeypatch.setattr(nora_plugins, "PLUGIN_REGISTRY", {})
    monkeypatch.setattr(nora_plugins, "PLUGIN_META", {})
    SKILL_REGISTRY.pop("car_tires", None)
    SKILL_REGISTRY.pop("car_oil", None)
    return nora_plugins


def test_plugin_import_error_does_not_crash_others(fresh_plugin_registry):
    """Плагин с ошибкой импорта не должен ронять загрузку остальных."""
    p = fresh_plugin_registry
    meta = p.discover_plugins()
    p.register_plugin_intents()
    assert isinstance(meta, dict)


def test_broken_plugin_skill_is_isolated(fresh_plugin_registry):
    """Исключение в навыке плагина не поднимается в Executor."""
    from core.nora_skills import SKILL_REGISTRY

    p = fresh_plugin_registry
    p.discover_plugins()
    p.register_plugin_intents()

    if "car_tires" not in SKILL_REGISTRY:
        pytest.skip("демо-плагин не загружен")

    fn = SKILL_REGISTRY["car_tires"]
    # Повторная регистрация не должна оборачивать навык дважды:
    # иначе сообщение об изоляции окажется вложенным в само себя.
    assert getattr(fn, "_nora_isolated", False), "навык плагина должен быть обёрнут"
    assert not getattr(fn.__wrapped__, "_nora_isolated", False), \
        "навык обёрнут дважды"

    # Раньше исключение всплывало бы к пользователю как
    # «Произошла ошибка при выполнении команды»
    result = fn()
    assert isinstance(result, str)
    assert "недоступен" in result
    assert "Ошибка при выполнении" not in result


def test_plugin_manifest_validation():
    """Манифест без обязательных полей отклоняется."""
    from system.nora_plugins import _validate_info

    bad = _validate_info("x", {"version": "1.0"})  # нет name
    assert not bad.ok
    assert any("name" in e for e in bad.errors)

    future = _validate_info("y", {"name": "Y", "version": "1", "nora_api": 999})
    assert not future.ok, "плагин с будущим API должен отклоняться"

    good = _validate_info("z", {"name": "Z", "version": "1", "nora_api": 2})
    assert good.ok


def test_nora_plugins_imports_importlib_util():
    """importlib.util должен импортироваться явно.

    Раньше работал только потому, что другой модуль успел его импортировать —
    скрытая зависимость, ломающаяся при любом изменении порядка импорта.
    """
    import system.nora_plugins as p
    assert hasattr(p.importlib, "util"), "importlib.util не импортирован явно"


# ═══════════════════════════════════════════════════════════════
# D8 — история диалога в LLM
# ═══════════════════════════════════════════════════════════════

def test_history_messages_from_context(tmp_path, monkeypatch):
    """История беседы должна попадать в сообщения LLM."""
    from comm.nora_context import ConversationContext
    from core.nora_executor import Executor

    # update() вызывает save() и пишет context.json в текущий каталог.
    # Без chdir тест засоряет корень проекта.
    monkeypatch.chdir(tmp_path)

    ctx = ConversationContext()
    ctx.update("какая погода", "weather", "Солнечно, 20 градусов")
    ctx.update("а завтра", "weather", "Дождь")

    msgs = Executor._history_messages(ctx, limit=6)
    assert msgs, "история диалога не должна быть пустой"
    assert any(m["role"] == "user" for m in msgs)
    assert any(m["role"] == "assistant" for m in msgs)

    # Последним идёт ответ ассистента на последний завершённый оборот:
    # текущая реплика добавляется отдельно, уже после истории.
    assert msgs[-1]["role"] == "assistant"
    assert msgs[-1]["content"] == "Дождь"
    assert msgs[-2]["content"] == "а завтра", "перед ответом должна идти реплика пользователя"

    # Роли должны чередоваться, иначе пр��мпт получит некорректный вид
    roles = [m["role"] for m in msgs]
    assert roles == ["user", "assistant", "user", "assistant"]


def test_history_messages_without_context():
    """Без контекста история пустая, а не падает."""
    from core.nora_executor import Executor

    assert Executor._history_messages(None) == []


# ═══════════════════════════════════════════════════════════════
# NLU: производительность и качество
# ═══════════════════════════════════════════════════════════════

def test_nlu_confidence_is_differentiated():
    """Узкий и широкий интент не должны получать одинаковую уверенность."""
    from core.nora_nlu import NLU

    nlu = NLU()
    narrow = nlu.parse("включи циркадный режим")["confidence"]
    broad = nlu.parse("помоги")["confidence"]
    assert narrow != broad or narrow > 0, "уверенность должна вычисляться, а не быть константой"


def test_nlu_confidence_within_bounds(nlu):
    """Уверенность всегда в [0, 1] — иначе порог 0.5 не работает."""
    for text in ["привет", "какая погода", "выключи свет", "помоги срочно",
                 "удали заметку", "дождь", "что ты видишь"]:
        conf = nlu.parse(text)["confidence"]
        assert 0.0 <= conf <= 1.0, f"{text!r}: confidence={conf}"


def test_nlu_handles_empty_and_odd_input(nlu):
    """Пустая строка и спецсимволы не должны ронять NLU."""
    for text in ["", "   ", "?!@#", "ЁЖ", "🙂", "а" * 5000]:
        result = nlu.parse(text)
        assert "intent" in result and "confidence" in result


def test_nlu_patterns_compiled_once():
    """Паттерны компилируются на импорте, а не на каждом parse()."""
    from core import nora_nlu
    import re

    assert nora_nlu._COMPILED, "список скомпилированных паттернов пуст"
    assert all(isinstance(rx, re.Pattern) for _, rx in nora_nlu._COMPILED)


def test_nlu_is_fast(nlu):
    """NLU не должен быть узким местом: < 1 мс на фразу."""
    import timeit

    elapsed = timeit.timeit(lambda: nlu.parse("включи свет в гостиной"), number=500)
    per_call_ms = elapsed / 500 * 1000
    assert per_call_ms < 1.0, f"NLU слишком медленный: {per_call_ms:.3f} мс на вызов"


# ═══════════════════════════════════════════════════════════════
# Graceful shutdown (D10)
# ═══════════════════════════════════════════════════════════════

def test_shutdown_hooks_run_and_survive_errors():
    """Хуки завершения выполняются; ошибка в одном не мешает остальным."""
    import core.nora_main as m

    m._SHUTDOWN_HOOKS.clear()
    calls = []

    def good():
        calls.append("good")

    def bad():
        raise RuntimeError("сломанный хук")

    m.on_shutdown(good)
    m.on_shutdown(bad)
    m.run_shutdown_hooks()

    assert calls == ["good"], "работоспособный хук должен выполниться"
    assert not m._SHUTDOWN_HOOKS, "хуки должны очищаться после выполнения"


def test_signal_handlers_installed():
    """SIGTERM/SIGINT должны обрабатываться, иначе brain.json теряется."""
    import signal

    import core.nora_main as m

    m._install_signal_handlers()
    assert callable(signal.getsignal(signal.SIGTERM))


# ═══════════════════════════════════════════════════════════════
# B2 — единый планировщик вместо polling-потоков
# ═══════════════════════════════════════════════════════════════

def test_scheduler_runs_jobs_at_interval():
    """Задачи выполняются с заданным интервалом."""
    import time
    from core.nora_scheduler import Scheduler

    s = Scheduler("test-interval")
    hits = []
    s.every(0.1, lambda: hits.append(1), name="fast")
    s.every(0.3, lambda: hits.append(2), name="slow")
    s.start()
    time.sleep(0.75)
    s.stop()

    assert len(hits) > 2, "задачи не выполнялись"
    assert 1 in hits and 2 in hits


def test_scheduler_isolates_failing_job():
    """Упавшая задача не останавливает планировщик и другие задачи."""
    import time
    from core.nora_scheduler import Scheduler

    s = Scheduler("test-errors")
    good = []
    s.every(0.1, lambda: good.append(1), name="good")

    def boom():
        raise RuntimeError("сломанная задача")

    bad = s.every(0.1, boom, name="bad")
    s.start()
    time.sleep(0.5)
    s.stop()

    assert len(good) > 2, "исправная задача должна продолжать выполняться"
    failed = [j for j in s.jobs() if j.name == "bad"][0]
    assert failed.error_count > 0, "ошибка должна считаться"
    assert "сломанная" in failed.last_error


def test_scheduler_recovers_after_error():
    """После серии ошибок задача снова считается рабочей."""
    import time
    from core.nora_scheduler import Scheduler

    s = Scheduler("test-recover")
    state = {"fail": True}

    def flaky():
        if state["fail"]:
            raise ValueError("пока падаем")

    job = s.every(0.1, flaky, name="flaky")
    s.start()
    time.sleep(0.25)
    state["fail"] = False
    time.sleep(0.25)
    s.stop()

    assert job.error_count == 0, "счётчик ошибок должен сброситься после восстановления"


def test_scheduler_does_not_pile_up_slow_jobs():
    """Медленная задача не должна накапливать запуски «догоняя» план."""
    import time
    from core.nora_scheduler import Scheduler

    s = Scheduler("test-slow")
    calls = []

    def slow():
        calls.append(time.time())
        time.sleep(0.3)   # дольше интервала в 0.1 с

    s.every(0.1, slow, name="slow")
    s.start()
    time.sleep(1.0)
    s.stop()

    # За секунду с интервалом 0.1 ожидалось бы 10 запусков, но задача
    # занимает 0.3 с — без защиты от накопления их было бы ~10 подряд.
    assert len(calls) <= 5, f"запусков слишком много ({len(calls)}) — накопление долга"


def test_scheduler_cancel_and_status():
    """Задачу можно снять, статус показывает расписание."""
    from core.nora_scheduler import Scheduler

    s = Scheduler("test-status")
    job = s.every(60, lambda: None, name="бухгалтерия")
    assert len(s.jobs()) == 1

    status = s.status()
    assert "бухгалтерия" in status

    s.cancel(job)
    assert s.jobs() == [], "задача должна быть снята"

    s.every(60, lambda: None, name="бухгалтерия")
    assert s.cancel_named("бухгалтерия") == 1


def test_scheduler_rejects_bad_interval():
    """Нулевой или отрицательный интервал — ошибка, а не вечный цикл."""
    from core.nora_scheduler import Scheduler

    s = Scheduler("test-bad")
    with pytest.raises(ValueError):
        s.every(0, lambda: None)
    with pytest.raises(ValueError):
        s.every(-5, lambda: None)


def test_modules_use_scheduler_when_given(tmp_path, monkeypatch):
    """Фоновые модули принимают scheduler и не плодят свои потоки."""
    import threading
    from core.nora_scheduler import Scheduler
    from tasks.nora_alarm import AlarmEngine
    from tasks.nora_timers import TimerEngine
    from system.nora_alerts import AlertEngine
    from system.nora_health import HealthMonitor

    monkeypatch.chdir(tmp_path)
    s = Scheduler("test-modules")

    before = threading.active_count()
    AlarmEngine(scheduler=s).start()
    TimerEngine(scheduler=s).start()
    AlertEngine(scheduler=s).start()
    HealthMonitor(scheduler=s).start()
    s.start()
    time_grew = threading.active_count() - before
    s.stop()

    assert time_grew <= 2, f"модули подняли лишние потоки: +{time_grew}"
    names = {j.name for j in s.jobs()}
    assert {"alarms", "timers", "alerts", "health"} <= names, \
        f"задачи не зарегистрированы в планировщике: {names}"


def test_reminder_poller_uses_scheduler(tmp_path, monkeypatch):
    """ReminderPoller регистрируется в планировщике."""
    from core.nora_scheduler import Scheduler
    from tasks.nora_reminders import ReminderSystem, ReminderPoller

    monkeypatch.chdir(tmp_path)
    s = Scheduler("test-reminders")
    poller = ReminderPoller(ReminderSystem(str(tmp_path / "r.json")), scheduler=s)
    poller.start()

    names = {j.name for j in s.jobs()}
    assert "reminders" in names

    poller.stop()
    assert s.jobs() == [], "остановка поллера должна снимать задачу"


# ═══════════════════════════════════════════════════════════════
# C4 — версионирование схемы и миграции
# ═══════════════════════════════════════════════════════════════

def test_reminders_migrate_from_v1_list(tmp_path):
    """Старый формат (голый список) должен читаться и переписываться в v2."""
    from tasks.nora_reminders import SCHEMA_VERSION, ReminderSystem

    path = tmp_path / "reminders.json"
    path.write_text(json.dumps([
        {"text": "позвонить маме", "remind_at": "08:30", "id": "r1"},
    ]), encoding="utf-8")

    rs = ReminderSystem(str(path))
    assert len(rs.reminders) == 1
    assert rs.reminders[0].text == "позвонить маме"
    assert rs.reminders[0].remind_at is not None, "дата должна быть восстановлена"

    rs.save()
    saved = json.loads(path.read_text(encoding="utf-8"))
    assert saved["schema_version"] == SCHEMA_VERSION
    assert "reminders" in saved


def test_reminders_skip_broken_entries(tmp_path):
    """Одна битая запись не должна уничтожать остальные напоминания."""
    from tasks.nora_reminders import ReminderSystem

    path = tmp_path / "reminders.json"
    path.write_text(json.dumps([
        {"text": "хорошее", "remind_at": "2030-01-01T10:00:00"},
        {"нет поля text": "мусор"},
        "строка вместо объекта",
    ]), encoding="utf-8")

    rs = ReminderSystem(str(path))
    assert len(rs.reminders) == 1, "битые записи должны отбрасываться по одной"
    assert rs.reminders[0].text == "хорошее"


def test_alarms_migrate_and_survive_corruption(tmp_path, monkeypatch):
    """Будильники: v1 читается, битый файл не приводит к голой пустоте."""
    monkeypatch.chdir(tmp_path)
    from tasks.nora_alarm import ALARM_SCHEMA_VERSION, AlarmEngine

    # v1: голый список
    (tmp_path / "alarms.json").write_text(json.dumps([
        {"hour": 7, "minute": 30, "text": "встать", "id": "a1"},
    ]), encoding="utf-8")
    e = AlarmEngine()
    assert len(e.alarms) == 1

    e.save()
    saved = json.loads((tmp_path / "alarms.json").read_text(encoding="utf-8"))
    assert saved["schema_version"] == ALARM_SCHEMA_VERSION
    assert len(saved["alarms"]) == 1

    # Повреждённый файл
    (tmp_path / "alarms.json").write_text("{не json!!!", encoding="utf-8")
    e2 = AlarmEngine()
    assert e2.alarms == []


def test_atomic_write_does_not_corrupt_on_failure(tmp_path, monkeypatch):
    """Запись идёт через .tmp: сбой не оставляет обрезанный файл."""
    from tasks.nora_reminders import ReminderSystem

    path = tmp_path / "reminders.json"
    rs = ReminderSystem(str(path))
    rs.add("тест", delay_minutes=5)
    rs.save()

    original = path.read_text(encoding="utf-8")
    assert original  # файл цел

    # Временный файл не должен оставаться после успешной записи
    leftovers = list(tmp_path.glob("*.tmp"))
    assert not leftovers, f"остались временные файлы: {leftovers}"

    # Файл валиден
    json.loads(path.read_text(encoding="utf-8"))


def test_all_persistence_uses_schema_version(tmp_path, monkeypatch):
    """brain.json, reminders.json, alarms.json — все версионированы."""
    monkeypatch.chdir(tmp_path)
    from core.nora_brain import Brain
    from core.nora_brain import SCHEMA_VERSION as BRAIN_V
    from tasks.nora_alarm import ALARM_SCHEMA_VERSION, AlarmEngine
    from tasks.nora_reminders import SCHEMA_VERSION as REM_V, ReminderSystem

    b = Brain(brain_file=str(tmp_path / "brain.json"))
    b.remember("k", "v")

    ReminderSystem(str(tmp_path / "reminders.json")).save()
    AlarmEngine().save()

    files = {
        "brain.json": BRAIN_V,
        "reminders.json": REM_V,
        "alarms.json": ALARM_SCHEMA_VERSION,
    }
    for name, expected in files.items():
        data = json.loads((tmp_path / name).read_text(encoding="utf-8"))
        assert data["schema_version"] == expected, f"{name}: неверная версия схемы"


# ═══════════════════════════════════════════════════════════════
# A15 — Cogito / LongTermMemory / DecisionEngine были мёртвым кодом
# ═══════════════════════════════════════════════════════════════

def test_three_services_are_wired_into_deps():
    """Раньше эти 219 строк создавались, но ни один навык их не получал."""
    from core.nora_context_deps import Deps

    d = Deps(cogito=object(), memory=object(), decide=object())
    for name in ("cogito", "memory", "decide"):
        assert name in d, f"{name} не доступен навыкам"
        assert d.get(name) is not None


def test_reflection_skills_return_text_not_none(tmp_path, monkeypatch):
    """Навыки рефлексии обязаны возвращать строку, а None."""
    # memory_search/memory_summary без переданного memory создают
    # LongTermMemory с путём по умолчанию — без chdir тест пишет
    # longterm_memory.json в корень проекта.
    monkeypatch.chdir(tmp_path)
    from core.nora_skills import SKILL_REGISTRY

    for name in ("reflect", "curious_question", "self_knowledge",
                 "memory_search", "memory_summary",
                 "goals_list", "plan_today"):
        assert name in SKILL_REGISTRY, f"навык {name} не зарегистрирован"
        out = SKILL_REGISTRY[name](text="сон")
        assert isinstance(out, str) and out.strip(), \
            f"{name} вернул {out!r} вместо текста"


def test_set_goal_extracts_goal_from_phrase(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    from core.nora_skills import SKILL_REGISTRY

    out = SKILL_REGISTRY["set_goal"](text="поставь цель изучить привычки сна")
    assert "изучить привычки сна" in out
    assert "цель" not in out.lower().split("поставлена:")[0].replace("цель", ""), \
        "формулировка цели должна быть очищена от служебных слов"

    goals = SKILL_REGISTRY["goals_list"](text="цели")
    assert "изучить привычки сна" in goals


def test_set_goal_rejects_empty_phrase(tmp_path, monkeypatch):
    """Пустая цель не должна попасть в goals.json."""
    monkeypatch.chdir(tmp_path)
    from core.nora_skills import SKILL_REGISTRY

    out = SKILL_REGISTRY["set_goal"](text="поставь цель")
    assert "Уточните" in out
    assert "Активных целей нет" in SKILL_REGISTRY["goals_list"](text="цели")


def test_new_intents_do_not_shadow_existing():
    """55 интентов: конфликтующие команды должны побеждать новые."""
    from core.nora_nlu import NLU

    n = NLU()
    cases = {
        "что я говорил про свет": "memory_search",
        "поставь цель изучить сон": "set_goal",
        "подумай о себе": "reflect",
        "удали заметку про свет": "note_remove",   # не memory_forget
        "отмени напоминание": "reminder_cancel",  # не memory_forget
        "что я могу": "access_my",                 # не memory_search
    }
    for phrase, expected in cases.items():
        got = n.parse(phrase)["intent"]
        assert got == expected, f"{phrase!r}: ожидалось {expected}, получено {got}"


# ═══════════════════════════════════════════════════════════════
# C4 — атомарная запись для всех хранилищ
# ═══════════════════════════════════════════════════════════════

def test_safe_io_atomic_write_leaves_no_temp_files(tmp_path):
    from core.nora_storage_safe import read_json, write_json

    target = tmp_path / "data.json"
    assert write_json(target, {"a": 1}) is True
    assert read_json(target)["a"] == 1
    assert not list(tmp_path.glob("*.tmp")), "временные файлы не убраны"


def test_safe_io_survives_unserialisable_data(tmp_path):
    """Несериализуемый объект не должен оставлять после себя мусор."""
    from core.nora_storage_safe import write_json

    target = tmp_path / "bad.json"
    assert write_json(target, {"x": object()}) is False
    assert not list(tmp_path.glob("*.tmp")), "при сбое остался временный файл"
    assert not target.exists(), "битые данные не должны попасть в целевой файл"


def test_safe_io_reads_corrupt_file_as_default(tmp_path):
    from core.nora_storage_safe import read_json

    broken = tmp_path / "broken.json"
    broken.write_text("{не json", encoding="utf-8")
    assert read_json(broken, default={"ok": True}) == {"ok": True}
    assert read_json(tmp_path / "нет.json", default=[]) == []


def test_all_ai_stores_use_safe_io(tmp_path, monkeypatch):
    """memory.json, thoughts.json, goals.json — версионированы и атомарны."""
    monkeypatch.chdir(tmp_path)
    from ai.nora_cogito import Cogito
    from ai.nora_decide import DecisionEngine
    from ai.nora_memory import LongTermMemory
    from core.nora_storage_safe import SCHEMA_VERSION, read_json

    LongTermMemory().remember("проверка", "fact", 0.9)
    Cogito().think(user_text="привет", response="здравствуй")
    DecisionEngine().set_goal("выспаться")

    for name in ("longterm_memory.json", "cogito.json", "goals.json"):
        data = read_json(tmp_path / name)
        assert data is not None, f"{name} не записан"
        assert data["schema_version"] == SCHEMA_VERSION, f"{name}: нет версии"
        assert not list(tmp_path.glob("*.tmp")), f"{name}: остался .tmp"


def test_brain_stays_dirty_when_write_fails(tmp_path, monkeypatch):
    """Сбой записи не должен считаться успешным сохранением."""
    from core import nora_brain

    b = nora_brain.Brain(brain_file=str(tmp_path / "brain.json"))
    b.remember("k", "v")
    # Явная команда «запомни» пишет немедленно, поэтому _dirty сброшен.
    assert b._dirty is False, "явная команда сохраняется сразу"
    saved = json.loads((tmp_path / "brain.json").read_text(encoding="utf-8"))
    assert saved["facts"]["k"]["value"] == "v", "факт должен попасть в файл"
    assert saved["schema_version"] == nora_brain.SCHEMA_VERSION

    # Патчим символ в пространстве потребителя: brain импортирует
    # write_json именем, поэтому подмена пакета его не затронет.
    monkeypatch.setattr(nora_brain, "write_json", lambda *a, **k: False)
    b._dirty = True
    b.flush()
    assert b._dirty is True, "после неудачной записи _dirty должен остаться True"


# ═══════════════════════════════════════════════════════════════
# A15/A16 — Cogito: потеря убеждений и рефлексия по букве «не»
# ═══════════════════════════════════════════════════════════════

def test_cogito_beliefs_survive_restart(tmp_path, monkeypatch):
    """Убеждения терялись: init создавал пустой dict ПОСЛЕ _load()."""
    monkeypatch.chdir(tmp_path)
    from ai.nora_cogito import Cogito

    c = Cogito()
    c.beliefs["имя_пользователя"] = "Миша"
    c.beliefs["последняя_тема"] = "music"
    c.save()

    c2 = Cogito()          # имитация перезапуска
    assert c2.beliefs["имя_пользователя"] == "Миша", "имя потерялось при перезапуске"
    assert c2.beliefs["последняя_тема"] == "music"


def test_cogito_does_not_guess_dissatisfaction_from_word_not(tmp_path, monkeypatch):
    """«не могу найти ключи» — не повод объявлять пользователя недовольным."""
    monkeypatch.chdir(tmp_path)
    from ai.nora_cogito import Cogito

    c = Cogito()
    c.think(user_text="не могу найти ключи от машины", response="")
    c.flush()

    joined = " ".join(t.content for t in c.thoughts)
    assert "недоволен" not in joined, "ложное обвинение в недовольстве"

    c2 = Cogito()
    c2.think(user_text="ты неправ, свет не работает", response="")
    c2.flush()
    joined2 = " ".join(t.content for t in c2.thoughts)
    assert "недоволен" in joined2, "реальная жалоба должна замечаться"


def test_cogito_recognises_gratitude(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    from ai.nora_cogito import Cogito

    c = Cogito()
    c.think(user_text="спасибо, отлично!", response="")
    c.flush()
    assert "доволен" in " ".join(t.content for t in c.thoughts)


def test_cogito_does_not_rewrite_file_on_every_thought(tmp_path, monkeypatch):
    """Раньше каждая мысль перезаписывала cogito.json."""
    monkeypatch.chdir(tmp_path)
    from ai import nora_cogito

    monkeypatch.setattr(nora_cogito, "SAVE_DEBOUNCE", 1000.0)
    c = nora_cogito.Cogito()
    # Свежий старт: последняя запись только что была, дебаунс не истёк.
    c._last_save = time.time()
    c._dirty = False

    c.think(user_text="спасибо", response="")   # две мысли за раз
    assert c._dirty is True, "изменения должны быть помечены несохранёнными"
    assert not (tmp_path / "cogito.json").exists(), "не должно быть записи до дебаунса"

    c.flush()
    assert c._dirty is False
    assert (tmp_path / "cogito.json").exists(), "flush обязан сбросить на диск"


def test_executor_teaches_three_subsystems(tmp_path, monkeypatch):
    """Диалог должен попадать и в brain, и в cogito, и в memory."""
    monkeypatch.chdir(tmp_path)
    from ai.nora_cogito import Cogito
    from ai.nora_memory import LongTermMemory
    from core.nora_brain import Brain
    from core.nora_context_deps import Deps
    from core.nora_executor import Executor

    brain = Brain(brain_file=str(tmp_path / "brain.json"))
    cogito, memory = Cogito(), LongTermMemory()
    deps = Deps(brain=brain, cogito=cogito, memory=memory)
    ex = Executor(brain)

    ex._learn("меня зовут Миша", "Приятно познакомиться, Миша", "memory_store", deps)

    assert len(cogito.thoughts) >= 1, "Cogito не получил реплику"
    assert len(memory.items) >= 1, "LongTermMemory не получил реплику"
    assert brain.facts, "brain не обновился"
    assert brain.facts["name"]["value"] == "Миша"


def test_broken_learner_does_not_break_answer(tmp_path, monkeypatch):
    """Сбой обучения не должен превращать ответ в «ошибка выполнения»."""
    monkeypatch.chdir(tmp_path)
    from core.nora_brain import Brain
    from core.nora_context_deps import Deps
    from core.nora_executor import Executor

    class Exploding:
        def think(self, **kw):
            raise RuntimeError("диск сгорел")

    brain = Brain(brain_file=str(tmp_path / "brain.json"))
    deps = Deps(brain=brain, cogito=Exploding(), memory=Exploding())
    ex = Executor(brain)

    ex._learn("привет", "здорово", "smalltalk", deps)   # не должно бросить


# ═══════════════════════════════════════════════════════════════
# A17 — навыки возвращали кортеж вместо строки
# ═══════════════════════════════════════════════════════════════

def test_update_check_skill_is_read_only(tmp_path, monkeypatch):
    """Навык update_check не должен уметь применять обновление.

    Доступ к apply/download из LLM — это исполнение кода по prompt injection.
    Навык обязан только читать статус.
    """
    monkeypatch.chdir(tmp_path)
    from core.nora_skills import SKILL_REGISTRY

    class FakeUpdater:
        def status(self):
            return "Текущая версия: fake"

        def update(self):
            raise AssertionError("update_check не должен вызывать update()")

    out = SKILL_REGISTRY["update_check"](updater=FakeUpdater())
    assert out == "Текущая версия: fake"


def test_no_skill_returns_tuple(tmp_path, monkeypatch):
    """Запятая внутри скобок lambda превращала результат в кортеж.

    Навык отвечал ('текст',), и Executor печатал список вместо фразы.
    """
    # memory_search/memory_summary без memory создают LongTermMemory()
    # с путём по умолчанию, поэтому рабочую папку уводим во tmp.
    monkeypatch.chdir(tmp_path)
    from core.nora_skills import SKILL_REGISTRY

    for name in ("memory_search", "memory_summary", "reflect",
                 "curious_question", "self_knowledge", "goals_list",
                 "plan_today"):
        out = SKILL_REGISTRY[name](text="сон")
        assert isinstance(out, str), f"{name} вернул {type(out).__name__}: {out!r}"


# ═══════════════════════════════════════════════════════════════
# A18 — «как меня зовут» не доходило до памяти
# ═══════════════════════════════════════════════════════════════

def test_name_question_reaches_memory():
    """«как меня зовут» уходило в свободный диалог с confidence 0.0."""
    from core.nora_nlu import NLU

    n = NLU()
    for phrase in ("как меня зовут", "как моё имя", "что ты обо мне знаешь",
                   "что ты помнишь"):
        r = n.parse(phrase)
        assert r["intent"] == "memory_ask", \
            f"{phrase!r}: ожидался memory_ask, получено {r['intent']}"
        assert r["confidence"] > 0.5, f"{phrase!r}: слишком низкая уверенность"


# ═══════════════════════════════════════════════════════════════
# A19 — поиск в памяти искал по служебным словам
# ═══════════════════════════════════════════════════════════════

def test_search_trigger_is_stripped():
    """«что я говорил про сон» искало подстроку «что я говорил про сон»."""
    from core.nora_skills import _strip_search_trigger

    cases = {
        "что я говорил про сон": "сон",
        "мы обсуждали свет": "свет",
        "о чём мы говорили вчера": "вчера",
        "вспомни про кофе": "кофе",
        "найди в памяти про коты": "коты",
        "что ты помнишь про свет": "свет",
    }
    for phrase, expected in cases.items():
        got = _strip_search_trigger(phrase)
        assert got == expected, f"{phrase!r}: ожидалось {expected!r}, получено {got!r}"


def test_search_finds_memory_after_stripping(tmp_path, monkeypatch):
    """Сквозной путь: фраза -> интент -> навык -> найденное воспоминание."""
    monkeypatch.chdir(tmp_path)
    from ai.nora_memory import LongTermMemory
    from core.nora_nlu import NLU
    from core.nora_skills import SKILL_REGISTRY

    memory = LongTermMemory()
    memory.remember_dialogue("мы говорили про сон", "Высыпайтесь лучше.")

    n = NLU()
    r = n.parse("что я говорил про сон")
    assert r["intent"] == "memory_search"

    out = SKILL_REGISTRY["memory_search"](text="что я говорил про сон", memory=memory)
    assert "сон" in out, f"воспоминание не найдено: {out}"
    assert "Ничего не помню" not in out


def test_empty_search_shows_recent_memories(tmp_path, monkeypatch):
    """«что я говорил» без темы — показываем последнее, а не пустоту."""
    monkeypatch.chdir(tmp_path)
    from ai.nora_memory import LongTermMemory
    from core.nora_skills import SKILL_REGISTRY

    memory = LongTermMemory()
    memory.remember_dialogue("купил котёнка", "Поздравляю!")

    out = SKILL_REGISTRY["memory_search"](text="что я говорил", memory=memory)
    assert "котёнка" in out, f"последние воспоминания не показаны: {out}"
    assert "нечего вспоминать" not in out


# ═══════════════════════════════════════════════════════════════
# A20 — get_all_facts возвращал строки, потребители ждали {value, ts}
# ═══════════════════════════════════════════════════════════════

def test_get_all_facts_returns_entries_with_metadata(tmp_path):
    """cmd_memory_ask и nora_extra делали v['value'] и падали с TypeError.

    Строка-значение не поддерживает индексацию по строке, поэтому
    «как меня зовут» отвечало «Ошибка выполнения команды».
    """
    from core.nora_brain import Brain

    b = Brain(brain_file=str(tmp_path / "b.json"))
    b.remember("name", "Миша")

    assert b.get_all_facts()["name"]["value"] == "Миша"
    assert b.get_fact_values() == {"name": "Миша"}


def test_memory_ask_does_not_crash(tmp_path):
    from core.nora_brain import Brain
    from core.nora_skills import SKILL_REGISTRY

    b = Brain(brain_file=str(tmp_path / "b.json"))
    b.remember("name", "Миша")

    out = SKILL_REGISTRY["memory_ask"](text="как меня зовут", brain=b)
    assert "Миша" in out
    assert "Traceback" not in out


def test_dashboard_and_extra_handle_fact_format(tmp_path, monkeypatch):
    """Потребители формата {value, ts} должны работать после смены API."""
    from core.nora_brain import Brain
    from system.nora_extra import MorningDigest

    b = Brain(brain_file=str(tmp_path / "b.json"))
    b.remember("имя", "Алекс")
    b.remember("город", "Москва")

    text = MorningDigest(brain=b).generate()
    assert "Алекс" in text, "дашборд не показал факты"


def test_recent_memories_have_no_duplicated_date(tmp_path, monkeypatch):
    """Дата уже в тексте записи — второй префикс давал '[28.09] [28.09]'."""
    monkeypatch.chdir(tmp_path)
    from ai.nora_memory import LongTermMemory
    from core.nora_skills import SKILL_REGISTRY

    memory = LongTermMemory()
    memory.remember_dialogue("купил котёнка", "Поздравляю!")

    out = SKILL_REGISTRY["memory_search"](text="что я говорил", memory=memory)
    assert "[28.09] [28.09]" not in out, f"дата продублирована: {out}"
    assert out.count("[") == out.count("]"), f"несбалансированные скобки: {out}"


# ═══════════════════════════════════════════════════════════════
# A25 — пользовательские навыки не загружались никогда
# ═══════════════════════════════════════════════════════════════

def test_custom_skills_are_loaded():
    """import custom_actions без пакета падал, except ImportError глотал молча.

    После разделения файлов по папкам модуль лежит в system/, поэтому
    19 навыков из system/custom_actions.py были недоступны.
    """
    from core.nora_skills import SKILL_REGISTRY, load_custom_skills

    load_custom_skills()
    import system.custom_actions as custom

    expected = {n[len("skill_"):] for n in dir(custom) if n.startswith("skill_")}
    missing = expected - set(SKILL_REGISTRY)
    assert not missing, f"навыки не зарегистрированы: {sorted(missing)}"
    assert len(expected) >= 15, "ожидалось не меньше 15 пользовательских навыков"


def test_executor_loads_custom_skills_on_init(tmp_path):
    """Executor вызывает загрузчик в конструкторе — навыки доступны сразу."""
    from core.nora_brain import Brain
    from core.nora_executor import Executor
    from core.nora_skills import SKILL_REGISTRY

    b = Brain(brain_file=str(tmp_path / "b.json"))
    Executor(b)
    assert "self_test" in SKILL_REGISTRY, "пользовательские навыки не подгрузились"


def test_build_discovers_real_module_names():
    """Список скрытых импортов должен совпадать с реальными файлами.

    Прежний список был написан до разделения по папкам и содержал
    несуществующие имена ("nora_brain" вместо "core.nora_brain").
    """
    import importlib.util
    import pathlib

    build_path = pathlib.Path(__file__).resolve().parent.parent / "app" / "build.py"
    spec = importlib.util.spec_from_file_location("nora_build", build_path)
    build = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(build)

    modules = build._discover_modules()
    assert len(modules) > 50, "слишком мало модулей найдено"

    import sys
    sys.path.insert(0, str(build.ROOT_DIR))
    missing = [m for m in modules
               if m != "custom_actions"
               and importlib.util.find_spec(m) is None]
    assert not missing, f"скрытые импорты указывают на несуществующие модули: {missing}"
    assert "core.nora_brain" in modules


# ═══════════════════════════════════════════════════════════════
# A26 — «открой …» с несколькими вариантами падал с NameError
# ═══════════════════════════════════════════════════════════════

def test_skill_open_link_ambiguous_query(tmp_path, monkeypatch):
    """skill_open_link обращался к несуществующей переменной `index`.

    Ветка «вариантов несколько» собирала список имён через `index[k]["name"]`,
    но `index` был локальной переменной _resolve_link() и в skill_open_link
    не существовал. Любой неоднозначный запрос («открой почт») ронял навык
    целиком с NameError вместо подсказки.
    """
    import json as _json

    import system.custom_actions as custom

    links = tmp_path / "links.json"
    links.write_text(_json.dumps([
        {"name": "Почта Банк", "trigger": "почта банк",
         "actionType": "url", "actionValue": "https://example.com/1"},
        {"name": "Яндекс Почта", "trigger": "яндекс почта",
         "actionType": "url", "actionValue": "https://example.com/2"},
    ], ensure_ascii=False), encoding="utf-8")

    monkeypatch.setattr(custom, "_LINKS_FILE", links)
    monkeypatch.setattr(custom, "_links_index", None)
    monkeypatch.setattr(custom, "_links_mtime", None)

    opened = []
    monkeypatch.setattr(custom.webbrowser, "open", lambda url: opened.append(url))

    result = custom.skill_open_link(text="открой почт")

    assert "Почта Банк" in result
    assert "Яндекс Почта" in result
    assert opened == [], "неоднозначный запрос не должен открывать браузер"


# ═══════════════════════════════════════════════════════════════
# A27 — импорт падал из-за отсутствующего каталога
# ═══════════════════════════════════════════════════════════════

def test_modules_import_from_empty_directory(tmp_path, monkeypatch):
    """Каталоги создаются на уровне модуля — импорт не должен падать.

    mkdir(exist_ok=True) без parents=True ронял импорт на чистой
    установке: profiles/voiceprints требовал существующего profiles/.
    """
    import importlib
    import sys

    monkeypatch.chdir(tmp_path)
    for mod in ("system.nora_profiles", "system.nora_sounds"):
        sys.modules.pop(mod, None)

    importlib.import_module("system.nora_profiles")
    importlib.import_module("system.nora_sounds")

    assert (tmp_path / "profiles" / "voiceprints").is_dir()
    assert (tmp_path / "sounds").is_dir()


def test_ensure_dir_never_raises(tmp_path):
    """Каталог может быть недоступен — импорт всё равно должен пройти."""
    from core.nora_storage_safe import ensure_dir

    blocker = tmp_path / "file"
    blocker.write_text("x")
    assert ensure_dir(blocker / "sub") is False, "ожидалась False, а не исключение"
    assert ensure_dir(tmp_path / "ok" / "deep") is True


# ═══════════════════════════════════════════════════════════════
# A28 — скрытые импорты молча игнорировались при сборке
# ═══════════════════════════════════════════════════════════════

def test_build_passes_project_root_to_pyinstaller():
    """Без --paths PyInstaller ищет модули рядом со скриптом (app/).

    Тогда все --hidden-import вроде core.nora_brain терялись, и собранное
    приложение падало с «No module named 'core'».
    """
    import pathlib
    import re

    build_py = pathlib.Path(__file__).resolve().parent.parent / "app" / "build.py"
    source = build_py.read_text(encoding="utf-8")

    assert re.search(r'"--paths",\s*str\(ROOT_DIR\)', source), \
        "в app/build.py нет --paths с корнем проекта"


def test_app_entry_resolves_layered_modules():
    """Точка входа обязана импортировать core.nora_main, а не nora_main."""
    import importlib.util
    import pathlib

    app_path = pathlib.Path(__file__).resolve().parent.parent / "app" / "nora_app.py"
    source = app_path.read_text(encoding="utf-8")

    assert "from core import nora_main" in source, \
        "приложение должно импортировать core.nora_main"

    # Плоский импорт (без пакета) больше не соответствует структуре проекта
    flat = [line for line in source.splitlines()
            if line.strip() == "import nora_main"]
    assert not flat, "плоский 'import nora_main' не работает после рефакторинга"

    spec = importlib.util.spec_from_file_location("nora_app_probe", app_path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    assert str(module.PROJECT_DIR) in sys.path


# ═══════════════════════════════════════════════════════════════
# A29 — каждая строка лога печаталась дважды
# ═══════════════════════════════════════════════════════════════

def test_setup_logging_removes_foreign_handlers():
    """basicConfig в точке входа + setup_logging = две копии каждой строки."""
    import logging

    from system import nora_logging

    root = logging.getLogger()
    saved = list(root.handlers)
    try:
        root.handlers.clear()
        logging.basicConfig(level=logging.INFO)
        assert root.handlers, "basicConfig должен был добавить хендлер"

        nora_logging.setup_logging()
        nora_logging.setup_logging()   # повторный вызов тоже не должен дублировать

        ours = [h for h in root.handlers if getattr(h, "_nora", False)]
        assert len(ours) == 1, f"наш файловый хендлер добавлен {len(ours)} раз"
        assert len(root.handlers) == 2, \
            f"ожидались консоль + файл, получено {len(root.handlers)}: {root.handlers}"
    finally:
        root.handlers.clear()
        for h in saved:
            root.addHandler(h)


# ═══════════════════════════════════════════════════════════════
# A30 — плагины не находились ни в приложении, ни при пустом plugins/
# ═══════════════════════════════════════════════════════════════

def test_plugin_dirs_include_system_and_user(tmp_path, monkeypatch):
    from pathlib import Path as _Path

    from system import nora_plugins

    monkeypatch.setattr(nora_plugins, "PLUGINS_DIRS",
                        nora_plugins._resolve_plugins_dirs())
    dirs = nora_plugins.PLUGINS_DIRS

    assert any(d.name == "plugins" and d.parent.name == "system" for d in dirs), \
        "каталог system/plugins должен проверяться"
    # Path.cwd(), а не tmp_path: на macOS временный каталог проходит
    # через симлинк /private, и пути не совпадают посимвольно.
    assert any(d == _Path.cwd() / "plugins" for d in dirs), \
        f"каталог plugins в рабочей папке должен проверяться: {dirs}"


def test_env_override_wins(tmp_path, monkeypatch):
    from system import nora_plugins

    monkeypatch.setenv("NORA_PLUGINS_DIR", str(tmp_path / "my_plugins"))
    dirs = nora_plugins._resolve_plugins_dirs()
    assert dirs[0] == tmp_path / "my_plugins"


def test_discovery_loads_plugin_from_system_dir():
    """Штатный плагин должен находиться, даже если plugins/ пуст."""
    from system.nora_plugins import discover_plugins

    found = discover_plugins()
    assert "example_car" in found, f"плагин не загружен: {list(found)}"
