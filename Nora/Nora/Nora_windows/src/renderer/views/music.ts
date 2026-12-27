import type { PickedFile } from "../../shared/api";
import { button, formatTime, h, icon, popupMenu, prompt, toast, uid } from "../dom";
import { t } from "../i18n";
import { cycleRepeat, listTracks, next, player, playList, prev, refreshQueue, seek, setVolume, toggle, toggleShuffle } from "../player";
import { emit, nora, on, save, state, type Track } from "../state";

const ROW = 46;
let selected = "library";
let query = "";

/// «01. Исполнитель - Название.mp3» → исполнитель и название.
export function parseName(path: string): { title: string; artist: string } {
  const file = path.split(/[\\/]/).pop() ?? path;
  const base = file.replace(/\.[^.]+$/, "").replace(/^\d{1,3}[\s._-]+(?=\S)/, "").trim();
  const dash = base.indexOf(" - ");
  if (dash > 0) return { artist: base.slice(0, dash).trim(), title: base.slice(dash + 3).trim() };
  return { artist: "", title: base };
}

/// Добавить файлы в библиотеку (и в открытый плейлист). Повторы по пути не добавляются.
function addFiles(files: PickedFile[]) {
  if (!files.length) return;
  const byPath = new Map(Object.values(state.music.tracks).map((tr) => [tr.path, tr.id]));
  const ids: string[] = [];
  for (const file of files) {
    let id = byPath.get(file.path);
    if (!id) {
      id = uid();
      state.music.tracks[id] = { id, path: file.path, url: file.url, ...parseName(file.path) };
      state.music.library.push(id);
      byPath.set(file.path, id);
    }
    ids.push(id);
  }
  const playlist = state.music.playlists.find((p) => p.id === selected);
  if (playlist) {
    const have = new Set(playlist.tracks);
    playlist.tracks.push(...ids.filter((id) => !have.has(id)));
  }
  save("music");
  refreshQueue();
  emit("library");
  toast(t("Добавлено треков: ") + ids.length);
}

function removeFromList(trackId: string) {
  const playlist = state.music.playlists.find((p) => p.id === selected);
  if (playlist) {
    playlist.tracks = playlist.tracks.filter((id) => id !== trackId);
  } else {
    // Из библиотеки — значит отовсюду. Сам файл на диске не трогаем.
    state.music.library = state.music.library.filter((id) => id !== trackId);
    for (const p of state.music.playlists) p.tracks = p.tracks.filter((id) => id !== trackId);
    delete state.music.tracks[trackId];
  }
  save("music");
  refreshQueue();
  emit("library");
}

function trackMenu(e: MouseEvent, track: Track) {
  e.preventDefault();
  const items = state.music.playlists.filter((p) => p.id !== selected).map((p) => ({
    label: t("В плейлист «") + p.name + "»",
    onclick: () => {
      if (!p.tracks.includes(track.id)) p.tracks.push(track.id);
      save("music");
      toast(t("Добавлено в «") + p.name + "»");
    },
  }));
  items.push({ label: t("Новый плейлист с этим треком"), onclick: () => newPlaylist([track.id]) });
  items.push({ label: selected === "library" ? t("Убрать из библиотеки") : t("Убрать из плейлиста"),
               onclick: () => removeFromList(track.id), danger: true } as any);
  popupMenu(e.clientX, e.clientY, items);
}

function newPlaylist(tracks: string[] = []) {
  prompt(t("Название плейлиста"), t("Новый плейлист"), (name) => {
    const playlist = { id: uid(), name, tracks };
    state.music.playlists.push(playlist);
    selected = playlist.id;
    save("music");
    emit("library");
  });
}

function playlistMenu(e: MouseEvent, id: string) {
  e.preventDefault();
  const playlist = state.music.playlists.find((p) => p.id === id);
  if (!playlist) return;
  popupMenu(e.clientX, e.clientY, [
    { label: t("Переименовать"), onclick: () => prompt(t("Название плейлиста"), playlist.name, (name) => {
      playlist.name = name;
      save("music");
      emit("library");
    }) },
    { label: t("Удалить плейлист"), danger: true, onclick: () => {
      state.music.playlists = state.music.playlists.filter((p) => p.id !== id);
      if (selected === id) selected = "library";
      save("music");
      refreshQueue();
      emit("library");
    } },
  ]);
}

export function renderMusic(root: HTMLElement): () => void {
  const lists = h("nav", { class: "music-lists", "aria-label": t("Плейлисты") });
  const header = h("div", { class: "music-header" });
  const viewport = h("div", { class: "track-viewport", tabindex: "0" });
  const spacer = h("div", { class: "track-spacer" });
  viewport.append(spacer);
  const bar = h("div", { class: "player-bar" });

  root.append(h("div", { class: "music" }, lists, h("section", { class: "music-main" }, header, viewport)), bar);

  let visible: string[] = [];

  const renderLists = () => {
    lists.replaceChildren(
      h("div", { class: "list-title" }, t("Музыка")),
      listButton("library", t("Вся музыка"), state.music.library.length),
      h("div", { class: "list-title" }, t("Плейлисты")),
      ...state.music.playlists.map((p) => listButton(p.id, p.name, p.tracks.length)),
      h("button", { class: "list-item add", onclick: () => newPlaylist() }, icon("plus", 16), h("span", null, t("Новый плейлист"))));
  };

  const listButton = (id: string, name: string, count: number) =>
    h("button", { class: "list-item" + (id === selected ? " active" : ""), "aria-current": id === selected ? "true" : undefined,
      onclick: () => { selected = id; query = ""; renderAll(); },
      oncontextmenu: (e: MouseEvent) => playlistMenu(e, id) },
      h("span", { class: "list-name" }, name), h("span", { class: "list-count" }, String(count)));

  const renderHeader = () => {
    const name = selected === "library" ? t("Вся музыка") : state.music.playlists.find((p) => p.id === selected)?.name ?? "";
    const search = h("input", { class: "field search", placeholder: t("Поиск по трекам"), value: query, "aria-label": t("Поиск по трекам"),
      oninput: (e: Event) => { query = (e.target as HTMLInputElement).value; filter(); } });
    header.replaceChildren(
      h("div", { class: "row" },
        h("h2", { class: "music-title" }, name),
        h("span", { class: "dim" }, t("треков: ") + listTracks(selected).length)),
      h("div", { class: "row wrap" },
        button("Играть", { icon: "play", kind: "primary", onclick: () => playList(selected) }),
        button("Добавить файлы", { icon: "plus", onclick: async () => addFiles(await nora.pickAudioFiles()) }),
        button("Добавить папку", { icon: "folder", onclick: async () => addFiles(await nora.pickAudioFolder()) }),
        h("div", { class: "grow" }), search));
  };

  const filter = () => {
    const q = query.trim().toLowerCase();
    const ids = listTracks(selected);
    visible = q ? ids.filter((id) => {
      const tr = state.music.tracks[id];
      return tr && (tr.title + " " + tr.artist).toLowerCase().includes(q);
    }) : ids;
    spacer.style.height = visible.length * ROW + "px";
    paint();
  };

  // Виртуальный список: в DOM только видимые строки — плейлист на тысячи треков не тормозит.
  const paint = () => {
    if (!visible.length) {
      spacer.replaceChildren(h("div", { class: "empty" },
        h("p", null, query ? t("Ничего не нашлось") : t("Здесь пока пусто")),
        !query && h("p", { class: "dim" }, t("Добавьте файлы или папку кнопками выше — или перетащите их в это окно."))));
      spacer.style.height = "auto";
      return;
    }
    const first = Math.max(0, Math.floor(viewport.scrollTop / ROW) - 6);
    const last = Math.min(visible.length, first + Math.ceil(viewport.clientHeight / ROW) + 12);
    const current = player.track?.id;
    const rows: HTMLElement[] = [];
    for (let i = first; i < last; i++) {
      const track = state.music.tracks[visible[i]];
      if (!track) continue;
      const playingHere = track.id === current;
      rows.push(h("div", { class: "track" + (playingHere ? " current" : ""), style: { top: i * ROW + "px" }, role: "button", tabindex: "-1",
        ondblclick: () => playList(selected, track.id), oncontextmenu: (e: MouseEvent) => trackMenu(e, track) },
        h("span", { class: "track-num" }, playingHere && player.playing ? icon("volume", 15) : String(i + 1)),
        h("button", { class: "track-play", title: t("Играть"), "aria-label": t("Играть"), onclick: () => playList(selected, track.id) }, icon("play", 14)),
        h("span", { class: "track-text" }, h("span", { class: "track-title" }, track.title), h("span", { class: "track-artist" }, track.artist)),
        h("span", { class: "track-time" }, track.duration ? formatTime(track.duration) : ""),
        h("button", { class: "icon-btn", title: t("Ещё"), "aria-label": t("Ещё"), onclick: (e: MouseEvent) => trackMenu(e, track) }, icon("more", 16))));
    }
    spacer.replaceChildren(...rows);
  };

  let painting = false;
  viewport.addEventListener("scroll", () => {
    if (painting) return;
    painting = true;
    requestAnimationFrame(() => { painting = false; paint(); });
  });

  // Нижняя панель плеера: создаётся один раз, дальше обновляются только значения.
  const title = h("div", { class: "now-title" });
  const artist = h("div", { class: "now-artist" });
  const playBtn = h("button", { class: "round-btn", onclick: toggle });
  const shuffleBtn = h("button", { class: "icon-btn", onclick: toggleShuffle }, icon("shuffle", 17));
  const repeatBtn = h("button", { class: "icon-btn repeat", onclick: cycleRepeat }, icon("repeat", 17), h("span", { class: "badge" }, "1"));
  const seekBar = h("input", { type: "range", class: "seek", min: "0", max: "1000", value: "0", "aria-label": t("Позиция") });
  const elapsed = h("span", { class: "time" });
  const total = h("span", { class: "time" });
  const volume = h("input", { type: "range", class: "volume", min: "0", max: "100", value: String(Math.round(state.music.volume * 100)), "aria-label": t("Громкость") });
  let dragging = false;
  seekBar.addEventListener("input", () => { dragging = true; elapsed.textContent = formatTime((+seekBar.value / 1000) * player.duration); });
  seekBar.addEventListener("change", () => { dragging = false; seek((+seekBar.value / 1000) * player.duration); });
  volume.addEventListener("input", () => setVolume(+volume.value / 100));
  bar.append(
    h("div", { class: "now" }, title, artist),
    h("div", { class: "controls" },
      h("div", { class: "row center" }, shuffleBtn,
        h("button", { class: "icon-btn", title: t("Назад"), "aria-label": t("Назад"), onclick: prev }, icon("prev", 18)), playBtn,
        h("button", { class: "icon-btn", title: t("Дальше"), "aria-label": t("Дальше"), onclick: () => next() }, icon("next", 18)), repeatBtn),
      h("div", { class: "row center seek-row" }, elapsed, seekBar, total)),
    h("div", { class: "row end vol" }, icon("volume", 17), volume));

  let lastTrack: string | undefined;
  let lastPlaying = false;
  const updateBar = () => {
    const track = player.track;
    title.textContent = track?.title ?? t("Ничего не играет");
    artist.textContent = track ? track.artist : t("Двойной щелчок по треку — играть");
    playBtn.replaceChildren(icon(player.playing ? "pause" : "play", 20));
    playBtn.title = t(player.playing ? "Пауза" : "Играть");
    playBtn.setAttribute("aria-label", playBtn.title);
    shuffleBtn.classList.toggle("on", state.music.shuffle);
    shuffleBtn.title = t("Перемешать");
    repeatBtn.classList.toggle("on", state.music.repeat !== "off");
    repeatBtn.classList.toggle("one", state.music.repeat === "one");
    repeatBtn.title = t(state.music.repeat === "one" ? "Повтор: один трек" : state.music.repeat === "all" ? "Повтор: весь список" : "Повтор выключен");
    const duration = player.duration;
    if (!dragging) {
      seekBar.value = String(duration ? Math.round((player.position / duration) * 1000) : 0);
      elapsed.textContent = formatTime(player.position);
    }
    total.textContent = formatTime(duration);
    // Список перерисовываем только когда сменился трек или пауза, не на каждый тик времени.
    if (track?.id !== lastTrack || player.playing !== lastPlaying) {
      lastTrack = track?.id;
      lastPlaying = player.playing;
      paint();
    }
  };

  const renderAll = () => {
    renderLists();
    renderHeader();
    filter();
    updateBar();
  };

  // Файлы и папки можно перетащить прямо в раздел.
  const onDrop = async (e: DragEvent) => {
    e.preventDefault();
    root.classList.remove("dropping");
    const files = [...(e.dataTransfer?.files ?? [])];
    if (files.length) addFiles(await nora.filesFromDrop(files));
  };
  root.addEventListener("dragover", (e) => { e.preventDefault(); root.classList.add("dropping"); });
  root.addEventListener("dragleave", (e) => { if (e.target === root) root.classList.remove("dropping"); });
  root.addEventListener("drop", onDrop);

  const resize = new ResizeObserver(() => paint());
  resize.observe(viewport);
  if (!state.music.playlists.some((p) => p.id === selected)) selected = "library";
  renderAll();
  const offPlayer = on("player", updateBar);
  const offLibrary = on("library", renderAll);
  return () => { offPlayer(); offLibrary(); resize.disconnect(); };
}
