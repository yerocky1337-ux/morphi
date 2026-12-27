#!/usr/bin/env python3
"""nora_gui.py — десктопное приложение мини-Норы (Tkinter, macOS).

Оформление повторяет веб-версию: та же палитра (фиолетовый акцент и
бирюза), шапка с часами, ряд показателей, чат с пузырями и нижняя
панель ввода. Добавлены палитра команд (Ctrl+K) и окно «Я и Нора» с
графиком настроения, выводами о привычках и достижениями.

Вся логика — в ядре nora_core.MiniNora и аналитике nora_analytics
(общее с веб-версией, чтобы обе оболочки вели себя одинаково).

Запуск:  python3 nora_gui.py
"""

from __future__ import annotations

import sys
import threading
import tkinter as tk
import tkinter.font as tkfont
from datetime import datetime
from pathlib import Path

BASE = Path(__file__).parent
if getattr(sys, "frozen", False):
    # собранное приложение (PyInstaller): пишем память в Application
    # Support — внутри .app файлы теряются при обновлении сборки
    BASE = Path.home() / "Library" / "Application Support" / "MiniNora"
    BASE.mkdir(parents=True, exist_ok=True)
sys.path.insert(0, str(BASE))

import nora_analytics  # noqa: E402
from nora_core import (INTENT_LABELS, LEVELS,  # noqa: E402
                       PATTERNS, PROFILE_TIERS, RU_DAYS, RU_MONTHS,
                       SKILL_EXAMPLES, MiniNora, listen, say)

# ─── Палитра (совпадает с переменными в static/style.css) ──────

BG      = "#0b0f1a"    # фон окна
TOPBAR  = "#131a2c"    # шапка
CARD    = "#1a2236"    # карточки и пузыри
CARD_HI = "#243055"    # наведение и активный элемент
BUBBLE_U = "#7c4dff"   # пузырь пользователя (фиолетовый акцент)
BORDER  = "#2a3350"
TEXT    = "#e8ecf6"
DIM     = "#c3cbe0"
MUTED   = "#97a1bd"
ACCENT  = "#8a5cff"    # фиолетовый
CYAN    = "#26c6da"    # бирюза
ORANGE  = "#ffb454"    # тосты напоминаний

W, H  = 960, 700       # размер окна
PAD   = 16             # отступ внутри пузыря
GAP   = 14             # промежуток между пузырями
MARGIN = 24            # поле окна

# Иконки профилей. Ключи совпадают с PROFILE_TIERS в ядре.
PROFILE_ICONS = {"owner": "👑", "family": "⭐", "friend": "👤",
                 "guest": "🚪", "child": "🧒"}

# Показатели в ряду: (id, иконка, подпись, команда для чата)
TILES = [
    ("streak",    "🔥", "дней",     None),
    ("facts",     "🧠", "фактов",   "что ты обо мне знаешь"),
    ("reminders", "⏰", "напом.",   "список напоминаний"),
    ("notes",     "📝", "заметок",  "мои записи"),
    ("shopping",  "🛒", "покупок",  "список покупок"),
    ("achieved",  "✨", "достиж.",  None),
]

HINTS = [
    ("🕐", "время", "сколько времени"),
    ("🌤", "погода", "погода в москве"),
    ("😄", "шутка", "расскажи шутку"),
    ("💱", "конвертер", "100 долларов в рублях"),
    ("⏰", "напомнить", "напомни через 30 минут проверить почту"),
    ("📖", "всё умею", "что ты умеешь"),
]


def greeting_by_hour() -> str:
    hr = datetime.now().hour
    if 5 <= hr < 12:
        return "Доброе утро"
    if 12 <= hr < 18:
        return "Добрый день"
    if 18 <= hr < 23:
        return "Добрый вечер"
    return "Доброй ночи"


def rounded(cv: tk.Canvas, x1: float, y1: float, x2: float, y2: float,
            r: float = 14, **kw):
    """Скруглённый прямоугольник на Canvas (polygon + smooth)."""
    r = min(r, (x2 - x1) / 2, (y2 - y1) / 2)
    pts = [x1 + r, y1, x2 - r, y1, x2, y1, x2, y1 + r, x2, y2 - r, x2, y2,
           x2 - r, y2, x1 + r, y2, x1, y2, x1, y2 - r, x1, y1 + r, x1, y1]
    return cv.create_polygon(pts, smooth=True, **kw)


def tier_label(profile: str) -> tuple[str, str]:
    """Название уровня и что он умеет — прямо из ядра.

    Не выписываем описания здесь: они лежат рядом с самими правилами
    доступа, иначе меню со временем начинает врать о правах.
    """
    tier = PROFILE_TIERS.get(profile, 0)
    return LEVELS[tier]["name"], LEVELS[tier]["can"]


# ═══════════════════════════════════════════════════════════════
#  Приложение
# ═══════════════════════════════════════════════════════════════

class NoraApp:
    """Десктопная мини-Нора в оформлении веб-версии."""

    def __init__(self) -> None:
        self.core = MiniNora(BASE / "data")
        self.tts_on = True
        # (who, text, подпись намерения)
        self.messages: list[tuple[str, str, str]] = []
        self._toasts: list[tk.Frame] = []
        self._skills: list[dict] = []

        self.root = tk.Tk()
        self.root.title("Mini Nora")
        self.root.geometry(f"{W}x{H}+100+60")
        self.root.minsize(760, 560)
        self.root.configure(bg=BG)
        try:
            # Тёмная полоса заголовка — окно сливается с интерфейсом
            self.root.configure(background=BG)
        except tk.TclError:
            pass

        self.font_chat = tkfont.Font(family="Helvetica", size=13)
        self.font_small = tkfont.Font(family="Helvetica", size=10)
        self.font_bold = tkfont.Font(family="Helvetica", size=12, weight="bold")

        self._build_topbar()
        self._build_hero()
        self._build_tiles()
        self._build_chat()
        self._build_composer()
        self.welcome()

        self.root.bind("<Control-k>", lambda e: self.open_palette())
        self.root.bind("<Command-k>", lambda e: self.open_palette())
        self.root.bind("<Escape>", lambda e: self._close_overlays())

    # ─── Шапка ────────────────────────────────────────────────

    def _build_topbar(self) -> None:
        bar = tk.Frame(self.root, bg=TOPBAR, highlightthickness=0)
        bar.pack(fill="x", side="top")

        left = tk.Frame(bar, bg=TOPBAR)
        left.pack(side="left", padx=MARGIN, pady=14)

        logo = tk.Label(left, text="⚡", bg=TOPBAR, fg=ACCENT,
                        font=("Helvetica", 22))
        logo.pack(side="left", padx=(0, 10))

        box = tk.Frame(left, bg=TOPBAR)
        box.pack(side="left")
        tk.Label(box, text="Mini Nora", bg=TOPBAR, fg=TEXT,
                 font=("Helvetica", 14, "bold")).pack(anchor="w")
        tk.Label(box, text="личный ассистент", bg=TOPBAR, fg=MUTED,
                 font=("Helvetica", 9)).pack(anchor="w")

        # ── справа: часы и кнопки ──
        right = tk.Frame(bar, bg=TOPBAR)
        right.pack(side="right", padx=MARGIN, pady=14)

        self.profile_btn = tk.Button(
            right, text="👑 —", bd=0, cursor="hand2",
            bg=CARD, fg=DIM, activebackground=CARD_HI, activeforeground=ACCENT,
            font=("Helvetica", 11), padx=12, pady=6,
            command=self.open_palette)
        self.profile_btn.pack(side="right", padx=(8, 0))

        self.tts_btn = tk.Button(
            right, text="🔈", bd=0, cursor="hand2",
            bg=CARD, fg=MUTED, activebackground=CARD_HI, activeforeground=ACCENT,
            font=("Helvetica", 13), width=3, command=self.toggle_tts)
        self.tts_btn.pack(side="right", padx=(8, 0))

        tk.Button(
            right, text="⌘", bd=0, cursor="hand2",
            bg=CARD, fg=MUTED, activebackground=CARD_HI, activeforeground=ACCENT,
            font=("Helvetica", 13), width=3,
            command=self.open_palette).pack(side="right", padx=(8, 0))

        self.dash_btn = tk.Button(
            right, text="✨", bd=0, cursor="hand2",
            bg=CARD, fg=MUTED, activebackground=CARD_HI, activeforeground=ACCENT,
            font=("Helvetica", 13), width=3, command=self.open_dashboard)
        self.dash_btn.pack(side="right", padx=(8, 0))

        self.clock_lbl = tk.Label(right, text="--:--", bg=TOPBAR, fg=MUTED,
                                  font=("Helvetica", 20, "bold"))
        self.clock_lbl.pack(side="right", padx=(0, 18))

    # ─── Приветствие ──────────────────────────────────────────

    def _build_hero(self) -> None:
        hero = tk.Frame(self.root, bg=BG)
        hero.pack(fill="x", padx=MARGIN, pady=(18, 10))

        self.hello = tk.Label(hero, text="", bg=BG, fg=TEXT,
                              font=("Helvetica", 22, "bold"))
        self.hello.pack(anchor="center")

        now = datetime.now()
        self.date_lbl = tk.Label(
            hero, text=f"{RU_DAYS[now.weekday()]}, {now.day} "
                       f"{RU_MONTHS[now.month - 1]} {now.year}",
            bg=BG, fg=MUTED, font=("Helvetica", 11))
        self.date_lbl.pack(anchor="center", pady=(2, 0))

    # ─── Ряд показателей ──────────────────────────────────────

    def _build_tiles(self) -> None:
        row = tk.Frame(self.root, bg=BG)
        row.pack(fill="x", padx=MARGIN, pady=(0, 12))

        self.tlabels: dict[str, tk.Label] = {}
        for i, (tid, ico, unit, cmd) in enumerate(TILES):
            tile = tk.Frame(row, bg=CARD, highlightthickness=1,
                            highlightbackground=BORDER)
            tile.grid(row=0, column=i, sticky="nsew", padx=3)
            row.columnconfigure(i, weight=1)

            tk.Label(tile, text=ico, bg=CARD, fg=TEXT,
                     font=("Helvetica", 14)).pack(pady=(8, 0))
            val = tk.Label(tile, text="0", bg=CARD, fg=ACCENT,
                           font=("Helvetica", 16, "bold"))
            val.pack()
            tk.Label(tile, text=unit, bg=CARD, fg=MUTED,
                     font=("Helvetica", 8)).pack(pady=(0, 8))

            self.tlabels[tid] = val

            # Плитки либо отправляют команду в чат, либо открывают панель.
            if cmd:
                for w in (tile, *tile.winfo_children()):
                    w.bind("<Button-1>", lambda e, c=cmd: self.send(c))
                    w.configure(cursor="hand2")
            elif tid == "achieved":
                for w in (tile, *tile.winfo_children()):
                    w.bind("<Button-1>", lambda e: self.open_dashboard())
                    w.configure(cursor="hand2")

    # ─── Чат ──────────────────────────────────────────────────

    def _build_chat(self) -> None:
        wrap = tk.Frame(self.root, bg=BG, highlightthickness=1,
                        highlightbackground=BORDER)
        wrap.pack(fill="both", expand=True, padx=MARGIN, pady=(0, 10))

        self.cv = tk.Canvas(wrap, bg=BG, highlightthickness=0, bd=0)
        self.cv.pack(side="left", fill="both", expand=True)
        bar = tk.Scrollbar(wrap, command=self.cv.yview, bg=BG,
                           troughcolor=CARD, width=10,
                           activebackground=CARD_HI)
        bar.pack(side="right", fill="y")
        self.cv.configure(yscrollcommand=bar.set)
        self.cv.bind("<Configure>", lambda e: self.layout())
        # колесо: macOS даёт малые delta, другие системы — кратные 120
        for widget in (self.cv, wrap):
            widget.bind("<MouseWheel>", self._wheel)
            widget.bind("<Button-4>", lambda e: self.cv.yview_scroll(-3, "units"))
            widget.bind("<Button-5>", lambda e: self.cv.yview_scroll(3, "units"))

    def _build_composer(self) -> None:
        chips = tk.Frame(self.root, bg=BG)
        chips.pack(fill="x", padx=MARGIN, pady=(0, 8))
        for ico, label, cmd in HINTS:
            tk.Button(chips, text=f"{ico} {label}", bd=0, cursor="hand2",
                      bg=CARD, fg=MUTED, font=("Helvetica", 9),
                      activebackground=CARD_HI, activeforeground=ACCENT,
                      padx=9, pady=4,
                      command=lambda c=cmd: self.send(c)
                      ).pack(side="left", padx=(0, 6))

        row = tk.Frame(self.root, bg=BG)
        row.pack(fill="x", padx=MARGIN, pady=(0, 18))

        self.entry_var = tk.StringVar()
        self.entry = tk.Entry(row, textvariable=self.entry_var, bg=CARD, fg=TEXT,
                              insertbackground=ACCENT, bd=0,
                              font=("Helvetica", 13),
                              highlightthickness=1,
                              highlightbackground=BORDER,
                              highlightcolor=ACCENT)
        self.entry.pack(side="left", fill="both", expand=True, ipady=10,
                        padx=(0, 8))
        self.entry.bind("<Return>", lambda e: self.send_from_entry())

        self.mic_btn = tk.Button(row, text="🎤", bd=0, cursor="hand2",
                                 bg=CARD, fg=MUTED, font=("Helvetica", 14),
                                 activebackground=CARD_HI, activeforeground=ACCENT,
                                 command=self.mic_input)
        self.mic_btn.pack(side="left", padx=4, ipady=6)

        tk.Button(row, text="➤", bd=0, cursor="hand2",
                  bg=BUBBLE_U, fg="#ffffff",
                  font=("Helvetica", 14, "bold"),
                  activebackground="#9a72ff", activeforeground="#ffffff",
                  command=self.send_from_entry).pack(side="left", ipady=6, ipadx=10)

    # ─── Чат: пузыри на Canvas ────────────────────────────────

    def add_msg(self, who: str, text: str, badge: str = "") -> None:
        self.messages.append((who, text, badge))
        self.layout(scroll_down=True)

    def layout(self, scroll_down: bool = False) -> None:
        """Перерисовывает все пузыри (сообщений немного — это дёшево)."""
        cv = self.cv
        cv.delete("all")
        cw = cv.winfo_width()
        if cw <= 1:
            cw = W - 2 * MARGIN - 2
        max_bw = int(cw * 0.58)

        y = 16
        for who, text, badge in self.messages:
            tmp = cv.create_text(0, 0, text=text, font=self.font_chat,
                                 width=max_bw, anchor="nw", justify="left")
            box = cv.bbox(tmp)
            cv.delete(tmp)
            tw, th = box[2] - box[0], box[3] - box[1]
            bw, bh = tw + 2 * PAD, th + 2 * PAD

            if who == "user":
                x1 = cw - 16 - bw
                fill, fg = BUBBLE_U, "#ffffff"
            else:
                x1 = 16 + 40          # место под аватар
                fill, fg = CARD, DIM

            x2 = x1 + bw
            rounded(cv, x1, y, x2, y + bh, r=14, fill=fill, outline="")
            if who == "user":
                cv.create_polygon(x2, y + bh - 16, x2 + 7, y + bh,
                                  x2 - 5, y + bh, fill=fill, outline="")
            else:
                cv.create_polygon(x1, y + bh - 16, x1 - 7, y + bh,
                                  x1 + 5, y + bh, fill=fill, outline="")

            cv.create_text(x1 + PAD, y + PAD, text=text, font=self.font_chat,
                           width=max_bw, anchor="nw", justify="left", fill=fg)

            # Подпись под ответом: распознанное намерение и время.
            if badge and who == "bot":
                cv.create_text(x1 + PAD, y + bh + 9, text=badge,
                               font=self.font_small, fill=MUTED, anchor="w")

            if who != "user":
                rounded(cv, 12, y, 48, y + 36, r=12, fill=CARD_HI, outline="")
                cv.create_text(30, y + 18, text="⚡",
                               font=("Helvetica", 14), fill=ACCENT)
                y += 20           # место под подпись
            y += bh + GAP

        content_h = y + 8
        cv.configure(scrollregion=(0, 0, cw, max(content_h, cv.winfo_height())))
        if scroll_down:
            cv.yview_moveto(1.0)

    def _wheel(self, event: tk.Event) -> str:
        d = getattr(event, "delta", 0)
        step = -d if abs(d) < 120 else -(d // 120)
        if step:
            self.cv.yview_scroll(step, "units")
        return "break"

    # ─── Диалог ───────────────────────────────────────────────

    def welcome(self) -> None:
        self.add_msg("bot",
                     "Привет! Я мини-Нора 👋\n"
                     "Нажмите Ctrl+K, чтобы увидеть, что я умею, "
                     "или просто напишите — например, «напомни через 10 "
                     "минут выпить воду».")
        self.refresh()

    def send_from_entry(self) -> None:
        text = self.entry_var.get().strip()
        if text:
            self.entry_var.set("")
            self.send(text)

    def send(self, text: str) -> None:
        text = (text or "").strip()
        if not text:
            return
        self.add_msg("user", text)
        self.add_msg("bot", "…")
        self._close_overlays()
        threading.Thread(target=self._worker, args=(text,), daemon=True).start()

    def _worker(self, text: str) -> None:
        # process(), а не handle(): возвращает намерение для подписи
        # под ответом — так же, как в веб-версии.
        result = self.core.process(text)
        self.root.after(0, lambda: self._finish(result))

    def _finish(self, result: dict) -> None:
        if self.messages and self.messages[-1][0] == "bot" \
                and self.messages[-1][1] == "…":
            self.messages.pop()
        self.add_msg("bot", result["reply"], result.get("intent", ""))
        self.refresh()
        self.speak(result["reply"])

    # ─── Профиль и показатели ─────────────────────────────────

    def select_profile(self, key: str) -> None:
        reply = self.core.switch_profile(key)
        self._close_overlays()
        self.add_msg("bot", reply)
        self.refresh()
        self.toast(PROFILE_ICONS.get(key, "•"),
                   f"Профиль: {tier_label(key)[0]}", "Права доступа обновлены")

    def _snapshot(self) -> dict:
        brain = self.core.brain
        history = brain.get("history") or []
        return {
            "stats": nora_analytics.collect_stats(brain, history),
            "streak": nora_analytics.days_streak(
                nora_analytics.active_days(history)),
            "achievements": nora_analytics.evaluate_achievements(
                nora_analytics.collect_stats(brain, history),
                set(brain.get("achievements") or [])),
            "insights": nora_analytics.analyze_insights(history, brain),
            "mood": nora_analytics.mood_timeline(history),
        }

    def refresh(self) -> None:
        """Обновляет шапку, кнопку профиля и ряд показателей."""
        name = self.core.user_name()
        self.hello.configure(
            text=greeting_by_hour() + (f", {name}" if name else ""))
        if name:
            self.entry.configure(insertbackground=ACCENT)

        cur = self.core.current_profile()
        label, _ = tier_label(cur)
        self.profile_btn.configure(
            text=f"{PROFILE_ICONS.get(cur, '•')} {label}",
            fg=ACCENT if cur == "owner" else DIM)

        snap = self._snapshot()
        stats = snap["stats"]
        values = {
            "streak": snap["streak"],
            "facts": stats["facts"],
            "reminders": stats["reminders_created"],
            "notes": stats["notes"],
            "shopping": stats["shopping"],
            "achieved": sum(1 for a in snap["achievements"] if a["done"]),
        }
        for tid, _ico, _unit, _cmd in TILES:
            self.tlabels[tid].configure(text=str(values[tid]))

    # ─── Наложения: палитра и панель ──────────────────────────

    def _overlay(self, title: str, w: int, h: int) -> tk.Toplevel:
        """Полупрозрачное-тёмное окно поверх главного."""
        top = tk.Toplevel(self.root)
        top.title(title)
        top.geometry(f"{w}x{h}")
        top.configure(bg=CARD)
        top.transient(self.root)
        top.resizable(False, False)
        self._top = top
        return top

    def _close_overlays(self) -> None:
        top = getattr(self, "_top", None)
        if top and top.winfo_exists():
            top.destroy()
        self._top = None

    def _load_skills(self) -> list[dict]:
        """Навыки берём из ядра, чтобы список не устарел."""
        if self._skills:
            return self._skills
        for intent, _pattern in PATTERNS:
            if intent == "conversation":
                continue
            self._skills.append({
                "intent": intent,
                "label": INTENT_LABELS.get(intent, intent),
                "example": SKILL_EXAMPLES.get(intent, "—"),
            })
        self._skills.sort(key=lambda s: s["label"])
        return self._skills

    def open_palette(self) -> None:
        """Ctrl+K: список навыков и профилей в одном окне."""
        self._close_overlays()
        top = self._overlay("Палитра команд", 520, 460)
        top.bind("<Escape>", lambda e: self._close_overlays())
        top.focus_set()

        tk.Label(top, text="⌘  Что сделать?", bg=CARD, fg=TEXT,
                 font=("Helvetica", 13, "bold")).pack(anchor="w",
                                                      padx=18, pady=(16, 8))

        query = tk.StringVar()
        entry = tk.Entry(top, textvariable=query, bg=TOPBAR, fg=TEXT,
                         insertbackground=ACCENT, bd=0,
                         font=("Helvetica", 13),
                         highlightthickness=1,
                         highlightbackground=BORDER,
                         highlightcolor=ACCENT)
        entry.pack(fill="x", padx=18, ipady=8)
        entry.focus_set()

        listbox = tk.Listbox(
            top, bg=TOPBAR, fg=DIM, bd=0, highlightthickness=1,
            highlightbackground=BORDER, font=("Helvetica", 11),
            activestyle="none", selectbackground=CARD_HI, selectforeground=ACCENT)
        listbox.pack(fill="both", expand=True, padx=18, pady=(10, 8))

        state = {"items": []}

        def fill() -> None:
            text = query.get().strip().lower()
            listbox.delete(0, "end")
            rows = []
            for skill in self._load_skills():
                if not text or text in skill["label"].lower() \
                        or text in skill["example"].lower():
                    rows.append(("skill", skill["example"],
                                 f"{skill['label']}   —   {skill['example']}"))
            for profile in PROFILE_TIERS:
                name, can = tier_label(profile)
                label = f"{PROFILE_ICONS.get(profile, '•')} Профиль: {name}"
                if not text or text in name.lower() or "профил" in text:
                    rows.append(("profile", profile, f"{label}   —   {can}"))
            state["items"] = rows
            for _kind, _value, line in rows:
                listbox.insert("end", line)
            if rows:
                listbox.selection_set(0)

        def run_selected(_event=None) -> str:
            sel = listbox.curselection()
            if not sel:
                return "break"
            kind, value, _line = state["items"][sel[0]]
            top.destroy()
            self._top = None
            if kind == "skill":
                self.send(value)
            else:
                self.select_profile(value)
            return "break"

        entry.bind("<KeyRelease>", lambda e: fill())
        entry.bind("<Return>", run_selected)
        entry.bind("<Down>", lambda e: (listbox.focus_set(), "break")[1])
        listbox.bind("<Return>", run_selected)
        listbox.bind("<Double-Button-1>", run_selected)
        listbox.bind("<Button-1>",
                     lambda e: self.root.after(30, lambda: None))

        tk.Label(top, text="↑ ↓ — выбрать,  Enter — выполнить,  Esc — закрыть",
                 bg=CARD, fg=MUTED, font=("Helvetica", 9)).pack(pady=(0, 12))
        fill()

    def open_dashboard(self) -> None:
        """Окно «Я и Нора»: график настроения, выводы, достижения."""
        self._close_overlays()
        top = self._overlay("Я и Нора", 620, 620)
        snap = self._snapshot()

        tk.Label(top, text="✨  Я и Нора", bg=CARD, fg=TEXT,
                 font=("Helvetica", 15, "bold")).pack(anchor="w",
                                                      padx=20, pady=(16, 10))

        body = tk.Frame(top, bg=CARD)
        body.pack(fill="both", expand=True, padx=20, pady=(0, 16))

        # ── график настроения ──
        tk.Label(body, text="Что я заметила", bg=CARD, fg=DIM,
                 font=("Helvetica", 12, "bold")).pack(anchor="w")

        points = snap["mood"]
        if len(points) >= 2:
            chart = tk.Canvas(body, bg=TOPBAR, height=110,
                              highlightthickness=1,
                              highlightbackground=BORDER, bd=0)
            chart.pack(fill="x", pady=(8, 14))

            def draw_chart(event=None) -> None:
                chart.delete("all")
                cw = chart.winfo_width()
                ch = chart.winfo_height()
                if cw <= 1 or ch <= 1:
                    return
                mid = ch / 2
                chart.create_line(0, mid, cw, mid, fill=BORDER,
                                  dash=(4, 5))
                step = cw / (len(points) - 1)

                def to_y(score: float) -> float:
                    return mid - score * (ch / 2) * 0.92

                coords = [(i * step, to_y(p["score"]))
                          for i, p in enumerate(points)]
                flat = [c for pair in coords for c in pair]
                chart.create_line(*flat, fill=ACCENT, width=2, smooth=True)
                last = points[-1]
                chart.create_text(8, 8, text="отлично", anchor="nw",
                                  fill=MUTED, font=("Helvetica", 8))
                chart.create_text(8, ch - 8, text="устало", anchor="sw",
                                  fill=MUTED, font=("Helvetica", 8))
                chart.create_text(
                    cw - 8, 8, text=f"{last['icon']} {last['mood']}",
                    anchor="ne", fill=DIM, font=("Helvetica", 9))

            chart.bind("<Configure>", draw_chart)
            self.root.after(60, draw_chart)
        else:
            tk.Label(body,
                     text="🌤  Поговорите ещё немного — и я начну "
                          "отмечать ваше настроение.",
                     bg=CARD, fg=MUTED, font=("Helvetica", 10),
                     justify="left", wraplength=540).pack(anchor="w",
                                                          pady=(6, 14))

        for insight in snap["insights"]:
            card = tk.Frame(body, bg=TOPBAR)
            card.pack(fill="x", pady=3)
            tk.Label(card, text=f"{insight['icon']}  {insight['title']}",
                     bg=TOPBAR, fg=TEXT, font=("Helvetica", 11, "bold"),
                     anchor="w", justify="left").pack(fill="x", padx=12,
                                                       pady=(8, 0))
            tk.Label(card, text=insight["text"], bg=TOPBAR, fg=MUTED,
                     font=("Helvetica", 9), anchor="w", justify="left",
                     wraplength=520).pack(fill="x", padx=12, pady=(0, 8))

        # ── достижения ──
        tk.Label(body, text="Достижения", bg=CARD, fg=DIM,
                 font=("Helvetica", 12, "bold")).pack(anchor="w",
                                                      pady=(12, 4))
        done = sum(1 for a in snap["achievements"] if a["done"])
        tk.Label(body, text=f"Открыто {done} из {len(snap['achievements'])}",
                 bg=CARD, fg=MUTED, font=("Helvetica", 9)).pack(anchor="w",
                                                               pady=(0, 6))

        grid = tk.Frame(body, bg=CARD)
        grid.pack(fill="x")
        for i, item in enumerate(snap["achievements"]):
            cell = tk.Frame(grid, bg=TOPBAR if not item["done"] else "#2a2350",
                            highlightthickness=1,
                            highlightbackground=ACCENT if item["done"]
                            else BORDER)
            cell.grid(row=i // 2, column=i % 2, sticky="nsew",
                      padx=3, pady=3)
            grid.columnconfigure(0, weight=1)
            grid.columnconfigure(1, weight=1)

            row = tk.Frame(cell, bg=cell["bg"])
            row.pack(fill="x", padx=10, pady=(8, 0))
            tk.Label(row, text=item["icon"], bg=cell["bg"], fg=TEXT,
                     font=("Helvetica", 13)).pack(side="left")
            text_box = tk.Frame(row, bg=cell["bg"])
            text_box.pack(side="left", fill="x", expand=True, padx=(8, 0))
            tk.Label(text_box, text=item["name"], bg=cell["bg"], fg=TEXT,
                     font=("Helvetica", 10, "bold"),
                     anchor="w").pack(fill="x")
            tk.Label(text_box, text=item["desc"], bg=cell["bg"], fg=MUTED,
                     font=("Helvetica", 8), anchor="w").pack(fill="x")

            # полоска прогресса
            track = tk.Frame(cell, bg=BORDER, height=4)
            track.pack(fill="x", padx=10, pady=(6, 0))
            track.pack_propagate(False)
            if item["percent"]:
                tk.Frame(track, bg=ACCENT,
                         width=int((track.winfo_reqwidth()
                                    or 240) * item["percent"] / 100)
                         ).place(x=0, y=0, relheight=1)
            tk.Label(cell, text=f"{item['current']} / {item['goal']}",
                     bg=cell["bg"], fg=MUTED,
                     font=("Helvetica", 8)).pack(anchor="w", padx=10,
                                                 pady=(3, 6))

    # ─── Голос ────────────────────────────────────────────────

    def mic_input(self) -> None:
        self.add_msg("bot", "🎤 Слушаю… скажите команду.")
        threading.Thread(target=self._mic_worker, daemon=True).start()

    def _mic_worker(self) -> None:
        text = listen(timeout=5, phrase_limit=6)
        if text:
            self.root.after(0, lambda: self.send(text))
        else:
            self.root.after(0, lambda: self.add_msg(
                "bot", "Не расслышал. Повторите или напишите текстом."))

    def toggle_tts(self) -> None:
        self.tts_on = not self.tts_on
        self.tts_btn.configure(text="🔊" if self.tts_on else "🔈",
                               fg=ACCENT if self.tts_on else MUTED)

    def test_tts(self) -> None:
        """Проверка озвучки: произносит тестовую фразу текущим голосом."""
        threading.Thread(
            target=say,
            args=("Проверка озвучки. Я вас слышу. Чем могу помочь?",
                  BASE / "data"),
            daemon=True).start()

    def speak(self, reply: str) -> None:
        if self.tts_on and reply and not reply.startswith("❌"):
            threading.Thread(target=say, args=(reply, BASE / "data"),
                             daemon=True).start()

    # ─── Напоминания: тосты ───────────────────────────────────

    def check_reminders(self) -> None:
        try:
            for r in self.core.check_reminders():
                self.add_msg("bot", f"Напоминаю: {r['text']}!")
                self.toast("⏰", r["text"])
                self.speak(f"Напоминаю: {r['text']}.")
        except Exception:
            # Планировщик не должен умирать: тихо повторим через цикл.
            pass
        self.root.after(20000, self.check_reminders)

    def toast(self, icon: str, text: str, sub: str = "") -> None:
        """Всплывающая карточка справа сверху; исчезает через 7 секунд."""
        t = tk.Frame(self.root, bg=CARD, highlightthickness=1,
                     highlightbackground=ACCENT)
        t.place(relx=1.0, rely=0.0, x=-24, y=24 + len(self._toasts) * 74,
                width=340, height=62, anchor="ne")
        tk.Label(t, text=icon, bg=CARD, fg=ACCENT,
                 font=("Helvetica", 17)).place(x=12, y=18)
        tk.Label(t, text=text[:56], bg=CARD, fg=TEXT, wraplength=250,
                 font=("Helvetica", 11), justify="left",
                 anchor="w").place(x=48, y=8 if sub else 24)
        if sub:
            tk.Label(t, text=sub[:48], bg=CARD, fg=MUTED,
                     font=("Helvetica", 9), justify="left",
                     anchor="w").place(x=48, y=28)
        self._toasts.append(t)
        self.root.after(7000, lambda: self._hide_toast(t))

    def _hide_toast(self, t: tk.Frame) -> None:
        if t in self._toasts:
            self._toasts.remove(t)
        try:
            t.destroy()
        except tk.TclError:
            return
        for i, fr in enumerate(self._toasts):   # сдвинуть остальные вверх
            fr.place_configure(y=24 + i * 74)

    # ─── Часы и запуск ────────────────────────────────────────

    def tick_clock(self) -> None:
        self.clock_lbl.configure(
            text=datetime.now().strftime("%H:%M"))
        self.root.after(15000, self.tick_clock)

    def run(self) -> None:
        self.refresh()
        self.tick_clock()
        self.root.after(20000, self.check_reminders)
        self.root.after(200, lambda: self.layout(scroll_down=True))
        self.root.mainloop()


def main() -> None:
    NoraApp().run()


if __name__ == "__main__":
    main()
