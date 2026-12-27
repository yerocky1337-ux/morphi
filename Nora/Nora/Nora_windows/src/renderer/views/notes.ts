import { button, h, icon, toast, uid } from "../dom";
import { t } from "../i18n";
import { save, state, type Note } from "../state";

let query = "";
/// Удалённые заметки — для Ctrl+Z (последняя удалённая возвращается первой).
const trash: { note: Note; index: number }[] = [];

function dateText(time: number): string {
  return new Date(time).toLocaleString(state.lang === "en" ? "en-GB" : "ru-RU",
    { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
}

export function renderNotes(root: HTMLElement): () => void {
  const input = h("textarea", { class: "field note-input", rows: "3", placeholder: t("Новая заметка… (Ctrl+Enter — сохранить)"), "aria-label": t("Новая заметка") });
  const list = h("div", { class: "notes-list" });
  const search = h("input", { class: "field search", placeholder: t("Поиск"), value: query, "aria-label": t("Поиск по заметкам"),
    oninput: () => { query = search.value; paint(); } });
  const counter = h("span", { class: "dim" });

  const add = () => {
    const text = input.value.trim();
    if (!text) return;
    const now = Date.now();
    state.notes.unshift({ id: uid(), text, created: now, updated: now });
    input.value = "";
    save("notes");
    paint();
  };

  const remove = (note: Note) => {
    const index = state.notes.indexOf(note);
    state.notes.splice(index, 1);
    trash.push({ note, index });
    save("notes");
    paint();
    toast(t("Заметка удалена — Ctrl+Z вернёт её"));
  };

  const edit = (note: Note, card: HTMLElement) => {
    const area = h("textarea", { class: "field note-edit", value: note.text, "aria-label": t("Текст заметки") });
    area.style.height = Math.max(80, card.clientHeight) + "px";
    let finished = false;
    const finish = (keep: boolean) => {
      if (finished) return;
      finished = true;
      const text = area.value.trim();
      if (keep && text && text !== note.text) {
        note.text = text;
        note.updated = Date.now();
        save("notes");
      }
      paint();
    };
    area.addEventListener("keydown", (e) => {
      if (e.key === "Escape") finish(false);
      if (e.key === "Enter" && e.ctrlKey) finish(true);
    });
    area.addEventListener("blur", () => finish(true));
    card.replaceChildren(area);
    area.focus();
  };

  const paint = () => {
    const q = query.trim().toLowerCase();
    const shown = q ? state.notes.filter((n) => n.text.toLowerCase().includes(q)) : state.notes;
    counter.textContent = t("заметок: ") + state.notes.length;
    if (!shown.length) {
      list.replaceChildren(h("div", { class: "empty" }, h("p", null, q ? t("Ничего не нашлось") : t("Заметок пока нет"))));
      return;
    }
    list.replaceChildren(...shown.map((note) => {
      const card: HTMLElement = h("article", { class: "note card" },
        h("div", { class: "note-text", title: t("Щелчок — изменить"), onclick: () => edit(note, card) }, note.text),
        h("div", { class: "row note-foot" },
          h("span", { class: "dim small" }, dateText(note.updated)),
          h("div", { class: "grow" }),
          h("button", { class: "icon-btn", title: t("Удалить"), "aria-label": t("Удалить"), onclick: () => remove(note) }, icon("trash", 16))));
      return card;
    }));
  };

  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter" && e.ctrlKey) {
      e.preventDefault();
      add();
    }
  });

  const undo = (e: KeyboardEvent) => {
    if (!(e.ctrlKey || e.metaKey) || e.key.toLowerCase() !== "z" && e.key.toLowerCase() !== "я") return;
    if (document.activeElement instanceof HTMLTextAreaElement || document.activeElement instanceof HTMLInputElement) return;
    const last = trash.pop();
    if (!last) return;
    e.preventDefault();
    state.notes.splice(Math.min(last.index, state.notes.length), 0, last.note);
    save("notes");
    paint();
    toast(t("Заметка возвращена"));
  };
  addEventListener("keydown", undo);

  root.append(h("div", { class: "page narrow" },
    h("header", { class: "page-head" }, h("h1", null, t("Заметки")), counter, h("div", { class: "grow" }), search),
    h("div", { class: "card composer" }, input, h("div", { class: "row end" }, button("Сохранить", { kind: "primary", icon: "plus", onclick: add }))),
    list));
  paint();
  return () => removeEventListener("keydown", undo);
}
