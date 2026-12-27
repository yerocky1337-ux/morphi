import { toast } from "./dom";
import { t } from "./i18n";
import { emit, nora, save, state, type Track } from "./state";

/// Плеер на двух <audio>: пока один доигрывает, второй вступает — плавный переход как в Spotify.
/// Длина перехода — «Настройки» → «Музыка» (0 — без перехода).
const decks = [new Audio(), new Audio()];
let active = 0;
let fadeTimer = 0;
let crossfading = false;
let failures = 0;

let queue: string[] = [];   // порядок воспроизведения (перемешанный, если включено «Перемешать»)
let index = -1;
let listId = "library";

export const player = {
  get track(): Track | null {
    return index >= 0 ? state.music.tracks[queue[index]] ?? null : null;
  },
  get playing() {
    return !deck().paused;
  },
  get position() {
    return deck().currentTime || 0;
  },
  get duration() {
    const d = deck().duration;
    return isFinite(d) ? d : this.track?.duration ?? 0;
  },
  get listId() {
    return listId;
  },
};

function deck() {
  return decks[active];
}

export function listTracks(id: string): string[] {
  if (id === "library") return state.music.library;
  return state.music.playlists.find((p) => p.id === id)?.tracks ?? [];
}

function shuffled(ids: string[], first?: string): string[] {
  const rest = ids.filter((id) => id !== first);
  for (let i = rest.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [rest[i], rest[j]] = [rest[j], rest[i]];
  }
  return first ? [first, ...rest] : rest;
}

/// Играть трек из списка; без trackId — с начала (или со случайного при «Перемешать»).
export function playList(id: string, trackId?: string) {
  const ids = listTracks(id);
  if (!ids.length) return;
  listId = id;
  queue = state.music.shuffle ? shuffled(ids, trackId) : [...ids];
  index = trackId ? Math.max(0, queue.indexOf(trackId)) : 0;
  start(0.25);
}

function start(fade: number, position = 0, autoplay = true) {
  const track = player.track;
  if (!track) return;
  const old = deck();
  const fresh = decks[1 - active];
  active = 1 - active;
  fresh.src = track.url || nora.fileURL(track.path);
  fresh.currentTime = position;
  crossfading = false;
  if (!autoplay) {
    old.pause();
    fresh.volume = state.music.volume;
    updateSession();
    emit("player");
    return;
  }
  fresh.volume = 0;
  fresh.play().catch(() => {});
  ramp(old, fresh, fade);
  updateSession();
  emit("player");
}

/// Плавно увести старую деку в тишину, а новую — к нужной громкости.
function ramp(from: HTMLAudioElement, to: HTMLAudioElement, seconds: number) {
  clearInterval(fadeTimer);
  const target = state.music.volume;
  const startFrom = from.volume;
  if (seconds <= 0.05) {
    from.pause();
    to.volume = target;
    return;
  }
  const began = performance.now();
  fadeTimer = window.setInterval(() => {
    const k = Math.min(1, (performance.now() - began) / (seconds * 1000));
    // Равная мощность: сумма громкостей не проваливается в середине перехода.
    to.volume = target * Math.sin((k * Math.PI) / 2);
    from.volume = startFrom * Math.cos((k * Math.PI) / 2);
    if (k >= 1) {
      clearInterval(fadeTimer);
      from.pause();
      crossfading = false;
    }
  }, 40);
}

function step(direction: 1 | -1, auto: boolean): boolean {
  if (!queue.length) return false;
  if (auto && state.music.repeat === "one") {
    return true;
  }
  let next = index + direction;
  if (next >= queue.length) {
    if (state.music.repeat === "off" && auto) return false;
    next = 0;
  }
  if (next < 0) next = queue.length - 1;
  index = next;
  return true;
}

export function next(auto = false) {
  if (!step(1, auto)) {
    deck().pause();
    emit("player");
    return;
  }
  start(auto ? state.music.crossfade : 0.25);
}

export function prev() {
  // Как у всех плееров: после первых трёх секунд «назад» возвращает к началу трека.
  if (deck().currentTime > 3) {
    deck().currentTime = 0;
    return;
  }
  if (step(-1, false)) start(0.25);
}

export function toggle() {
  if (!player.track) {
    playList(listId === "library" || !listTracks(listId).length ? "library" : listId);
    return;
  }
  const d = deck();
  if (d.paused) {
    d.volume = state.music.volume;
    d.play().catch(() => {});
  } else {
    d.pause();
  }
  emit("player");
}

export function seek(seconds: number) {
  deck().currentTime = Math.max(0, Math.min(seconds, player.duration || 0));
  emit("player");
}

export function setVolume(volume: number) {
  state.music.volume = volume;
  if (!crossfading) deck().volume = volume;
  save("music");
  emit("player");
}

export function toggleShuffle() {
  state.music.shuffle = !state.music.shuffle;
  const current = queue[index];
  const ids = listTracks(listId);
  queue = state.music.shuffle ? shuffled(ids, current) : [...ids];
  index = current ? queue.indexOf(current) : -1;
  save("music");
  emit("player");
}

export function cycleRepeat() {
  const order = ["all", "one", "off"] as const;
  state.music.repeat = order[(order.indexOf(state.music.repeat) + 1) % order.length];
  save("music");
  emit("player");
}

/// Список поменялся (трек удалён, плейлист изменён) — очередь подстраивается, текущий трек играет дальше.
export function refreshQueue() {
  const current = queue[index];
  const ids = listTracks(listId);
  const known = new Set(ids);
  queue = state.music.shuffle ? queue.filter((id) => known.has(id)).concat(ids.filter((id) => !queue.includes(id))) : [...ids];
  index = current ? queue.indexOf(current) : -1;
  if (index < 0 && current) {
    deck().pause();
    emit("player");
  }
}

function updateSession() {
  const track = player.track;
  if (!("mediaSession" in navigator) || !track) return;
  // Windows показывает это в панели громкости и на экране блокировки, клавиши мультимедиа тоже работают.
  navigator.mediaSession.metadata = new MediaMetadata({ title: track.title, artist: track.artist, album: "Nora" });
}

function onTimeUpdate(this: HTMLAudioElement) {
  if (this !== deck()) return;
  const fade = state.music.crossfade;
  const left = this.duration - this.currentTime;
  // Последний трек без повтора доигрывает до конца: переходить не во что.
  const hasNext = state.music.repeat === "all" ? queue.length > 1 : state.music.repeat === "off" && index < queue.length - 1;
  if (!crossfading && hasNext && fade > 0 && isFinite(left) && left <= fade && this.duration > fade * 2) {
    crossfading = true;
    next(true);
  }
  emit("player");
}

let lastSaved = 0;
for (const d of decks) {
  d.preload = "auto";
  d.addEventListener("timeupdate", onTimeUpdate);
  d.addEventListener("play", () => emit("player"));
  d.addEventListener("pause", () => emit("player"));
  d.addEventListener("loadedmetadata", function (this: HTMLAudioElement) {
    if (this !== deck() || !player.track) return;
    failures = 0;
    if (player.track.duration !== this.duration) {
      player.track.duration = this.duration;
      save("music");
    }
  });
  d.addEventListener("ended", function (this: HTMLAudioElement) {
    if (this !== deck()) return;
    if (state.music.repeat === "one") {
      this.currentTime = 0;
      this.play().catch(() => {});
    } else {
      next(true);
    }
  });
  d.addEventListener("error", function (this: HTMLAudioElement) {
    if (this !== deck() || !this.src) return;
    failures += 1;
    toast(t("Не открылся файл: ") + (player.track?.title ?? ""));
    // Несколько битых файлов подряд — останавливаемся, а не перебираем весь список.
    if (failures < 5 && queue.length > 1) next(false);
    else emit("player");
  });
}

// Позиция запоминается раз в 5 секунд, чтобы после перезапуска продолжить с того же места.
setInterval(() => {
  if (!player.track || !player.playing || Date.now() - lastSaved < 5000) return;
  lastSaved = Date.now();
  state.music.last = { list: listId, track: player.track.id, position: player.position };
  save("music");
}, 1000);

export function restore() {
  const last = state.music.last;
  if (!last || !state.music.tracks[last.track]) return;
  const ids = listTracks(last.list);
  if (!ids.includes(last.track)) return;
  listId = last.list;
  queue = state.music.shuffle ? shuffled(ids, last.track) : [...ids];
  index = queue.indexOf(last.track);
  start(0, last.position, false);
}

if ("mediaSession" in navigator) {
  navigator.mediaSession.setActionHandler("play", toggle);
  navigator.mediaSession.setActionHandler("pause", toggle);
  navigator.mediaSession.setActionHandler("nexttrack", () => next());
  navigator.mediaSession.setActionHandler("previoustrack", prev);
  navigator.mediaSession.setActionHandler("seekto", (d) => d.seekTime !== undefined && seek(d.seekTime));
}
