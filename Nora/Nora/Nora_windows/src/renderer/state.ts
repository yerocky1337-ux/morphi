import type { Provider } from "../shared/ai";
import { presets } from "../shared/ai";
import type { NoraAPI } from "../shared/api";

declare global {
  interface Window { nora: NoraAPI }
}
export const nora = window.nora;

export interface Profile { name: string; username: string; avatar: string }
export interface Colors { bg: string; sidebar: string; mine: string; nora: string }
export interface Message { role: "user" | "assistant"; content: string; time: number; error?: boolean }
export interface Note { id: string; text: string; created: number; updated: number }
export interface Track { id: string; path: string; url: string; title: string; artist: string; duration?: number }
export interface Playlist { id: string; name: string; tracks: string[] }
export type Repeat = "off" | "all" | "one";
export interface MusicState {
  tracks: Record<string, Track>;
  library: string[];
  playlists: Playlist[];
  crossfade: number;
  volume: number;
  shuffle: boolean;
  repeat: Repeat;
  /// Что играло при закрытии: список ("library" или id плейлиста), трек и позиция.
  last: { list: string; track: string; position: number } | null;
}

/// Цвета по умолчанию — как у Норы на Mac у автора: тёмно-красный фон, чёрное меню.
export const defaultColors: Colors = { bg: "#580003", sidebar: "#000000", mine: "#f2f2f2", nora: "#861a23" };

export interface State {
  profile: Profile;
  lang: "ru" | "en";
  colors: Colors;
  providers: Provider[];
  provider: number;
  chat: Message[];
  notes: Note[];
  music: MusicState;
  seenVersion: string;
}

const defaults = (): State => ({
  profile: { name: "", username: "", avatar: "" },
  lang: "ru",
  colors: { ...defaultColors },
  providers: [{ id: "claude", baseURL: presets[0].url, model: presets[0].model }],
  provider: 0,
  chat: [],
  notes: [],
  music: { tracks: {}, library: [], playlists: [], crossfade: 6, volume: 0.8, shuffle: false, repeat: "all", last: null },
  seenVersion: "",
});

export let state: State = defaults();

export async function loadState() {
  const stored = (await nora.storeAll()) as Partial<State>;
  const base = defaults();
  state = { ...base, ...stored } as State;
  state.profile = { ...base.profile, ...stored.profile };
  state.colors = { ...base.colors, ...stored.colors };
  state.music = { ...base.music, ...stored.music };
  if (!state.providers?.length) state.providers = base.providers;
  if (state.provider >= state.providers.length) state.provider = 0;
}

/// Сохранить раздел состояния (основной процесс сам откладывает запись на диск).
export function save<K extends keyof State>(key: K) {
  nora.storeSet(key, state[key]);
}

// Подписки: разделы перерисовываются, когда меняется то, что они показывают.
type Topic = "profile" | "lang" | "colors" | "providers" | "keys" | "player" | "library";
const listeners = new Map<Topic, Set<() => void>>();

export function on(topic: Topic, fn: () => void): () => void {
  if (!listeners.has(topic)) listeners.set(topic, new Set());
  listeners.get(topic)!.add(fn);
  return () => listeners.get(topic)!.delete(fn);
}

export function emit(topic: Topic) {
  listeners.get(topic)?.forEach((fn) => fn());
}

export function currentProvider(): Provider {
  return state.providers[state.provider] ?? state.providers[0];
}

/// Хвосты сохранённых ключей (id сервиса → «…abcd»). Сами ключи живут в основном процессе.
export let keyTails: Record<string, string> = {};
export async function loadKeys() {
  keyTails = await nora.keysSummary();
}
export async function setKey(id: string, key: string) {
  keyTails = await nora.keySet(id, key);
  emit("keys");
}
