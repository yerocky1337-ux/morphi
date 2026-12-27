"""Nora Safe IO — атомарная запись JSON и версионирование схемы.

Раньше каждый модуль писал JSON напрямую через `Path.write_text`. Если
процесс падал (сбой питания, исключение) посередине записи, файл оставался
обрезанным — и вместе с ним терялась память пользователя: brain.json,
напоминания, будильники, цели, размышления.

Здесь одна реализация, используемая всеми хранилищами:

    write_json("brain.json", {"facts": {...}})

Пишет во временный файл рядом и подменяет исходный через `replace()` —
операция атомарна на POSIX и Windows. Читатель либо видит старую целую
версию, либо новую целую, но никогда — половину файла.
"""

import json
import logging
import os
import tempfile
from datetime import datetime
from pathlib import Path
from typing import Any

log = logging.getLogger(__name__)

SCHEMA_VERSION = 2


def write_json(path: str | Path, data: dict, *, indent: int = 2) -> bool:
    """Атомарно записать data в path. True при успехе.

    Ошибки не пробрасываются: вызывающий код (потоки планировщика, навыки)
    не должен падать из-за того, что диск заполнен или файл заперт.
    Исключение логируется, вызывающий может проверить False.
    """
    path = Path(path)
    payload = dict(data)
    payload.setdefault("updated", datetime.now().isoformat())
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        # Временный файл создаём в том же каталоге — rename должен быть
        # в пределах одной файловой системы, иначе он не атомарен.
        fd, tmp_name = tempfile.mkstemp(
            dir=str(path.parent), prefix=path.name + ".", suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                json.dump(payload, fh, ensure_ascii=False, indent=indent)
                fh.flush()
                os.fsync(fh.fileno())   # данные на диске, а не в буфере ОС
            os.replace(tmp_name, path)  # атомарная подмена
        except BaseException:
            Path(tmp_name).unlink(missing_ok=True)
            raise
        return True
    except (OSError, TypeError, ValueError) as exc:
        log.error("Не удалось сохранить %s: %s", path, exc)
        return False


def read_json(path: str | Path, default: Any = None) -> Any:
    """Прочитать JSON, вернуть default при любой проблеме с файлом.

    Битый или устаревший файл не должен ронять запуск Норы.
    """
    path = Path(path)
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return default
    except (json.JSONDecodeError, OSError, UnicodeDecodeError) as exc:
        log.error("Повреждён %s (%s) — начинаю с чистого состояния", path, exc)
        return default


def ensure_dir(path: str | Path) -> bool:
    """Создать каталог вместе с родителями, не поднимая исключение.

    Каталоги объявляются на уровне модуля (SOUNDS_DIR, VOICE_PRINTS_DIR),
    поэтому любая ошибка здесь обрывала импорт — и падал весь запуск Норы.
    Раньше использовался mkdir(exist_ok=True) без parents: если родительской
    папки ещё нет, вызывался FileNotFoundError прямо при импорте.
    """
    try:
        Path(path).mkdir(parents=True, exist_ok=True)
        return True
    except OSError as exc:
        log.warning("Не удалось создать каталог %s: %s", path, exc)
        return False


def versioned(data: dict, version: int = SCHEMA_VERSION) -> dict:
    """Добавить schema_version в данные хранилища."""
    data.setdefault("schema_version", version)
    return data
