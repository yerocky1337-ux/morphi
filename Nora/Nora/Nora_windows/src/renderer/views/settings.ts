import { presetById, presets } from "../../shared/ai";
import { button, h, icon, toast } from "../dom";
import { t } from "../i18n";
import { currentProvider, defaultColors, emit, keyTails, nora, save, setKey, state, type Colors } from "../state";

const reserved = new Set(["nora", "noradesktop", "admin", "administrator", "support", "help", "root", "system",
                          "official", "settings", "username"]);

/// Что не так с @username (правила как в Telegram и в Норе для Mac), или null.
export function usernameProblem(raw: string): string | null {
  const name = raw.trim().replace(/^@/, "").toLowerCase();
  if (!name) return null;
  if (name.length <= 2) return /^[a-z]+$/.test(name) ? null : "Короткое имя — только 1–2 латинские буквы";
  if (name.length < 5) return "Минимум 5 символов (или 1–2 буквы)";
  if (name.length > 32) return "Максимум 32 символа";
  if (!/^[a-z0-9_]+$/.test(name)) return "Только латиница, цифры и «_»";
  if (!/^[a-z]/.test(name)) return "Должно начинаться с буквы";
  if (name.endsWith("_") || name.includes("__")) return "Без «_» в конце и двух «_» подряд";
  if (reserved.has(name)) return "Это имя занято";
  return null;
}

const tabs = [
  { id: "profile", title: "Профиль" },
  { id: "language", title: "Язык" },
  { id: "ai", title: "ИИ" },
  { id: "music", title: "Музыка" },
  { id: "appearance", title: "Оформление" },
  { id: "help", title: "Помощь" },
];

const guide: [string, string][] = [
  ["Меню слева", "Разделы Норы. Сверху — ваш профиль: щелчок открывает эти настройки. Внизу — что сейчас играет."],
  ["Ассистент", "Разговор с Норой текстом. Модель ИИ выбирается рядом с кнопкой отправки, ключи — во вкладке «ИИ»."],
  ["Музыка", "Ваши файлы и плейлисты. Добавляйте файлы, папки или перетаскивайте их в окно. Правый щелчок по треку — в плейлист или убрать, по плейлисту — переименовать или удалить. Клавиши мультимедиа и панель громкости Windows управляют плеером."],
  ["Заметки", "Короткие записи с поиском. Щелчок по заметке — изменить, Ctrl+Z — вернуть удалённую."],
  ["Имя пользователя", "@username — ваше имя в Норе, как в Telegram: латиница, цифры и «_», от 5 символов или 1–2 буквы. Хранится на этом компьютере: общего сервера у Норы нет."],
  ["Где хранятся данные", "В папке %APPDATA%\\Nora Desktop. Ключи ИИ шифруются средствами Windows и не покидают компьютер — кроме запросов к выбранному сервису."],
];

/// Картинка → квадрат 256×256 в data URL: аватар хранится вместе с настройками и не зависит от исходного файла.
function avatarFromFile(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => {
      const size = 256;
      const canvas = document.createElement("canvas");
      canvas.width = canvas.height = size;
      const side = Math.min(img.width, img.height);
      canvas.getContext("2d")!.drawImage(img, (img.width - side) / 2, (img.height - side) / 2, side, side, 0, 0, size, size);
      URL.revokeObjectURL(img.src);
      resolve(canvas.toDataURL("image/jpeg", 0.9));
    };
    img.onerror = reject;
    img.src = URL.createObjectURL(file);
  });
}

export function avatar(size: number): HTMLElement {
  const { avatar: data, name, username } = state.profile;
  const letter = (name || username || "N").trim().replace(/^@/, "").charAt(0).toUpperCase() || "N";
  return h("div", { class: "avatar", style: { width: size + "px", height: size + "px", fontSize: size * 0.42 + "px" }, "aria-hidden": "true" },
    data ? h("img", { src: data, alt: "" }) : letter);
}

function field(label: string, control: HTMLElement, note?: HTMLElement | string) {
  return h("label", { class: "setting" }, h("span", { class: "setting-label" }, t(label)), control,
    note ? (typeof note === "string" ? h("span", { class: "dim small" }, t(note)) : note) : null);
}

function profileTab(): HTMLElement {
  const picker = h("input", { type: "file", accept: "image/*", class: "hidden" });
  const holder = h("div", { class: "avatar-holder" });
  const paintAvatar = () => holder.replaceChildren(avatar(96));
  picker.addEventListener("change", async () => {
    const file = picker.files?.[0];
    if (!file) return;
    try {
      state.profile.avatar = await avatarFromFile(file);
      save("profile");
      emit("profile");
      paintAvatar();
    } catch {
      toast(t("Не получилось открыть картинку"));
    }
  });
  paintAvatar();

  const name = h("input", { class: "field", value: state.profile.name, placeholder: t("Как вас зовут"), maxlength: "40" });
  name.addEventListener("input", () => {
    state.profile.name = name.value.trim();
    save("profile");
    emit("profile");
    paintAvatar();
  });

  const problem = h("span", { class: "small" });
  const username = h("input", { class: "field", value: state.profile.username ? "@" + state.profile.username : "", placeholder: "@username", maxlength: "33" });
  const check = () => {
    const issue = usernameProblem(username.value);
    problem.textContent = issue ? t(issue) : username.value.trim() ? t("Имя свободно") : t("Латиница, цифры и «_», от 5 символов");
    problem.className = "small " + (issue ? "bad" : "dim");
    return issue;
  };
  username.addEventListener("input", check);
  username.addEventListener("change", () => {
    if (check()) return;
    state.profile.username = username.value.trim().replace(/^@/, "").toLowerCase();
    username.value = state.profile.username ? "@" + state.profile.username : "";
    save("profile");
    emit("profile");
    toast(t("Имя пользователя сохранено"));
  });
  check();

  return h("div", null,
    h("div", { class: "row profile-row" }, holder,
      h("div", { class: "stack" },
        button("Выбрать фото…", { onclick: () => picker.click() }),
        button("Убрать фото", { onclick: () => { state.profile.avatar = ""; save("profile"); emit("profile"); paintAvatar(); } })),
      picker),
    field("Имя", name),
    field("Имя пользователя", username, problem));
}

function languageTab(): HTMLElement {
  const option = (value: "ru" | "en", label: string) =>
    h("label", { class: "radio" },
      h("input", { type: "radio", name: "lang", value, checked: state.lang === value,
        onchange: () => { state.lang = value; save("lang"); emit("lang"); } }), h("span", null, label));
  return h("div", null,
    h("p", { class: "dim" }, t("Язык интерфейса. Нора отвечает на том языке, на котором вы ей пишете.")),
    option("ru", "Русский"), option("en", "English"));
}

function aiTab(): HTMLElement {
  const list = h("div", { class: "stack" });
  const paintList = () => {
    list.replaceChildren(...state.providers.map((p, i) => {
      const preset = presetById(p.id);
      return h("div", { class: "card provider" + (i === state.provider ? " active" : "") },
        h("label", { class: "radio grow" },
          h("input", { type: "radio", name: "provider", checked: i === state.provider,
            onchange: () => { state.provider = i; save("provider"); emit("providers"); paintList(); } }),
          h("span", null, h("b", null, preset.title), " · ", p.model || "?",
            h("span", { class: "dim small block" }, p.baseURL))),
        state.providers.length > 1 && h("button", { class: "icon-btn", title: t("Убрать"), "aria-label": t("Убрать"), onclick: () => {
          state.providers.splice(i, 1);
          if (state.provider >= state.providers.length || state.provider === i) state.provider = 0;
          else if (state.provider > i) state.provider -= 1;
          save("providers");
          save("provider");
          emit("providers");
          paintList();
        } }, icon("trash", 16)));
    }));
  };
  paintList();

  // Добавить модель: сервис → адрес и модель подставляются, их можно поправить.
  const service = h("select", { class: "field" }, ...presets.map((p) => h("option", { value: p.id }, p.title)));
  const url = h("input", { class: "field", value: presets[0].url });
  const modelList = h("datalist", { id: "model-options" });
  const model = h("input", { class: "field", value: presets[0].model, list: "model-options" });
  const fillPreset = () => {
    const preset = presetById(service.value);
    url.value = preset.url;
    model.value = preset.model;
    modelList.replaceChildren(...(preset.models ?? [preset.model]).filter(Boolean).map((m) => h("option", { value: m })));
  };
  service.addEventListener("change", fillPreset);
  fillPreset();
  const add = () => {
    if (!model.value.trim() || !/^https?:\/\/.+/.test(url.value.trim())) {
      toast(t("Укажите модель и адрес (https://…)"));
      return;
    }
    state.providers.push({ id: service.value, baseURL: url.value.trim(), model: model.value.trim() });
    state.provider = state.providers.length - 1;
    save("providers");
    save("provider");
    emit("providers");
    paintList();
    paintKeys();
    toast(t("Модель добавлена и выбрана"));
  };

  // Ключи: по одному на сервис. Показываем только хвост сохранённого ключа.
  const keys = h("div", { class: "stack" });
  const paintKeys = () => {
    const ids = new Set([currentProvider().id, ...state.providers.map((p) => p.id)]);
    keys.replaceChildren(...presets.filter((p) => (ids.has(p.id) || p.id === "claude" || keyTails[p.id]) && (p.needsKey || p.id === "custom")).map((preset) => {
      const input = h("input", { class: "field", type: "password", placeholder: keyTails[preset.id] ? t("сохранён ") + keyTails[preset.id] : preset.keyHint,
                                 autocomplete: "off", spellcheck: "false", "aria-label": t("Ключ ") + preset.title });
      return h("div", { class: "card key-row" },
        h("div", { class: "row" }, h("b", null, preset.title), h("div", { class: "grow" }),
          preset.keysPage && h("button", { class: "link", onclick: () => nora.openExternal(preset.keysPage) }, icon("link", 14), t("Где взять ключ"))),
        h("div", { class: "row" }, input,
          button("Сохранить", { kind: "primary", onclick: async () => {
            if (!input.value.trim()) return;
            await setKey(preset.id, input.value);
            toast(t("Ключ сохранён"));
            paintKeys();
          } }),
          keyTails[preset.id] && button("Удалить", { onclick: async () => { await setKey(preset.id, ""); paintKeys(); } })));
    }));
  };
  paintKeys();

  return h("div", null,
    h("h3", null, t("Модели")), list,
    h("h3", null, t("Добавить модель")),
    h("div", { class: "card stack" },
      field("Сервис", service), field("Адрес API", url), field("Модель", model), modelList,
      h("div", { class: "row end" }, button("Добавить", { kind: "primary", icon: "plus", onclick: add }))),
    h("h3", null, t("Ключи")),
    h("p", { class: "dim small" }, t("Ключи хранятся на этом компьютере в зашифрованном виде и уходят только выбранному сервису.")),
    keys);
}

function musicTab(): HTMLElement {
  const value = h("b", null, "");
  const slider = h("input", { type: "range", min: "0", max: "12", step: "1", value: String(state.music.crossfade), class: "grow", "aria-label": t("Длина перехода") });
  const paint = () => (value.textContent = state.music.crossfade ? state.music.crossfade + " " + t("с") : t("выключен"));
  slider.addEventListener("input", () => {
    state.music.crossfade = +slider.value;
    save("music");
    paint();
  });
  paint();
  return h("div", null,
    h("h3", null, t("Переходы между треками")),
    h("p", { class: "dim" }, t("Конец трека плавно затихает, а следующий вступает поверх — как в Spotify. 0 — без перехода.")),
    h("div", { class: "row" }, slider, value));
}

function appearanceTab(): HTMLElement {
  const rows: [keyof Colors, string][] = [["bg", "Фон"], ["sidebar", "Меню"], ["mine", "Ваши сообщения"], ["nora", "Сообщения Норы"]];
  const inputs = rows.map(([key, label]) => {
    const input = h("input", { type: "color", value: state.colors[key], "aria-label": t(label) });
    input.addEventListener("input", () => {
      state.colors[key] = input.value;
      save("colors");
      emit("colors");
    });
    return { key, input, row: field(label, input) };
  });
  return h("div", null,
    h("p", { class: "dim" }, t("Цвета ровные, без переливов. Текст сам становится светлым или тёмным под цвет.")),
    h("div", { class: "color-grid" }, ...inputs.map((x) => x.row)),
    h("div", { class: "row" }, button("Вернуть цвета по умолчанию", { onclick: () => {
      state.colors = { ...defaultColors };
      for (const x of inputs) x.input.value = state.colors[x.key];
      save("colors");
      emit("colors");
    } })));
}

function helpTab(): HTMLElement {
  return h("div", null,
    h("h3", null, t("Как устроена Нора")),
    ...guide.map(([title, text]) => h("div", { class: "guide" }, h("b", null, t(title)), h("p", { class: "dim" }, t(text)))),
    h("h3", null, t("Поддержка")),
    h("p", { class: "dim" }, t("Нашли ошибку или есть идея — напишите в Telegram:")),
    h("div", { class: "row wrap" }, ...["ye_rocky", "NekitCeny"].map((contact) =>
      h("button", { class: "btn", onclick: () => nora.openExternal("https://t.me/" + contact) },
        icon("telegram"), h("span", null, "@" + contact + " — Telegram")))),
    h("p", { class: "dim small version" }, "Nora Desktop " + nora.version + " · Windows · © 2026 P1dorastka, ye_rocky"));
}

let currentTab = "profile";

export function renderSettings(root: HTMLElement, tab?: string): () => void {
  if (tab && tabs.some((x) => x.id === tab)) currentTab = tab;
  const body = h("div", { class: "settings-body" });
  const bar = h("div", { class: "tabs", role: "tablist" });
  const paint = () => {
    bar.replaceChildren(...tabs.map((x) => h("button", { class: "tab" + (x.id === currentTab ? " active" : ""), role: "tab",
      "aria-selected": String(x.id === currentTab), onclick: () => { currentTab = x.id; paint(); } }, t(x.title))));
    const build = { profile: profileTab, language: languageTab, ai: aiTab, music: musicTab, appearance: appearanceTab, help: helpTab }[currentTab]!;
    body.replaceChildren(build());
  };
  root.append(h("div", { class: "page narrow" }, h("header", { class: "page-head" }, h("h1", null, t("Настройки"))), bar, body));
  paint();
  return () => {};
}
