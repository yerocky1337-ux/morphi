"""Nora Logging — централизованное логирование с ротацией файлов.

Использование в точке входа:
    from system.nora_logging import setup_logging
    setup_logging()   # до создания остальных объектов

Логи пишутся одновременно в консоль и в logs/nora.log
(ротация: LOG_MAX_BYTES на файл, LOG_BACKUP_COUNT копий).
"""

import logging
import logging.handlers
from pathlib import Path

from core import config


def setup_logging(level: int = logging.INFO) -> None:
    """Настраивает корневой логгер: консоль + RotatingFileHandler."""
    log_dir = Path(config.LOG_DIR)
    log_dir.mkdir(parents=True, exist_ok=True)
    log_file = log_dir / "nora.log"

    fmt = logging.Formatter(
        "%(asctime)s [%(levelname)s] %(name)s: %(message)s"
    )

    root = logging.getLogger()
    root.setLevel(level)

    # Не настраиваем повторно (иначе при повторном вызове будут дубли)
    if any(isinstance(h, logging.handlers.RotatingFileHandler) and
           getattr(h, "_nora", False) for h in root.handlers):
        return

    # Убираем обработчики, установленные ДО нас (logging.basicConfig в
    # точке входа приложения). Иначе каждая строка лога печаталась дважды:
    # один раз своим форматом, второй — нашим.
    for handler in list(root.handlers):
        root.removeHandler(handler)

    # Консоль
    console = logging.StreamHandler()
    console.setFormatter(fmt)
    root.addHandler(console)

    # Файл с ротацией
    file_handler = logging.handlers.RotatingFileHandler(
        log_file,
        maxBytes=config.LOG_MAX_BYTES,
        backupCount=config.LOG_BACKUP_COUNT,
        encoding="utf-8",
    )
    file_handler.setFormatter(fmt)
    file_handler._nora = True  # метка нашего хендлера
    root.addHandler(file_handler)

    # Приглушаем шумные библиотеки
    for noisy in ("urllib3", "requests", "werkzeug", "paho"):
        logging.getLogger(noisy).setLevel(logging.WARNING)

    logging.getLogger("nora").info(
        "Логирование настроено: консоль + %s (ротация %d байт × %d)",
        log_file, config.LOG_MAX_BYTES, config.LOG_BACKUP_COUNT,
    )
