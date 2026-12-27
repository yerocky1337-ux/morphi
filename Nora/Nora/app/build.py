#!/usr/bin/env python3
"""Build — сборка Норы в .app (macOS) и .exe (Windows).

Использование:
  python3 build.py --app      сборка .app для macOS
  python3 build.py --exe      сборка .exe для Windows
  python3 build.py --all      сборка всех версий
"""

import argparse
import logging
import shutil
import subprocess
from pathlib import Path

logging.basicConfig(level=logging.INFO, format="%(message)s")
log = logging.getLogger("nora-build")

PROJECT_DIR = Path(__file__).parent
ROOT_DIR = PROJECT_DIR.parent
BUILD_DIR = PROJECT_DIR / "build"
DIST_DIR = PROJECT_DIR / "dist"
ICONS_DIR = PROJECT_DIR / "icons"


def check_pyinstaller():
    # find_spec, а не import: PyInstaller тяжёлый, импортировать его ради
    # проверки наличия незачем.
    import importlib.util
    if importlib.util.find_spec("PyInstaller") is None:
        log.error("PyInstaller не установлен. Установите: pip install pyinstaller")
        return False
    return True


def create_icon():
    """Создаёт иконку .icns для macOS (из PNG)."""
    png_path = ICONS_DIR / "nora.png"
    icns_path = ICONS_DIR / "nora.icns"

    if icns_path.exists():
        return str(icns_path)

    if not png_path.exists():
        # Создаём простую PNG-иконку через PIL
        try:
            from PIL import Image, ImageDraw
            img = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
            draw = ImageDraw.Draw(img)
            # Круг
            draw.ellipse([10, 10, 246, 246], fill=(0, 229, 255, 255))
            # Молния
            draw.polygon([(140, 40), (80, 140), (120, 140), (100, 220),
                          (180, 110), (140, 110), (160, 40)], fill=(13, 13, 13, 255))
            img.save(str(png_path))
            log.info("Создана иконка: %s", png_path)
        except ImportError:
            log.warning("PIL не установлен, иконка не создана")
            return None

    # Конвертация PNG → ICNS (macOS)
    try:
        subprocess.run(["sips", "-s", "format", "icns",
                        str(png_path), "--out", str(icns_path)],
                       capture_output=True, timeout=30)
        log.info("Иконка .icns создана")
        return str(icns_path)
    except Exception:
        return str(png_path)


def _discover_modules():
    """Все модули проекта как dotted-имена для --hidden-import.

    Обходятся реальные файлы, поэтому список не может разойтись с кодом:
    добавление нового модуля в core/ или tasks/ сразу попадёт в сборку.
    """
    layers = ["core", "ai", "tasks", "home", "system", "comm", "web",
              "client", "agent"]
    modules = set()
    for layer in layers:
        layer_dir = ROOT_DIR / layer
        if not layer_dir.is_dir():
            continue
        for path in layer_dir.rglob("*.py"):
            parts = list(path.relative_to(ROOT_DIR).with_suffix("").parts)
            if "__pycache__" in parts or parts[-1] == "__init__":
                continue
            if "." in parts[-1]:
                continue          # config.example.py — пример, не модуль
            modules.add(".".join(parts))

    modules.add("custom_actions")   # system/custom_actions.py грузится по строке
    modules.add("system.plugins.example_car")
    return sorted(modules)


def _stage_data(target: Path) -> Path:
    """Собирает каталог с файлами, нужными приложению в рантайме.

    Приложение пишет в рабочий каталог (brain.json, reminders.json и
    прочее), поэтому каталог должен существовать. Шаблон конфигурации
    кладём, чтобы пользователь мог заполнить его после установки.
    """
    target.mkdir(parents=True, exist_ok=True)

    env_example = ROOT_DIR / ".env.example"
    if env_example.exists():
        shutil.copy2(env_example, target / ".env.example")

    # Каталог плагинов: discover_plugins() обходит его в рантайме,
    # поэтому пользователь сможет положить туда свой навык.
    plugins_src = ROOT_DIR / "system" / "plugins"
    if plugins_src.is_dir():
        plugins_dst = target / "plugins"
        shutil.copytree(plugins_src, plugins_dst,
                        ignore=shutil.ignore_patterns("__pycache__", "*.pyc"),
                        dirs_exist_ok=True)

    readme = ROOT_DIR / "README.md"
    if readme.exists():
        shutil.copy2(readme, target / "README.md")

    return target


def build_app():
    """Собирает .app для macOS."""
    if not check_pyinstaller():
        return False

    # Иконка
    icon_path = create_icon() or str(ICONS_DIR / "nora.icns")

    # Параметры сборки
    name = "Nora"
    entry = str(PROJECT_DIR / "nora_app.py")
    dist_path = str(DIST_DIR)

    log.info("Сборка .app для macOS...")
    log.info("  Входная точка: %s", entry)
    log.info("  Иконка: %s", icon_path)
    log.info("  Выход: %s", dist_path)

    # Очистка
    shutil.rmtree(BUILD_DIR, ignore_errors=True)
    shutil.rmtree(dist_path, ignore_errors=True)

    # Hidden imports. PyInstaller находит модули по статическому анализу,
    # но модули, которые грузятся только по строке (плагины, ленивые
    # импорты), в сборку не попадают. Список строится из реальных файлов
    # проекта: прежний был записан до разделения по папкам и указывал
    # несуществующие имена вроде "nora_brain" вместо "core.nora_brain".
    hidden = _discover_modules()

    # Данные для работы приложения. Раньше сюда подставлялся весь корень
    # проекта (`--add-data ROOT_DIR:Nora`), и в бандл попадали предыдущая
    # сборка (app/dist), mini_Nora/dist, логи и кэши: .app раздувался до
    # 255 МБ и рос с каждой пересборкой. Класть нужно только то, что
    # читается с диска в рантайме и не создаётся само.
    stage = BUILD_DIR / "_data"
    shutil.rmtree(stage, ignore_errors=True)
    _stage_data(stage)

    cmd = [
        "pyinstaller",
        "--onefile",
        "--windowed",
        "--name", name,
        "--distpath", dist_path,
        "--workpath", str(BUILD_DIR),
        "--specpath", str(BUILD_DIR),
        # --paths обязателен: PyInstaller ищет модули по пути САМОГО скрипта
        # (app/), а не по текущему каталогу. Без него все --hidden-import
        # наподобие core.nora_brain молча игнорировались, и собранное
        # приложение падало с «No module named 'core'».
        "--paths", str(ROOT_DIR),
        "--add-data", f"{stage}:Nora",
        "--icon", icon_path,
    ]

    # Добавляем скрытые импорты
    for h in hidden:
        cmd.extend(["--hidden-import", h])

    cmd.append(entry)

    log.info("Запуск PyInstaller...")
    result = subprocess.run(cmd, capture_output=True, text=True, timeout=300)

    if result.returncode != 0:
        log.error("Ошибка сборки:")
        log.error(result.stderr)
        return False

    log.info("✅ .app собран: %s/%s.app", dist_path, name)
    log.info("   Размер: %.1f МБ", sum(f.stat().st_size for f in Path(dist_path).rglob("*") if f.is_file()) / 1024**2)

    # Очистка временных файлов
    shutil.rmtree(BUILD_DIR, ignore_errors=True)
    (PROJECT_DIR / f"{name}.spec").unlink(missing_ok=True)

    return True


def build_exe():
    """Собирает .exe для Windows."""
    if not check_pyinstaller():
        return False
    log.info("Сборка .exe для Windows...")
    log.info("  Запустите на Windows с теми же параметрами")
    log.info("  Или используйте: pyinstaller --onefile nora_app.py --name Nora")
    return True


def build_all():
    """Собирает все версии."""
    build_app()
    build_exe()


def main():
    parser = argparse.ArgumentParser(description="Сборка Норы")
    parser.add_argument("--app", action="store_true", help="Собрать .app (macOS)")
    parser.add_argument("--exe", action="store_true", help="Собрать .exe (Windows)")
    parser.add_argument("--all", action="store_true", help="Собрать все версии")
    args = parser.parse_args()

    if args.all:
        build_all()
    elif args.exe:
        build_exe()
    else:
        build_app()


if __name__ == "__main__":
    main()
