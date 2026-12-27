#!/usr/bin/env python3
"""Nora OS — домашняя страница в стиле Umbrel (Tkinter)."""

import argparse
import json
import logging
import os
import platform
import shutil
import sys
import threading
import time
from datetime import datetime
from pathlib import Path

PROJECT_DIR = Path(__file__).parent
os.chdir(str(PROJECT_DIR))

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
log = logging.getLogger("nora-app")

RU_MONTHS = ["января", "февраля", "марта", "апреля", "мая", "июня",
             "июля", "августа", "сентября", "октября", "ноября", "декабря"]


def run_cli():
    sys.path.insert(0, str(PROJECT_DIR))
    from core import nora_main
    sys.argv = ["nora_main.py", "--mode", "cli"]
    nora_main.main()


def run_server():
    sys.path.insert(0, str(PROJECT_DIR))
    from core import nora_main
    sys.argv = ["nora_main.py", "--mode", "server"]
    nora_main.main()


def run_dashboard():
    sys.path.insert(0, str(PROJECT_DIR))
    import web.dashboard as d

    class M:
        pass

    h = M()
    h.get_dashboard_data = lambda: {
        "mqtt": {"status": "down"}, "ollama": {"status": "down"},
        "whisper": {"status": "down"}, "snapcast": {"status": "down"},
        "home_assistant": {"status": "down"},
        "microphone": {"status": "up", "detail": "USB"},
        "speaker": {"status": "up", "detail": "встроенный"},
        "disk": {"status": "up", "detail": "подключён"},
        "camera": {"status": "up", "detail": "доступна"},
        "memory": {"status": "up"},
    }
    d.health = h
    for attr in ["context", "brain", "automations", "learning", "personality", "daily"]:
        setattr(d, attr, M())
    d.context.turn_count = 0
    d.brain.get_all_facts = lambda: {}
    d.automations.automations = []
    d.learning.get_new_generated = lambda: []
    d.learning.learned_commands = []
    d.personality.mood = "neutral"
    d.daily._day_log = []
    d.start_dashboard(port=8000)
    log.info("Дашборд: http://localhost:8000")
    while True:
        time.sleep(10)


def get_default_name():
    try:
        bf = Path("brain.json")
        if bf.exists():
            data = json.loads(bf.read_text())
            facts = data.get("facts", {})
            if "name" in facts:
                return facts["name"]["value"]
    except Exception:
        pass
    return "Никита"


def get_system_stats():
    cpu, mem_str = 12, "5.0 ГБ"
    try:
        import psutil
        cpu = psutil.cpu_percent(interval=0)
        mem = psutil.virtual_memory()
        mem_str = f"{mem.used / 1024**3:.1f} ГБ"
    except Exception:
        try:
            la = os.getloadavg()
            cpu = int(min(99, la[0] / 2 * 30))
        except Exception:
            pass
    return cpu, mem_str


def get_disk():
    try:
        u = shutil.disk_usage("/")
        total_gb = u.total / 1024**3
        free_gb = u.free / 1024**3
        pct = u.used / u.total
        fmt = lambda g: f"{g:.0f} ГБ" if g < 1024 else f"{g / 1024:.1f} ТБ"
        return fmt(free_gb), fmt(total_gb), pct
    except Exception:
        return "—", "—", 0.5


def run_gui():
    try:
        import tkinter as tk
    except ImportError:
        run_cli()
        return

    W, H = 1080, 720
    C = {
        "card": "#141826", "border": "#2a3448", "mini": "#1d2740",
        "text": "#ffffff", "dim": "#cfd8e9", "muted": "#8a94a8",
        "accent": "#00e5ff", "success": "#00e676", "warn": "#ffd600",
        "error": "#ff5252",
    }

    # Эмодзи-шрифт по платформе (в PyInstaller-сборке Helvetica роняет эмодзи)
    if sys.platform == "darwin":
        ICON_FONT = ("Apple Color Emoji", 16)
        ICON_FONT_SM = ("Apple Color Emoji", 12)
    elif sys.platform == "win32":
        ICON_FONT = ("Segoe UI Emoji", 14)
        ICON_FONT_SM = ("Segoe UI Emoji", 11)
    else:
        ICON_FONT = ("Noto Color Emoji", 14)
        ICON_FONT_SM = ("Noto Color Emoji", 10)

    root = tk.Tk()
    root.title("Nora")
    root.geometry(f"{W}x{H}+140+40")
    root.minsize(W, H)  # лейаут фиксирован под W×H — меньше нельзя
    root.configure(bg="#0d1117")
    root.overrideredirect(True)

    cv = tk.Canvas(root, width=W, height=H, bg="#0d1117", highlightthickness=0, bd=0)
    cv.pack(fill="both", expand=True)

    # ─── Градиент заката ───────────────────────────────────
    stops = [("#ffd7a1", 0.0), ("#ff9e7d", 0.2), ("#9d6bae", 0.45),
             ("#5a4a7a", 0.65), ("#2a2a4a", 0.85), ("#14142a", 1.0)]
    for y in range(H):
        t = y / H
        for si in range(len(stops) - 1):
            if stops[si][1] <= t <= stops[si + 1][1]:
                lt = (t - stops[si][1]) / (stops[si + 1][1] - stops[si][1])
                c1, c2 = stops[si][0], stops[si + 1][0]
                a = [int(c1[i:i+2], 16) for i in (1, 3, 5)]
                b = [int(c2[i:i+2], 16) for i in (1, 3, 5)]
                col = "#%02x%02x%02x" % tuple(a[j] + int((b[j] - a[j]) * lt) for j in range(3))
                break
        cv.create_line(0, y, W, y, fill=col, width=1)

    # Солнце
    cv.create_oval(W // 2 - 60, 150, W // 2 + 60, 270, fill="#ffe0a3", outline="", width=0)
    # Горы задние
    cv.create_polygon(0, 600, 130, 440, 260, 540, 400, 410, 540, 550,
                      700, 420, 860, 560, 980, 450, 1080, 550, 1080, 720, 0, 720,
                      fill="#2b2b52", outline="")
    # Горы передние
    cv.create_polygon(0, 680, 200, 510, 380, 630, 560, 490, 740, 640,
                      880, 550, 1080, 630, 1080, 720, 0, 720,
                      fill="#1b1b38", outline="")

    # ─── Верхняя панель (перетаскивание ТОЛЬКО из шапки) ────
    drag = {"x": 0, "y": 0, "active": False}

    def on_press(e):
        # тянем окно только если нажали в зоне шапки (y < 38)
        drag["active"] = e.y < 38
        drag["x"], drag["y"] = e.x, e.y

    def on_release(e):
        drag["active"] = False

    def on_move(e):
        if not drag["active"]:
            return
        root.geometry(f"+{root.winfo_x() + e.x - drag['x']}+{root.winfo_y() + e.y - drag['y']}")

    cv.create_rectangle(0, 0, W, 38, fill="#0b0e16", outline="", width=0)
    cv.create_line(0, 38, W, 38, fill="#232a3d", width=1)
    cv.create_text(20, 19, text="⚡ Nora OS", font=("Helvetica", 12, "bold"),
                   fill=C["dim"], anchor="w")
    cv.bind("<Button-1>", on_press)
    cv.bind("<ButtonRelease-1>", on_release)
    cv.bind("<B1-Motion>", on_move)

    def close_win():
        root.destroy()
        os._exit(0)

    def minimize_win():
        root.withdraw()

    # Кнопки шапки: карточка + текст + ПРОЗРАЧНЫЙ оверлей сверху (ловит клик)
    def topbar_button(x1, y1, x2, y2, label, cmd, label_color=None):
        cv.create_rectangle(x1, y1, x2, y2, fill="#1a2234", outline="#2a3448", width=1)
        cv.create_text((x1 + x2) // 2, (y1 + y2) // 2, text=label,
                       font=("Helvetica", 12, "bold"),
                       fill=label_color or C["muted"], anchor="center")
        ov = cv.create_rectangle(x1, y1, x2, y2, fill="", outline="", width=0)
        cv.tag_bind(ov, "<Button-1>", lambda e: cmd())

    topbar_button(W - 90, 7, W - 66, 31, "─", minimize_win)
    topbar_button(W - 60, 7, W - 22, 31, "✕", close_win, label_color="#ff7b7b")

    # ─── Приветствие ────────────────────────────────────────
    now = datetime.now()
    hr = now.hour
    if 5 <= hr < 12:
        greeting = "Доброе утро"
    elif 12 <= hr < 18:
        greeting = "Добрый день"
    elif 18 <= hr < 23:
        greeting = "Добрый вечер"
    else:
        greeting = "Доброй ночи"

    name = get_default_name()
    date_str = f"Сегодня {now.day} {RU_MONTHS[now.month - 1]} {now.year} · Все системы под контролем"

    cv.create_text(W // 2, 78, text=f"{greeting}, {name}.",
                   font=("Helvetica", 26, "bold"), fill="#ffffff", anchor="center")
    cv.create_text(W // 2, 110, text=date_str,
                   font=("Helvetica", 11), fill="#e8ecf5", anchor="center")

    # ─── Хелпер карточки: рисует и ВОЗВРАЩАЕТ id элементов ──
    # (hover меняет цвета через itemconfig — ничего не рисует поверх!)
    def card(x, y, w, h, fill=None, outline="#2a3448"):
        fill = fill or C["card"]
        r = 12
        ids = [
            cv.create_arc(x, y, x + 2 * r, y + 2 * r, start=90, extent=90, fill=fill, outline=outline, width=1),
            cv.create_arc(x + w - 2 * r, y, x + w, y + 2 * r, start=0, extent=90, fill=fill, outline=outline, width=1),
            cv.create_arc(x, y + h - 2 * r, x + 2 * r, y + h, start=180, extent=90, fill=fill, outline=outline, width=1),
            cv.create_arc(x + w - 2 * r, y + h - 2 * r, x + w, y + h, start=270, extent=90, fill=fill, outline=outline, width=1),
            cv.create_rectangle(x + r, y, x + w - r, y + h, fill=fill, outline="", width=0),
            cv.create_rectangle(x, y + r, x + w, y + h - r, fill=fill, outline="", width=0),
        ]
        return ids

    def recolor(ids, fill, outline):
        """Меняет цвет уже нарисованной карточки (z-order не трогаем)."""
        for i in ids:
            cv.itemconfig(i, fill=fill, outline=outline)

    # ─── Ряд виджетов ───────────────────────────────────────
    # Файлы
    card(30, 145, 240, 80)
    cv.create_text(44, 162, text="Файлы", font=("Helvetica", 11, "bold"), fill=C["dim"], anchor="nw")
    quick = [("⬇", "Загрузки"), ("📁", "Документы"), ("🖼", "Фото"), ("🎞", "Видео")]
    for i, (ic, lbl) in enumerate(quick):
        qx = 42 + i * 55
        card(qx - 16, 184, 40, 32, fill=C["mini"])
        cv.create_text(qx + 4, 200, text=ic, font=ICON_FONT_SM, fill="#ffffff", anchor="center")

    # Хранилище
    card(290, 145, 290, 80)
    cv.create_text(304, 162, text="Хранилище", font=("Helvetica", 11, "bold"), fill=C["dim"], anchor="nw")
    free_s, total_s, pct = get_disk()
    cv.create_text(304, 192, text=f"{free_s} свободно из {total_s}",
                   font=("Helvetica", 10, "bold"), fill="#ffffff", anchor="w")
    bx, by, bw = 304, 174, 262
    cv.create_rectangle(bx, by, bx + bw, by + 6, fill="#232d45", outline="", width=0)
    cv.create_rectangle(bx, by, bx + int(bw * pct), by + 6, fill=C["accent"], outline="", width=0)

    # Система
    card(600, 145, 450, 80)
    cv.create_text(614, 162, text="Система", font=("Helvetica", 11, "bold"), fill=C["dim"], anchor="nw")
    cv.create_text(1036, 162, text="⚙", font=ICON_FONT_SM, fill=C["muted"], anchor="ne")
    cpu, mem_s = get_system_stats()
    cpu_col = C["error"] if cpu > 80 else (C["warn"] if cpu > 50 else C["success"])
    sys_items = [("CPU", f"{cpu}%", cpu_col),
                 ("Память", mem_s, C["accent"]),
                 ("ОС", platform.system(), C["dim"])]
    for i, (lbl, val, col) in enumerate(sys_items):
        sx = 614 + i * 140
        card(sx, 186, 132, 30, fill=C["mini"])
        cv.create_text(sx + 12, 194, text=lbl, font=("Helvetica", 8), fill=C["muted"], anchor="w")
        cv.create_text(sx + 122, 194, text=val, font=("Helvetica", 11, "bold"),
                       fill=col, anchor="e")

    # ─── Заголовок приложений ───────────────────────────────
    cv.create_text(40, 260, text="ПРИЛОЖЕНИЯ", font=("Helvetica", 10, "bold"),
                   fill="#9fb0cc", anchor="w")

    # ─── Приложения ─────────────────────────────────────────
    def open_web():
        import webbrowser
        webbrowser.open("http://localhost:8000")

    def open_folder():
        if sys.platform == "darwin":
            os.system(f"open {PROJECT_DIR}")
        elif sys.platform == "win32":
            os.system(f"start {PROJECT_DIR}")
        else:
            os.system(f"xdg-open {PROJECT_DIR}")

    def run_action(key):
        if key == "dashboard":
            threading.Thread(target=run_dashboard, daemon=True).start()
            root.after(800, open_web)
        elif key == "settings":
            open_folder()
        elif key == "server":
            threading.Thread(target=run_server, daemon=True).start()
        elif key == "cli":
            threading.Thread(target=run_cli, daemon=True).start()
        else:
            log.info("Модуль: %s (ожидает подключения)", key)

    APPS = [
        ("🏠", "Умный дом", "dashboard"),
        ("📷", "Камеры", "camera"),
        ("🎵", "Музыка", "music"),
        ("🎬", "Кино", "movie"),
        ("⛅", "Погода", "weather"),
        ("📰", "Новости", "news"),
        ("📝", "Заметки", "notes"),
        ("🛒", "Покупки", "shopping"),
        ("⏱", "Таймеры", "timers"),
        ("🧹", "Уборка", "clean"),
        ("💭", "Сны", "dreams"),
        ("⚙", "Настройки", "settings"),
        ("🚀", "Сервер", "server"),
        ("💻", "CLI", "cli"),
        ("🌐", "Дашборд", "dashboard"),
        ("📦", "Плагины", "plugins"),
    ]

    cols, card_w, card_h = 4, 240, 72
    gx0, gy0, gap = 40, 290, 14

    for idx, (ic, label, key) in enumerate(APPS):
        row, col = divmod(idx, cols)
        ax = gx0 + col * (card_w + gap)
        ay = gy0 + row * (card_h + gap)

        ids = card(ax, ay, card_w, card_h)
        cv.create_text(ax + 30, ay + card_h // 2, text=ic, font=ICON_FONT,
                       fill="#ffffff", anchor="center")
        cv.create_text(ax + 58, ay + card_h // 2, text=label, font=("Helvetica", 11, "bold"),
                       fill=C["dim"], anchor="w")

        # Оверлей клика — ПОСЛЕДНИЙ элемент плитки (выше текста).
        # fill="" — прозрачный, но события ловит.
        ov = cv.create_rectangle(ax, ay, ax + card_w, ay + card_h,
                                 fill="", outline="", width=0, tags=f"app_{idx}")

        # Hover: только itemconfig — новые элементы НЕ создаём
        # (раньше здесь рисовалась новая карточка поверх текста и оверлея —
        #  плитки становились пустыми и некликабельными, см. ПРОБЛЕМЫ.md P2)
        def on_enter(e, ids=ids):
            recolor(ids, "#223050", C["accent"])
            cv.configure(cursor="hand2")

        def on_leave(e, ids=ids):
            recolor(ids, C["card"], C["border"])
            cv.configure(cursor="")

        def on_click(e, k=key):
            run_action(k)

        cv.tag_bind(ov, "<Enter>", on_enter)
        cv.tag_bind(ov, "<Leave>", on_leave)
        cv.tag_bind(ov, "<Button-1>", on_click)

    # ─── Поиск ──────────────────────────────────────────────
    sw = 460
    sy = 648
    card(W // 2 - sw // 2, sy, sw, 38, fill="#141826")
    cv.create_text(W // 2 - sw // 2 + 24, sy + 19, text="🔍",
                   font=ICON_FONT_SM, fill=C["muted"], anchor="center")
    cv.create_text(W // 2 - sw // 2 + 48, sy + 19, text="Поиск приложений и команд…",
                   font=("Helvetica", 10), fill=C["muted"], anchor="w")

    # ─── Dock ───────────────────────────────────────────────
    dock_y = 700
    cv.create_rectangle(0, dock_y - 18, W, H, fill="#0b0e16", outline="", width=0)
    cv.create_line(0, dock_y - 18, W, dock_y - 18, fill="#232a3d", width=1)

    dock = [("⚡", None), ("📁", open_folder), ("💬", None), ("🌐", open_web),
            ("📝", None), ("🎵", None), ("⚙", open_folder)]
    total = len(dock) * 52
    dx0 = W // 2 - total // 2
    for i, (ic, act) in enumerate(dock):
        dx = dx0 + i * 52
        card(dx, dock_y, 44, 44, fill="#1a2234")
        cv.create_text(dx + 22, dock_y + 22, text=ic, font=ICON_FONT,
                       fill="#e8ecf5", anchor="center")
        if act:
            # прозрачный оверлей поверх иконки (вместо хрупкого find_closest)
            dov = cv.create_rectangle(dx, dock_y, dx + 44, dock_y + 44,
                                      fill="", outline="", width=0)
            cv.tag_bind(dov, "<Button-1>", lambda e, a=act: a())

    # ─── Появление ──────────────────────────────────────────
    def fade_in():
        try:
            root.attributes("-alpha", 0.0)
            for a in range(1, 11):
                root.attributes("-alpha", a / 10)
                root.update()
                time.sleep(0.006)
        except Exception as exc:
            log.warning("Fade-in не сработал: %s", exc)
        finally:
            # окно гарантированно видно, даже если анимация упала
            try:
                root.attributes("-alpha", 1.0)
            except Exception:
                pass

    log.info("=" * 50)
    log.info("⚡ Nora OS — домашняя страница")
    log.info("=" * 50)
    log.info("Нажмите на плитку, чтобы запустить модуль")
    log.info("Дашборд откроется на localhost:8000")

    root.after(100, fade_in)
    root.mainloop()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", choices=["cli", "server", "dashboard", "gui"], default="gui")
    a = ap.parse_args()
    modes = {
        "cli": run_cli,
        "server": run_server,
        "dashboard": run_dashboard,
        "gui": run_gui,
    }
    modes[a.mode]()


if __name__ == "__main__":
    main()