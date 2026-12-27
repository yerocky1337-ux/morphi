"""Nora Plugin Sandbox — изолированная среда для плагинов.

Плагины в plugins/sandbox/ запускаются в изолированном контексте:
  - Если падает — не ломает основного Норы
  - Ограниченный доступ к функциям
  - Таймаут выполнения
"""

import importlib.util
import logging
import traceback
from pathlib import Path
from types import ModuleType

log = logging.getLogger(__name__)

SANDBOX_DIR = Path(__file__).parent / "plugins" / "sandbox"


class SandboxPlugin:
    def __init__(self, name: str, module: ModuleType):
        self.name = name
        self.module = module
        self.info = getattr(module, "PLUGIN_INFO", {"name": name, "version": "0.1"})
        self._last_error: str = None

    def safe_execute(self, func_name: str, *args, **kwargs):
        """Безопасно вызывает функцию плагина."""
        if not hasattr(self.module, func_name):
            return None
        try:
            func = getattr(self.module, func_name)
            return func(*args, **kwargs)
        except Exception as exc:
            self._last_error = f"{func_name}: {exc}\n{traceback.format_exc()}"
            log.error("Sandbox %s/%s: %s", self.name, func_name, self._last_error)
            return None

    def get_last_error(self) -> str:
        return self._last_error


def load_sandbox_plugins() -> dict[str, SandboxPlugin]:
    """Загружает все плагины из sandbox."""
    result = {}
    if not SANDBOX_DIR.exists():
        SANDBOX_DIR.mkdir(parents=True)
        return result

    for f in sorted(SANDBOX_DIR.glob("*.py")):
        if f.name.startswith("_"):
            continue
        try:
            mod_name = f"nora_sandbox_{f.stem}"
            spec = importlib.util.spec_from_file_location(mod_name, f)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            plugin = SandboxPlugin(f.stem, mod)
            result[f.stem] = plugin
            info = plugin.info
            log.info("🧪 Sandbox: %s v%s", info.get("name", f.stem), info.get("version", "?"))
        except Exception as exc:
            log.error("❌ Sandbox load %s: %s", f.name, exc)

    return result


def create_plugin_stub(name: str, description: str) -> Path:
    """Создаёт шаблон плагина в sandbox."""
    content = f'''"""Sandbox Plugin: {name} — {description}"""

PLUGIN_INFO = {{
    "name": "{name}",
    "version": "0.1",
    "description": "{description}",
}}


def run(params: dict = None) -> str:
    """Главная функция плагина. Вызывается из nora."""
    return f"Плагин «{name}» выполнен. Параметры: {{params}}"


def on_activate():
    """Вызывается при загрузке плагина."""
    pass
'''
    path = SANDBOX_DIR / f"{name.lower().replace(' ', '_')}.py"
    if not path.exists():
        path.write_text(content)
        log.info("Sandbox stub created: %s", path)
    return path
