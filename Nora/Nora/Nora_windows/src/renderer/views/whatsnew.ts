import type { ChangelogFile } from "../../shared/api";
import { button, h } from "../dom";
import { t } from "../i18n";
import { nora, save, state } from "../state";

export interface Entry {
  version: string;
  date: string;
  sections: { title: string; items: string[] }[];
}

/// Markdown заметки → разделы и пункты; продолжение пункта (строка с отступом) склеивается с ним.
/// Те же правила, что у Changelog.parse в версии для Mac.
export function parse(text: string, version: string): Entry {
  let date = "";
  const sections: { title: string; items: string[] }[] = [];
  const clean = (line: string) => line.replaceAll("**", "").replaceAll("`", "").trim();
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith("# ")) continue;
    if (line.startsWith("Дата:") || line.startsWith("Date:")) {
      date = clean(line.slice(5)).split(".")[0];
      continue;
    }
    if (line.startsWith("## ")) {
      sections.push({ title: clean(line.slice(3)), items: [] });
      continue;
    }
    if (!sections.length) sections.push({ title: "Изменения", items: [] });
    const items = sections[sections.length - 1].items;
    if (line.startsWith("- ") || line.startsWith("* ")) items.push(clean(line.slice(2)));
    else if (raw.startsWith(" ") && items.length) items[items.length - 1] += " " + clean(line);
    else items.push(clean(line));
  }
  return { version, date, sections: sections.filter((s) => s.items.length) };
}

let cache: Entry[] | null = null;
async function entries(): Promise<Entry[]> {
  cache ??= (await nora.changelog()).map((f: ChangelogFile) => parse(f.text, f.version));
  return cache;
}

function entryView(entry: Entry): HTMLElement {
  return h("article", { class: "card release" },
    h("div", { class: "row" }, h("h2", null, t("Версия") + " " + entry.version), h("div", { class: "grow" }), h("span", { class: "dim" }, entry.date)),
    ...entry.sections.map((s) => h("section", null, h("h3", null, s.title), h("ul", null, ...s.items.map((item) => h("li", null, item))))));
}

export function renderWhatsNew(root: HTMLElement): () => void {
  const list = h("div", { class: "stack" });
  root.append(h("div", { class: "page narrow" }, h("header", { class: "page-head" }, h("h1", null, t("Что нового"))), list));
  entries().then((all) => {
    list.replaceChildren(...(all.length ? all.map(entryView) : [h("p", { class: "dim" }, t("Заметок к выпускам нет"))]));
  });
  return () => {};
}

/// После обновления — один раз плашка с заметкой к текущей версии.
export async function showIfUpdated() {
  if (state.seenVersion === nora.version) return;
  const first = !state.seenVersion;
  state.seenVersion = nora.version;
  save("seenVersion");
  const entry = (await entries()).find((e) => e.version === nora.version);
  if (!entry) return;
  const close = () => overlay.remove();
  const overlay = h("div", { class: "overlay", onmousedown: (e: MouseEvent) => e.target === overlay && close() },
    h("div", { class: "dialog wide", role: "dialog", "aria-label": t("Что нового") },
      h("h2", null, first ? t("Добро пожаловать в Нору для Windows") : t("Что нового в версии") + " " + entry.version),
      h("div", { class: "release-body" }, ...entry.sections.map((s) =>
        h("section", null, h("h3", null, s.title), h("ul", null, ...s.items.map((item) => h("li", null, item)))))),
      h("div", { class: "row end" }, button("Понятно", { kind: "primary", onclick: close }))));
  document.body.append(overlay);
}
