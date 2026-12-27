import { presetById } from "../../shared/ai";
import { button, h, icon, uid } from "../dom";
import { t } from "../i18n";
import { currentProvider, emit, keyTails, nora, on, save, state } from "../state";

let pending: string | null = null;
/// Перерисовка открытого раздела: ответ может прийти, когда раздел уже открыт заново.
let refresh: (() => void) | null = null;

function systemPrompt(): string {
  const name = state.profile.name ? ` Пользователя зовут ${state.profile.name}.` : "";
  return "Ты — Нора, дружелюбный ассистент в приложении Nora Desktop для Windows. "
    + "Отвечай на языке пользователя, по делу и без лишней воды. Форматирование — простой текст, "
    + "можно **жирный**, `код` и списки с «- »." + name;
}

/// Ответ модели → безопасный HTML: только **жирный**, `код`, блоки ``` и переносы строк.
function formatText(text: string): DocumentFragment {
  const fragment = document.createDocumentFragment();
  const parts = text.split(/```(?:[\w-]*\n)?([\s\S]*?)```/g);
  parts.forEach((part, i) => {
    if (i % 2 === 1) {
      fragment.append(h("pre", null, h("code", null, part.replace(/\n$/, ""))));
      return;
    }
    const tokens = part.split(/(\*\*[^*]+\*\*|`[^`\n]+`)/g);
    for (const token of tokens) {
      if (token.startsWith("**") && token.endsWith("**") && token.length > 4) fragment.append(h("strong", null, token.slice(2, -2)));
      else if (token.startsWith("`") && token.endsWith("`") && token.length > 2) fragment.append(h("code", null, token.slice(1, -1)));
      else fragment.append(token);
    }
  });
  return fragment;
}

export function renderAssistant(root: HTMLElement, go: (view: string, tab?: string) => void): () => void {
  const log = h("div", { class: "chat-log", role: "log", "aria-live": "polite" });
  const input = h("textarea", { class: "chat-input", rows: "1", placeholder: t("Спросите Нору… (Enter — отправить, Shift+Enter — новая строка)"), "aria-label": t("Сообщение") });
  const model = h("select", { class: "model-select", "aria-label": t("Модель ИИ") });
  const sendBtn = h("button", { class: "send-btn" });
  const banner = h("div", { class: "banner hidden" });

  const fillModels = () => {
    model.replaceChildren(...state.providers.map((p, i) =>
      h("option", { value: String(i), selected: i === state.provider }, presetById(p.id).title.replace(/ \(.*\)$/, "") + " · " + (p.model || "?"))));
  };

  const updateBanner = () => {
    const preset = presetById(currentProvider().id);
    const missing = preset.needsKey && !keyTails[preset.id];
    banner.classList.toggle("hidden", !missing);
    banner.replaceChildren(
      h("span", null, t("Чтобы Нора отвечала, нужен ключ для ") + preset.title + "."),
      button("Добавить ключ", { kind: "primary small", onclick: () => go("settings", "ai") }));
  };

  const scrollDown = () => requestAnimationFrame(() => (log.scrollTop = log.scrollHeight));

  const paint = () => {
    if (!state.chat.length && !pending) {
      const name = state.profile.name ? ", " + state.profile.name : "";
      log.replaceChildren(h("div", { class: "chat-empty" },
        h("div", { class: "nora-mark", "aria-hidden": "true" }, "N"),
        h("h2", null, t("Привет") + name + "!"),
        h("p", { class: "dim" }, t("Я Нора. Спросите что угодно — отвечу через выбранную модель ИИ.")),
        h("div", { class: "row wrap center" }, ...["Составь план дня", "Объясни простыми словами, что такое DNS", "Придумай название для плейлиста"]
          .map((s) => h("button", { class: "chip", onclick: () => { input.value = t(s); send(); } }, t(s))))));
      return;
    }
    log.replaceChildren(...state.chat.map((m) =>
      h("div", { class: "msg " + (m.role === "user" ? "mine" : "nora") + (m.error ? " error" : "") },
        h("div", { class: "bubble" }, formatText(m.content)))));
    if (pending) log.append(h("div", { class: "msg nora" }, h("div", { class: "bubble typing", "aria-label": t("Нора печатает") }, h("i"), h("i"), h("i"))));
    scrollDown();
  };

  const updateSend = () => {
    sendBtn.replaceChildren(icon(pending ? "stop" : "send", 18));
    sendBtn.title = t(pending ? "Остановить" : "Отправить");
    sendBtn.setAttribute("aria-label", sendBtn.title);
  };

  const send = async () => {
    if (pending) {
      nora.chatCancel(pending);
      return;
    }
    const text = input.value.trim();
    if (!text) return;
    input.value = "";
    autosize();
    state.chat.push({ role: "user", content: text, time: Date.now() });
    save("chat");
    pending = uid();
    paint();
    updateSend();
    // В модель уходят последние 30 реплик без ошибок — длинная история не раздувает запрос.
    const history = state.chat.filter((m) => !m.error).slice(-30).map((m) => ({ role: m.role, content: m.content }));
    const result = await nora.chat({ id: pending, provider: currentProvider(), system: systemPrompt(), messages: history });
    pending = null;
    if (result.error !== undefined) state.chat.push({ role: "assistant", content: result.error, time: Date.now(), error: true });
    else state.chat.push({ role: "assistant", content: result.text, time: Date.now() });
    save("chat");
    refresh?.();
  };

  const autosize = () => {
    input.style.height = "auto";
    input.style.height = Math.min(input.scrollHeight, 180) + "px";
  };
  input.addEventListener("input", autosize);
  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
      e.preventDefault();
      send();
    }
  });
  sendBtn.addEventListener("click", send);
  model.addEventListener("change", () => {
    state.provider = +model.value;
    save("provider");
    emit("providers");
  });

  const clear = () => {
    state.chat = [];
    save("chat");
    paint();
  };

  root.append(h("div", { class: "assistant" },
    h("header", { class: "page-head" }, h("h1", null, t("Ассистент")), h("div", { class: "grow" }),
      button("Очистить разговор", { icon: "trash", onclick: clear })),
    banner, log,
    h("div", { class: "composer-bar" }, input, h("div", { class: "row" }, model, sendBtn))));

  fillModels();
  updateBanner();
  updateSend();
  paint();
  input.focus();
  refresh = () => { paint(); updateSend(); };
  const offProviders = on("providers", () => { fillModels(); updateBanner(); });
  const offKeys = on("keys", updateBanner);
  const offProfile = on("profile", paint);
  return () => { offProviders(); offKeys(); offProfile(); refresh = null; };
}
