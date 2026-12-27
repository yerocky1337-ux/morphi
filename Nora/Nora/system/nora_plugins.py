"""Nora Plugins — плагинная система с манифестами.

Любой .py в system/plugins/ автоматически загружается.

Формат плагина (обратная совместимость сохранена):
    PLUGIN_INFO = {"name": ..., "version": ..., "description": ...,
                   "nora_api": 2}          # необязательно
    def register_skills(registry): ...      # необязательно

Отличие от прежней версии: плагин проверяется до регистрации, а его
навыки вызываются через безопасную обёртку. Раньше исключение внутри
плагина всплывало до Executor.execute и превращалось в «Произошла ошибка
при выполнении команды» — то есть ломало не только плагин, но и отзыв
пользователю о том, что он делал.
"""

import importlib
import importlib.util  # нужен явно: importlib.util не подтягивается сам
import json
import logging
import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable

from core.nora_storage_safe import ensure_dir

log = logging.getLogger(__name__)


def _resolve_plugins_dirs() -> list[Path]:
    """Каталоги, из которых грузятся плагины.

    В собранном приложении `__file__` указывает внутрь архива PyInstaller,
    где рядом нет файловой системы, поэтому plugins/ искался не там и
    загружалось 0 плагинов.

    Сканируются оба места: `system/plugins/` (штатные плагины проекта) и
    `plugins/` в рабочем каталоге (пользовательские). Раньше выбирался
    только один, и при наличии пустого `plugins/` штатные плагины
    переставали загружаться.
    """
    candidates: list[Path] = []

    override = os.environ.get("NORA_PLUGINS_DIR")
    if override:
        candidates.append(Path(override).expanduser())
    else:
        candidates.append(Path(__file__).resolve().parent / "plugins")
        candidates.append(Path.cwd() / "plugins")

    seen, unique = set(), []
    for path in candidates:
        resolved = str(path)
        if resolved not in seen:
            seen.add(resolved)
            unique.append(path)
    return unique


PLUGINS_DIRS = _resolve_plugins_dirs()
# Первый каталог остаётся основным (куда смотреть в логах и куда
# предлагать положить свой плагин).
PLUGINS_DIR = PLUGINS_DIRS[0]
PLUGIN_REGISTRY: dict[str, Any] = {}
PLUGIN_META: dict[str, "PluginMeta"] = {}

# Текущая версия API плагинов. Плагин с более высокой версией не грузится:
# неизвестный контракт опаснее отсутствующего плагина.
CURRENT_API = 2

REQUIRED_FIELDS = ("name", "version")


@dataclass
class PluginMeta:
    """Проверенные метаданные плагина."""
    module: str
    name: str
    version: str
    description: str = ""
    api: int = 1
    intents: list[str] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return not self.errors


def _validate_info(mod_name: str, info: Any) -> PluginMeta:
    """Проверяет PLUGIN_INFO. Не бросает — возвращает список проблем."""
    errors: list[str] = []

    if not isinstance(info, dict):
        return PluginMeta(mod_name, mod_name, "?", errors=["PLUGIN_INFO не словарь"])

    missing = [f for f in REQUIRED_FIELDS if f not in info]
    if missing:
        errors.append("отсутствуют поля: " + ", ".join(missing))

    api = info.get("nora_api", 1)
    if not isinstance(api, int):
        errors.append(f"nora_api={api!r} не целое число")
        api = 1
    elif api > CURRENT_API:
        errors.append(f"требует API v{api}, доступен v{CURRENT_API}")

    intents = info.get("intents", [])
    if isinstance(intents, dict):
        intents = list(intents)
    elif not isinstance(intents, list):
        errors.append("intents должен быть списком или словарём")
        intents = []

    return PluginMeta(
        module=mod_name,
        name=str(info.get("name", mod_name)),
        version=str(info.get("version", "?")),
        description=str(info.get("description", "")),
        api=api,
        intents=[str(i) for i in intents],
        errors=errors,
    )


def _wrap_skill(fn: Callable, plugin_name: str) -> Callable:
    """Изолирует навык плагина: ошибка не поднимается в Executor.

    Executor.execute ловит Exception и возвращает пользователю
    «Произошла ошибка при выполнении команды», скрывая, какой навык
    сломался. Здесь вместо этого плагин сообщает, что он не работает.
    """
    if getattr(fn, "_nora_isolated", False):
        return fn  # уже обёрнут — повторная регистрация не должна вкладывать

    def wrapper(**kwargs):
        try:
            return fn(**kwargs)
        except Exception as exc:
            log.exception("Плагин %s: сбой навыка", plugin_name)
            return (f"Навык «{plugin_name}» временно недоступен. "
                    f"Ошибка: {type(exc).__name__}. Плагин можно отключить "
                    f"в system/plugins.")
    wrapper.__name__ = getattr(fn, "__name__", "plugin_skill")
    wrapper.__doc__ = getattr(fn, "__doc__", None)
    wrapper.__wrapped__ = fn
    wrapper._nora_isolated = True
    return wrapper


def discover_plugins() -> dict[str, PluginMeta]:
    """Сканирует каталоги плагинов и грузит прошедшие валидацию."""
    for directory in PLUGINS_DIRS:
        ensure_dir(directory)

    seen_files: set[Path] = set()
    for directory in PLUGINS_DIRS:
        for f in sorted(directory.glob("*.py")):
            if f.name.startswith("_") or f in seen_files:
                continue
            seen_files.add(f)
            _load_plugin_file(f)

    log.info("Загружено плагинов: %d (из %d файлов)",
             len(PLUGIN_META), len(seen_files))
    return dict(PLUGIN_META)


def _load_plugin_file(f: Path):
    """Загружает один файл плагина, записывая результат в PLUGIN_META."""
    mod_name = f.stem
    try:
        spec = importlib.util.spec_from_file_location(mod_name, f)
        if spec is None or spec.loader is None:
            log.error("❌ Плагин %s: не удалось создать spec", f.name)
            return
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
    except Exception:
        # Импорт кинул исключение — модуль целиком не загружен.
        log.exception("❌ Плагин %s не импортируется", f.name)
        PLUGIN_META[mod_name] = PluginMeta(
            mod_name, mod_name, "?", errors=["ошибка импорта"])
        return

    if not hasattr(mod, "PLUGIN_INFO"):
        log.warning("⚠️ Плагин %s не содержит PLUGIN_INFO — пропущен", mod_name)
        PLUGIN_META[mod_name] = PluginMeta(
            mod_name, mod_name, "?", errors=["нет PLUGIN_INFO"])
        return

    meta = _validate_info(mod_name, mod.PLUGIN_INFO)
    PLUGIN_META[mod_name] = meta

    if not meta.ok:
        log.error("❌ Плагин %s отклонён: %s", mod_name, "; ".join(meta.errors))
        return

    PLUGIN_REGISTRY[mod_name] = mod
    log.info("✅ Плагин загружен: %s v%s — %s",
             meta.name, meta.version, meta.description)


def register_plugin_intents() -> dict[str, list[str]]:
    """Регистрирует навыки плагинов в реестре, каждый под изоляцией."""
    from core.nora_skills import SKILL_REGISTRY

    registered: dict[str, list[str]] = {}

    for mod_name, mod in PLUGIN_REGISTRY.items():
        if not hasattr(mod, "register_skills"):
            continue
        meta = PLUGIN_META.get(mod_name)
        before = set(SKILL_REGISTRY)

        try:
            mod.register_skills(SKILL_REGISTRY)
        except Exception:
            log.exception("Ошибка register_skills у плагина %s — "
                          "его навыки откатываются", mod_name)
            # Откат: убираем всё, что плагин успел добавить
            for key in set(SKILL_REGISTRY) - before:
                SKILL_REGISTRY.pop(key, None)
            if meta:
                meta.errors.append("сбой register_skills")
            continue

        added = sorted(set(SKILL_REGISTRY) - before)
        registered[mod_name] = added
        if meta:
            meta.intents = added
        for intent in added:
            SKILL_REGISTRY[intent] = _wrap_skill(SKILL_REGISTRY[intent],
                                                  meta.name if meta else mod_name)
        log.info("Плагин %s зарегистрировал: %s", mod_name, ", ".join(added) or "—")

    return registered

def get_plugin_info() -> str:
    lines = ["📦 Плагины:"]
    if not PLUGIN_META:
        return "\n".join(lines + ["  (нет установленных плагинов)"])

    for name, meta in PLUGIN_META.items():
        if meta.ok:
            lines.append(f"  ✅ {meta.name} v{meta.version} — {meta.description or '—'}")
        else:
            lines.append(f"  ❌ {name} — отключён: {'; '.join(meta.errors)}")

    healthy = len(PLUGIN_REGISTRY)
    if healthy < len(PLUGIN_META):
        lines.append(f"  Работает {healthy} из {len(PLUGIN_META)}")
    return "\n".join(lines)


def plugin_manifest(path: Path) -> str:
    """Строит описание плагина для /api или диагностики."""
    return json.dumps(
        {name: {"ok": m.ok, "name": m.name, "version": m.version,
                "intents": m.intents, "errors": m.errors}
         for name, m in PLUGIN_META.items()},
        ensure_ascii=False, indent=2,
    )
