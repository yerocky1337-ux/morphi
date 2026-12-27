import { t } from "./i18n";

type Child = Node | string | number | null | undefined | false;
type Attrs = Record<string, unknown> | null;

/// Маленький помощник вместо фреймворка: h("div", { class: "row", onclick }, детей…).
export function h<K extends keyof HTMLElementTagNameMap>(tag: K, attrs?: Attrs, ...children: Child[]): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs ?? {})) {
    if (value === undefined || value === null || value === false) continue;
    if (key.startsWith("on") && typeof value === "function") {
      el.addEventListener(key.slice(2), value as EventListener);
    } else if (key === "style" && typeof value === "object") {
      Object.assign(el.style, value);
    } else if (key === "class") {
      el.className = String(value);
    } else if (key === "value" || key === "checked" || key === "disabled" || key === "selected") {
      (el as any)[key] = value;
    } else {
      el.setAttribute(key, value === true ? "" : String(value));
    }
  }
  append(el, children);
  return el;
}

export function append(el: Element, children: Child[]) {
  for (const child of children) {
    if (child === null || child === undefined || child === false) continue;
    el.append(child instanceof Node ? child : String(child));
  }
}

const paths: Record<string, string> = {
  assistant: "M4 5h16v11H8l-4 4z M8 9.5h8 M8 12.5h5",
  music: "M9 18V6l11-2v12 M9 18a3 3 0 1 1-6 0 3 3 0 0 1 6 0z M20 16a3 3 0 1 1-6 0 3 3 0 0 1 6 0z",
  notes: "M6 3h9l4 4v14H6z M14 3v5h5 M9 12h7 M9 16h7",
  news: "M12 3l2.6 5.6 6 .7-4.5 4.1 1.2 6L12 16.4 6.7 19.4l1.2-6L3.4 9.3l6-.7z",
  settings: "M12 15.5a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z M19.4 13a7.6 7.6 0 0 0 0-2l2-1.6-2-3.4-2.4 1a7.5 7.5 0 0 0-1.7-1L15 3.5h-4l-.4 2.5a7.5 7.5 0 0 0-1.7 1l-2.4-1-2 3.4 2 1.6a7.6 7.6 0 0 0 0 2l-2 1.6 2 3.4 2.4-1a7.5 7.5 0 0 0 1.7 1l.4 2.5h4l.4-2.5a7.5 7.5 0 0 0 1.7-1l2.4 1 2-3.4z",
  play: "M7 4.5v15l13-7.5z",
  pause: "M7 4h3.5v16H7z M13.5 4H17v16h-3.5z",
  next: "M5 5v14l10-7z M17 5h2.5v14H17z",
  prev: "M19 5v14L9 12z M4.5 5H7v14H4.5z",
  shuffle: "M3 7h3.5c4 0 6.5 10 11 10H21 M3 17h3.5c1.6 0 2.8-1.5 3.9-3.4 M13.6 10.4C14.7 8.5 15.9 7 17.5 7H21 M18 4l3 3-3 3 M18 14l3 3-3 3",
  repeat: "M4 11V9a3 3 0 0 1 3-3h13l-3-3 M20 13v2a3 3 0 0 1-3 3H4l3 3",
  volume: "M4 9.5h4l5-4.5v14l-5-4.5H4z M16.5 8.5a5 5 0 0 1 0 7 M19 6a8.5 8.5 0 0 1 0 12",
  plus: "M12 5v14 M5 12h14",
  folder: "M3 6.5h6l2 2.5h10v10H3z",
  trash: "M4 7h16 M9 7V4h6v3 M6.5 7l1 13h9l1-13",
  send: "M4 12l16-8-6 16-2.5-6.5z M11.5 13.5L20 4",
  stop: "M7 7h10v10H7z",
  search: "M10.5 17a6.5 6.5 0 1 1 0-13 6.5 6.5 0 0 1 0 13z M15.5 15.5L20 20",
  more: "M5.5 12h.01 M12 12h.01 M18.5 12h.01",
  telegram: "M21 4L3 11l6 2.5L18 7l-7 7.5V20l3.2-3.8L18 19z",
  user: "M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8z M4.5 20a7.5 7.5 0 0 1 15 0",
  close: "M6 6l12 12 M18 6L6 18",
  link: "M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1 M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1",
};

export function icon(name: string, size = 18): SVGSVGElement {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("width", String(size));
  svg.setAttribute("height", String(size));
  // Кнопки плеера — залитые фигуры, остальные значки — контурные.
  svg.setAttribute("class", /^(play|pause|next|prev|stop)$/.test(name) ? "icon solid" : "icon");
  svg.setAttribute("aria-hidden", "true");
  for (const d of (paths[name] ?? "").split(" M")) {
    const path = document.createElementNS(ns, "path");
    path.setAttribute("d", d.startsWith("M") ? d : "M" + d);
    svg.append(path);
  }
  return svg;
}

export function button(label: string | null, opts: { icon?: string; kind?: string; title?: string; onclick?: (e: MouseEvent) => void } = {}) {
  return h("button", { class: "btn " + (opts.kind ?? ""), title: opts.title ? t(opts.title) : undefined,
                       "aria-label": !label && opts.title ? t(opts.title) : undefined, onclick: opts.onclick },
           opts.icon ? icon(opts.icon) : null, label ? h("span", null, t(label)) : null);
}

let toastTimer = 0;
export function toast(text: string) {
  let el = document.getElementById("toast");
  if (!el) {
    el = h("div", { id: "toast", role: "status" });
    document.body.append(el);
  }
  el.textContent = text;
  el.classList.add("show");
  clearTimeout(toastTimer);
  toastTimer = window.setTimeout(() => el!.classList.remove("show"), 2600);
}

/// Всплывающее меню у точки (правый щелчок или кнопка «⋯»).
export function popupMenu(x: number, y: number, items: { label: string; onclick: () => void; danger?: boolean }[]) {
  document.querySelector(".popup")?.remove();
  const menu = h("div", { class: "popup", role: "menu" },
    ...items.map((item) => h("button", { class: "popup-item" + (item.danger ? " danger" : ""), role: "menuitem",
      onclick: () => { menu.remove(); item.onclick(); } }, item.label)));
  document.body.append(menu);
  const rect = menu.getBoundingClientRect();
  menu.style.left = Math.min(x, innerWidth - rect.width - 8) + "px";
  menu.style.top = Math.min(y, innerHeight - rect.height - 8) + "px";
  const close = (e: Event) => {
    if (e instanceof KeyboardEvent && e.key !== "Escape") return;
    if (e.type === "mousedown" && menu.contains(e.target as Node)) return;
    menu.remove();
    removeEventListener("mousedown", close, true);
    removeEventListener("keydown", close, true);
  };
  setTimeout(() => {
    addEventListener("mousedown", close, true);
    addEventListener("keydown", close, true);
  });
}

/// Простое окно с вопросом (имя плейлиста и т. п.).
export function prompt(title: string, value: string, onDone: (value: string) => void) {
  const input = h("input", { class: "field", value, "aria-label": title });
  const close = () => overlay.remove();
  const done = () => {
    const text = input.value.trim();
    close();
    if (text) onDone(text);
  };
  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter") done();
    if (e.key === "Escape") close();
  });
  const overlay = h("div", { class: "overlay", onmousedown: (e: MouseEvent) => e.target === overlay && close() },
    h("div", { class: "dialog", role: "dialog", "aria-label": title },
      h("h3", null, title), input,
      h("div", { class: "row end" }, button("Отмена", { onclick: close }), button("Готово", { kind: "primary", onclick: done }))));
  document.body.append(overlay);
  input.focus();
  input.select();
}

export function formatTime(seconds: number): string {
  if (!isFinite(seconds) || seconds < 0) return "0:00";
  const s = Math.floor(seconds);
  return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
}

export function uid(): string {
  return Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
}
