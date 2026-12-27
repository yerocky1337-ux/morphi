import type { ChatRequest, ChatResult } from "./ai";

export interface PickedFile {
  path: string;
  url: string;
}

export interface ChangelogFile {
  version: string;
  text: string;
}

/// Всё, что окно может попросить у основного процесса (см. preload.ts).
export interface NoraAPI {
  platform: string;
  version: string;
  storeAll(): Promise<Record<string, unknown>>;
  storeSet(key: string, value: unknown): void;
  keysSummary(): Promise<Record<string, string>>;
  keySet(id: string, key: string): Promise<Record<string, string>>;
  chat(request: ChatRequest): Promise<ChatResult>;
  chatCancel(id: string): void;
  pickAudioFiles(): Promise<PickedFile[]>;
  pickAudioFolder(): Promise<PickedFile[]>;
  filesFromDrop(files: File[]): Promise<PickedFile[]>;
  fileURL(path: string): string;
  changelog(): Promise<ChangelogFile[]>;
  openExternal(url: string): void;
}
