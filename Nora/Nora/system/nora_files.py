"""Nora Files — управление файлами на сервере."""

import logging
import os
import shutil
import time
from pathlib import Path

log = logging.getLogger(__name__)

SCAN_DIRS = [Path.home(), Path("/opt/nora"), Path("/tmp")]


class FileManager:
    def __init__(self):
        self.scan_dirs = [d for d in SCAN_DIRS if d.exists()]

    def find(self, query: str) -> str:
        q = query.lower()
        results = []
        for d in self.scan_dirs:
            try:
                for f in d.rglob("*"):
                    if f.is_file() and q in f.name.lower():
                        size = f.stat().st_size
                        size_str = f"{size/1024:.0f} КБ" if size < 1024**2 else f"{size/1024**2:.1f} МБ"
                        results.append(f"  {f.relative_to(d)} ({size_str})")
                        if len(results) >= 10:
                            break
            except PermissionError:
                continue
        if not results:
            return "Ничего не нашёл."
        return "Найденные файлы:\n" + "\n".join(results)

    def disk_usage(self) -> str:
        try:
            usage = shutil.disk_usage("/")
            total = usage.total / 1024**3
            used = usage.used / 1024**3
            free = usage.free / 1024**3
            pct = usage.used / usage.total * 100
            return (f"Диск: {total:.0f} ГБ всего, {used:.0f} ГБ занято, "
                    f"{free:.0f} ГБ свободно ({pct:.0f}% занято)")
        except Exception as exc:
            return f"Ошибка: {exc}"

    def delete_old_logs(self, days: int = 30) -> str:
        deleted = 0
        for d in self.scan_dirs:
            for f in d.glob("*.log"):
                age = (os.path.getmtime(f) if os.path.exists(f) else 0)
                if age and (time.time() - age) > days * 86400:
                    f.unlink(missing_ok=True)
                    deleted += 1
        return f"Удалено {deleted} старых логов."

    def archive_old(self, pattern: str = "*.mp4", days: int = 7) -> str:
        import time
        archive_dir = Path("/tmp/nora-archive")
        archive_dir.mkdir(exist_ok=True)
        moved = 0
        for d in self.scan_dirs:
            for f in d.glob(pattern):
                age = (os.path.getmtime(f) if os.path.exists(f) else 0)
                if age and (time.time() - age) > days * 86400:
                    shutil.move(str(f), str(archive_dir / f.name))
                    moved += 1
        return f"Архивировано {moved} файлов в {archive_dir}."

