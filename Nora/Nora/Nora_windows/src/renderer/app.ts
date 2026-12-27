import { h, icon } from "./dom";
import { t } from "./i18n";
import { player, restore, toggle, next } from "./player";
import { loadKeys, loadState, nora, on, state } from "./state";
import { renderAssistant } from "./views/assistant";
import { renderMusic } from "./views/music";
import { renderNotes } from "./views/notes";
import { avatar, renderSettings } from "./views/settings";
import { renderWhatsNew, showIfUpdated } from "./views/whatsnew";

const sections = [
  { id: "assistant", title: "Ассистент", icon: "assistant" },
  { id: "music", title: "Музыка", icon: "music" },
  { id: "notes", title: "Заметки", icon: "notes" },
  { id: "whatsnew", title: "Что нового", icon: "news" },
  { id: "settings", title: "Настройки", icon: "settings" },
];

let current = "assistant";
let cleanup: () => void = () => {};
const main = h("main", { class: "content" });
const sidebar = h("aside", { class: "sidebar" });

function go(view: string, tab?: string) {
  current = view;
  cleanup();
  main.replaceChildren();
  main.className = "content view-" + view;
  cleanup = view === "assistant" ? renderAssistant(main, go)
    : view === "music" ? renderMusic(main)
    : view === "notes" ? renderNotes(main)
    : view === "whatsnew" ? renderWhatsNew(main)
    : renderSettings(main, tab);
  paintSidebar();
}

/// Текст поверх цвета: светлый или тёмный — по относительной яркости (как в WCAG).
function readableOn(hex: string): string {
  const n = parseInt(hex.slice(1), 16);
  const lin = (v: number) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
  const l = 0.2126 * lin((n >> 16) & 255) + 0.7152 * lin((n >> 8) & 255) + 0.0722 * lin(n & 255);
  return l > 0.179 ? "#111111" : "#ffffff";
}

function applyColors() {
  const root = document.documentElement.style;
  const c = state.colors;
  root.setProperty("--bg", c.bg);
  root.setProperty("--sidebar", c.sidebar);
  root.setProperty("--mine", c.mine);
  root.setProperty("--mine-text", readableOn(c.mine));
  root.setProperty("--nora", c.nora);
  root.setProperty("--nora-text", readableOn(c.nora));
  const light = readableOn(c.bg) === "#111111";
  document.documentElement.classList.toggle("light-bg", light);
}

const mini = h("div", { class: "mini-player" });
function paintMini() {
  const track = player.track;
  mini.classList.toggle("hidden", !track);
  if (!track) return;
  mini.replaceChildren(
    h("button", { class: "mini-text", title: t("Открыть музыку"), onclick: () => go("music") },
      h("span", { class: "mini-title" }, track.title), h("span", { class: "mini-artist" }, track.artist)),
    h("button", { class: "icon-btn", title: t(player.playing ? "Пауза" : "Играть"), "aria-label": t(player.playing ? "Пауза" : "Играть"), onclick: toggle },
      icon(player.playing ? "pause" : "play", 16)),
    h("button", { class: "icon-btn", title: t("Дальше"), "aria-label": t("Дальше"), onclick: () => next() }, icon("next", 16)));
}

function paintSidebar() {
  const { name, username } = state.profile;
  sidebar.replaceChildren(
    h("div", { class: "drag-strip" }),
    h("button", { class: "profile-chip", title: t("Профиль"), onclick: () => go("settings", "profile") },
      avatar(36),
      h("span", { class: "profile-text" },
        h("span", { class: "profile-name" }, name || t("Ваш профиль")),
        h("span", { class: "profile-user" }, username ? "@" + username : t("Добавьте имя и фото")))),
    h("nav", { class: "menu", "aria-label": t("Разделы") }, ...sections.map((s) =>
      h("button", { class: "menu-item" + (s.id === current ? " active" : ""), "aria-current": s.id === current ? "page" : undefined,
        onclick: () => go(s.id) }, icon(s.icon, 19), h("span", null, t(s.title))))),
    h("div", { class: "grow" }),
    mini);
  paintMini();
}

let lastMini = "";
async function start() {
  await Promise.all([loadState(), loadKeys()]);
  document.documentElement.lang = state.lang;
  document.documentElement.classList.add("platform-" + nora.platform);
  applyColors();
  document.body.append(h("div", { class: "titlebar" }), h("div", { class: "app" }, sidebar, main));
  restore();
  go("assistant");
  on("colors", applyColors);
  on("profile", paintSidebar);
  on("lang", () => {
    document.documentElement.lang = state.lang;
    go(current);
  });
  // Мини-плеер перерисовывается при смене трека или паузы, а не на каждом тике времени.
  on("player", () => {
    const key = (player.track?.id ?? "") + player.playing;
    if (key !== lastMini) {
      lastMini = key;
      paintMini();
    }
  });
  // Пробел — пауза/играть, если курсор не в поле ввода.
  addEventListener("keydown", (e) => {
    const target = e.target as HTMLElement;
    if (e.code === "Space" && !/^(INPUT|TEXTAREA|SELECT|BUTTON)$/.test(target.tagName) && current === "music") {
      e.preventDefault();
      toggle();
    }
  });
  showIfUpdated();
}

start();
