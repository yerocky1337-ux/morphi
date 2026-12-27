"""Nora Main — точка входа, главный цикл.

Режимы:
  --cli         Консольный ввод (для отладки)
  --server      Запуск MQTT-сервера для Raspberry Pi

Зависимости передаются навыкам одним объектом core.nora_context_deps.Deps,
а не списком из 30 аргументов — раньше из-за ручной передачи
в server_mode забыли `food`, и режим MQTT падал с TypeError.
"""

import argparse
import atexit
import logging
import json
import signal
import sys
import time
from pathlib import Path

from core import config
from core.nora_brain import Brain
from core.nora_speech import Speech
from core.nora_nlu import NLU
from core.nora_executor import Executor
from core.nora_context_deps import Deps
from core.nora_scheduler import Scheduler
from home.nora_presence import PresenceDetector
from ai.nora_proactive import ProactiveEngine
from home.nora_vision import Vision
from tasks.nora_reminders import ReminderSystem, ReminderPoller
from ai.nora_personality import Personality
from ai.nora_daily import DailyMaintenance
from comm.nora_context import ConversationContext
from core.nora_automation import AutomationEngine
from system.nora_health import HealthMonitor
from system.nora_profiles import ProfileManager
from system.nora_guest import GuestMode
from home.nora_followme import FollowMe
from home.nora_conditions import ConditionEngine
from system.nora_alerts import AlertEngine
from ai.nora_learning import LearningEngine
from system.nora_plugins import discover_plugins, register_plugin_intents
from ai.nora_cogito import Cogito
from ai.nora_memory import LongTermMemory
from ai.nora_decide import DecisionEngine
from tasks.nora_food import FoodOrder
from tasks.nora_music import MusicController
from tasks.nora_calendar import CalendarService
from ai.nora_emotion import EmotionAnalyzer
from system.nora_extra import (BackupManager)
from home.nora_faces import FaceRecognition
from comm.nora_stream import StreamService
from tasks.nora_notes import NotesSystem
from tasks.nora_alarm import AlarmEngine
from home.nora_atmosphere import AtmosphereEngine
from home.nora_patrol import HousePatrol
from home.nora_eco import EcoMode
from ai.nora_dreams import DreamDiary
from system.nora_silence import SilenceMode
from system.nora_logging import setup_logging
from comm.nora_telegram import TelegramBot

# Логирование с ротацией (консоль + logs/nora.log)
setup_logging()
log = logging.getLogger("nora")

_SHUTDOWN_HOOKS = []


def on_shutdown(fn):
    """Регистрирует функцию очистки (вызывается при выходе и по SIGTERM)."""
    _SHUTDOWN_HOOKS.append(fn)
    return fn


def run_shutdown_hooks():
    """Гарантированно сбрасывает состояние на диск перед выходом."""
    for fn in _SHUTDOWN_HOOKS:
        try:
            fn()
        except Exception as exc:
            log.warning("Ошибка при завершении (%s): %s", getattr(fn, "__name__", fn), exc)
    _SHUTDOWN_HOOKS.clear()


def _install_signal_handlers():
    """SIGTERM/SIGINT → корректное завершение вместо потери brain.json."""
    def _handler(signum, _frame):
        log.info("Получен сигнал %s, завершаюсь...", signum)
        run_shutdown_hooks()
        sys.exit(0)

    for sig in (signal.SIGTERM, signal.SIGINT):
        try:
            signal.signal(sig, _handler)
        except (ValueError, OSError):
            # Не главный поток или платформа не поддерживает — пропускаем
            pass


def print_response(response: str, personality: Personality = None):
    """Выводит ответ с личностным префиксом."""
    if personality:
        print(f"\nНора ({personality.mood}): {response}")
    else:
        print(f"\nНора: {response}")


def _resolve_context(nlu_result: dict, context: ConversationContext) -> dict:
    """«ещё» / «продолжи» → подставляет интент предыдущей серии."""
    if nlu_result["intent"] in ("more_please", "continue_topic") and context.current_intent:
        next_type = context.get_next_in_series()
        if next_type:
            nlu_result["intent"] = next_type
            nlu_result["confidence"] = 0.9
            log.info("Контекст: продолжаем %s → %s", context.current_intent, next_type)
    return nlu_result


def _handle_turn(text: str, nlu: NLU, executor: Executor, deps: Deps,
                 context: ConversationContext, daily: DailyMaintenance) -> str:
    """Общий цикл обработки реплики для CLI, MQTT и дашборда."""
    deps.proactive._user_last_active = time.time()

    nlu_result = _resolve_context(nlu.parse(text), context)
    log.info("NLU: intent=%s conf=%.2f", nlu_result["intent"], nlu_result["confidence"])

    response = executor.execute(nlu_result, user_text=text, deps=deps)

    context.update(text, nlu_result["intent"], response)
    daily.log_command(nlu_result["intent"], text, response,
                      deps.personality.mood if deps.personality else "neutral")

    log.info("Ответ: %s", response[:100])
    return response


def cli_mode(deps: Deps, mode_args) -> None:
    log.info("Нора запущен в CLI-режиме.")
    print("=" * 50)
    print("  НОРА — консольный режим")
    print("  Новые модули: личность · проактивность · зрение · напоминания · присутствие")
    print("=" * 50)
    print(deps.personality.greet())

    reminder_poller = ReminderPoller(
        deps.reminders, deps.proactive,
        callback=lambda msg: print_response(f"🔔 {msg}", deps.personality),
        scheduler=deps.scheduler,
    )
    reminder_poller.start()
    deps.daily.start()

    last_proactive_check = time.time()

    while True:
        try:
            # Проактивная проверка (раз в 30 сек).
            # Напоминания здесь НЕ проверяются: этим занимается
            # ReminderPoller выше — иначе они срабатывали бы дважды.
            if time.time() - last_proactive_check > 30:
                proactive_msg = deps.proactive.think(user_active=False)
                if proactive_msg:
                    print_response(f"💬 {proactive_msg}", deps.personality)
                last_proactive_check = time.time()

            user_input = input("\n→ ").strip()
            if not user_input:
                continue
            if user_input.lower() in ("exit", "quit", "выход"):
                print(deps.personality.goodbye())
                break
        except (EOFError, KeyboardInterrupt):
            print("\n" + deps.personality.goodbye())
            break

        response = _handle_turn(user_input, deps.nlu, deps.executor, deps,
                                deps.context, deps.daily)
        print_response(response, deps.personality)

        if config.TTS_ENGINE != "none":
            try:
                _play_audio(deps.speech.synthesize(response))
            except Exception as exc:
                log.warning("TTS ошибка: %s", exc)


def _audio_suffix(audio_bytes: bytes) -> str:
    """Определяет расширение по магическим байтам (afplay ориентируется на него)."""
    if audio_bytes[:4] == b"RIFF":
        return ".wav"
    if audio_bytes[:4] == b"FORM":
        return ".aiff"
    if audio_bytes[:4] == b"OggS":
        return ".ogg"
    if audio_bytes[:3] == b"ID3" or (
        len(audio_bytes) > 1 and audio_bytes[0] == 0xFF and (audio_bytes[1] & 0xE0) == 0xE0
    ):
        return ".mp3"
    return ".wav"


def _play_audio(audio_bytes: bytes):
    """Воспроизводит аудио: sounddevice → afplay (macOS) → ffplay → aplay."""
    # 1. sounddevice + soundfile (кроссплатформенно, если установлены).
    #    Внимание: soundfile не всегда читает mp3 — тогда идём дальше.
    try:
        import sounddevice as sd
        import soundfile as sf
        import io
        data, samplerate = sf.read(io.BytesIO(audio_bytes))
        sd.play(data, samplerate)
        sd.wait()
        return
    except ImportError:
        pass
    except Exception as exc:
        log.debug("sounddevice не справился, пробую системный плеер: %s", exc)

    # 2. Системный плеер через временный файл (правильное расширение!)
    import subprocess
    import sys
    import tempfile

    suffix = _audio_suffix(audio_bytes)
    with tempfile.NamedTemporaryFile(suffix=suffix, delete=False) as f:
        f.write(audio_bytes)
        tmp = f.name
    try:
        # afplay — родной плеер macOS; ffplay — кроссплатформенный; aplay — Linux (wav)
        players = []
        if sys.platform == "darwin":
            players.append(["afplay", tmp])
        players.append(["ffplay", "-nodisp", "-autoexit", "-loglevel", "quiet", tmp])
        players.append(["aplay", tmp])
        for cmd in players:
            try:
                subprocess.run(cmd, capture_output=True, timeout=60)
                return
            except FileNotFoundError:
                continue
            except subprocess.TimeoutExpired:
                continue
        log.warning("Нет доступного аудиоплеера (afplay/ffplay/aplay)")
    finally:
        Path(tmp).unlink(missing_ok=True)


def server_mode(deps: Deps, mode_args) -> None:
    log.info("Нора запущен в SERVER-режиме (MQTT)...")
    import paho.mqtt.client as mqtt

    ReminderPoller(deps.reminders, deps.proactive,
                   scheduler=deps.scheduler).start()
    deps.daily.start()

    def _publish_audio(client, room, audio_bytes):
        try:
            snap_fifo = Path(f"/tmp/nora_tts_{room}.wav")
            snap_fifo.write_bytes(audio_bytes)
        except Exception as exc:
            log.warning("Snapcast ошибка: %s", exc)
            client.publish(f"{config.MQTT_TOPIC_RESPONSE}/{room}", "text_response")

    def on_message(client, userdata, msg):
        payload = msg.payload.decode("utf-8", errors="replace")
        log.info("MQTT [%s]: %s", msg.topic, payload[:200])

        if msg.topic == config.MQTT_TOPIC_WAKE:
            deps.presence.determine_room(audio_room=payload)
            return

        if msg.topic != config.MQTT_TOPIC_COMMAND:
            return

        if payload.startswith("{"):
            try:
                data = json.loads(payload)
            except json.JSONDecodeError:
                log.warning("Некорректный JSON в команде: %s", payload[:200])
                return
            user_text = data.get("text", "")
            room = data.get("room", "unknown")
        else:
            user_text = payload
            room = "unknown"

        deps.presence.determine_room(room)

        try:
            response = _handle_turn(user_text, deps.nlu, deps.executor, deps,
                                    deps.context, deps.daily)
        except Exception:
            log.exception("Ошибка обработки MQTT-команды")
            response = "Произошла ошибка при выполнении команды."

        try:
            _publish_audio(client, room, deps.speech.synthesize(response))
        except Exception as exc:
            log.warning("TTS ошибка: %s", exc)
            client.publish(f"{config.MQTT_TOPIC_RESPONSE}/{room}", response.encode())

    mqtt_client = mqtt.Client()
    mqtt_client.on_message = on_message

    # Безопасность: логин/пароль + TLS (если настроены в .env)
    if config.MQTT_USER:
        mqtt_client.username_pw_set(config.MQTT_USER, config.MQTT_PASSWORD or None)
        log.info("MQTT: авторизация пользователем «%s»", config.MQTT_USER)
    if config.MQTT_TLS:
        try:
            import ssl
            mqtt_client.tls_set(ssl.PROTOCOL_TLS_CLIENT)
            log.info("MQTT: TLS включён")
        except Exception as exc:
            log.warning("MQTT: не удалось включить TLS: %s", exc)

    mqtt_client.connect(config.MQTT_BROKER, config.MQTT_PORT, 60)
    for topic in (config.MQTT_TOPIC_WAKE, config.MQTT_TOPIC_COMMAND,
                  config.MQTT_TOPIC_LOCATION):
        mqtt_client.subscribe(topic)

    try:
        mqtt_client.loop_forever()
    finally:
        run_shutdown_hooks()


def build_deps(scheduler: Scheduler = None) -> Deps:
    """Создаёт все сервисы Норы. Единственное место, где они связываются.

    scheduler передаётся фоновым модулям (напоминания, будильник, таймеры,
    health, тревоги): один поток на все задачи вместо шести polling-потоков.
    """
    brain = Brain(brain_file=config.BRAIN_FILE, max_items=config.MAX_MEMORY_ITEMS)
    speech = Speech()
    nlu = NLU(brain)
    executor = Executor(brain)
    presence = PresenceDetector()
    reminders = ReminderSystem("reminders.json")
    personality = Personality(brain)
    daily = DailyMaintenance(brain, reminders, presence, personality)
    context = ConversationContext()
    context.load()
    automations = AutomationEngine()
    health = HealthMonitor(scheduler=scheduler)
    profiles = ProfileManager()
    guest = GuestMode(profiles)
    followme = FollowMe(presence)
    conditions = ConditionEngine()
    alerts = AlertEngine(scheduler=scheduler)
    learning = LearningEngine(brain)
    notes = NotesSystem()
    alarms = AlarmEngine(scheduler=scheduler)
    proactive = ProactiveEngine(brain, speech)
    vision = Vision()
    atmosphere = AtmosphereEngine()
    # Vision должен быть создан до HousePatrol: раньше сюда передавался
    # None, и обход дома не мог обращаться к камерам.
    patrol = HousePatrol(presence, vision, alerts)
    eco = EcoMode()
    dreams = DreamDiary()
    silence = SilenceMode()
    cogito = Cogito(brain)
    memory = LongTermMemory()
    decide = DecisionEngine(cogito, memory)
    food = FoodOrder()
    music = MusicController()
    calendar = CalendarService()
    emotion = EmotionAnalyzer()
    extra = None
    faces = FaceRecognition()
    stream = StreamService()

    return Deps(
        brain=brain, personality=personality, speech=speech, vision=vision,
        reminders=reminders, presence=presence, daily=daily, context=context,
        automations=automations, health=health, profiles=profiles, guest=guest,
        conditions=conditions, alerts=alerts, learning=learning,
        followme=followme, notes=notes, alarms=alarms, atmosphere=atmosphere,
        patrol=patrol, eco=eco, dreams=dreams, silence=silence, food=food,
        music=music, calendar=calendar, emotion=emotion, extra=extra,
        faces=faces, stream=stream,
        cogito=cogito, memory=memory, decide=decide,
        # Служебные, не для навыков
        nlu=nlu, executor=executor, proactive=proactive,
        scheduler=scheduler,
    )


def main():
    parser = argparse.ArgumentParser(description="Нора — распределённый голосовой ассистент")
    parser.add_argument("--mode", choices=["cli", "server"],
                       default="cli")
    args = parser.parse_args()

    _install_signal_handlers()
    atexit.register(run_shutdown_hooks)

    scheduler = Scheduler()
    deps = build_deps(scheduler)

    # Плагины
    discover_plugins()
    register_plugin_intents()

    # Фоновые модули. Те, что умеют работать через Scheduler, регистрируют
    # в нём задачи; остальные поднимают собственные потоки.
    scheduler.start()
    on_shutdown(scheduler.stop)

    deps.health.start()
    deps.alerts.start()
    deps.automations.start()
    deps.alarms.start()

    # Авто-бэкап памяти (brain.json, reminders.json, заметки, данные)
    try:
        backup = BackupManager(project_dir=".", backup_dir=config.BACKUP_DIR)
        backup.auto_start(interval_hours=config.BACKUP_INTERVAL_HOURS)
    except Exception as exc:
        log.warning("Авто-бэкап не запущен: %s", exc)

    # Telegram-бот (allowlist chat_id из config.TELEGRAM_ALLOWED_IDS)
    if config.TELEGRAM_BOT_TOKEN:
        try:
            telegram_bot = TelegramBot(config.TELEGRAM_BOT_TOKEN,
                                       allowed_ids=config.TELEGRAM_ALLOWED_IDS)
            telegram_bot.start()
        except Exception as exc:
            log.warning("Telegram-бот не запущен: %s", exc)

    # Callback автоматизаций: сработавшая автоматизация = обычная команда
    def on_automation_fired(auto):
        log.info("Автоматизация сработала: %s → %s", auto.trigger, auto.action)
        response = _handle_turn(auto.action, deps.nlu, deps.executor, deps,
                                deps.context, deps.daily)
        print_response(f"⚡ {response}", deps.personality)

    deps.automations.set_callback(on_automation_fired)

    # brain.json и cogito.json пишутся с дебаунсом — сбрасываем принудительно
    on_shutdown(deps.brain.flush)
    on_shutdown(deps.context.save)
    if deps.cogito is not None:
        on_shutdown(deps.cogito.flush)
    if deps.memory is not None:
        on_shutdown(deps.memory.save)
    if deps.decide is not None:
        on_shutdown(deps.decide.save)

    log.info("Нора инициализирован. Режим: %s", args.mode)

    if args.mode == "server":
        server_mode(deps, args)
    else:
        cli_mode(deps, args)


if __name__ == "__main__":
    main()
