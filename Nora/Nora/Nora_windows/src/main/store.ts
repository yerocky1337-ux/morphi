import { app, safeStorage } from "electron";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";

/// Данные Норы — один JSON в папке приложения (%APPDATA%\Nora Desktop на Windows).
/// Пишется через временный файл: при сбое посреди записи старые данные остаются целыми.
function readJSON<T>(file: string, fallback: T): T {
  try {
    return JSON.parse(readFileSync(file, "utf8")) as T;
  } catch {
    return fallback;
  }
}

function writeJSON(file: string, value: unknown) {
  mkdirSync(app.getPath("userData"), { recursive: true });
  const temp = file + ".tmp";
  writeFileSync(temp, JSON.stringify(value, null, 1), "utf8");
  renameSync(temp, file);
}

export class Store {
  private file = join(app.getPath("userData"), "nora.json");
  private data: Record<string, unknown> = readJSON(this.file, {});
  private timer: NodeJS.Timeout | null = null;

  all() {
    return this.data;
  }

  set(key: string, value: unknown) {
    this.data[key] = value;
    // Частые изменения (громкость, позиция трека) не пишут диск на каждое движение.
    if (this.timer) clearTimeout(this.timer);
    this.timer = setTimeout(() => this.flush(), 400);
  }

  flush() {
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
    writeJSON(this.file, this.data);
  }
}

/// Ключи ИИ шифруются средствами системы (на Windows — DPAPI, на macOS — Связка ключей)
/// и в окно не попадают: окну известно только, есть ли ключ и его последние 4 знака.
export class KeyStore {
  private file = join(app.getPath("userData"), "keys.json");
  private data: Record<string, string> = existsSync(this.file) ? readJSON(this.file, {}) : {};

  get(id: string): string | null {
    const stored = this.data[id];
    if (!stored) return null;
    try {
      if (stored.startsWith("enc:")) return safeStorage.decryptString(Buffer.from(stored.slice(4), "base64"));
      return Buffer.from(stored.slice(6), "base64").toString("utf8");
    } catch {
      return null;
    }
  }

  set(id: string, key: string) {
    const clean = key.trim();
    if (!clean) return this.remove(id);
    this.data[id] = safeStorage.isEncryptionAvailable()
      ? "enc:" + safeStorage.encryptString(clean).toString("base64")
      : "plain:" + Buffer.from(clean, "utf8").toString("base64");
    writeJSON(this.file, this.data);
  }

  remove(id: string) {
    delete this.data[id];
    writeJSON(this.file, this.data);
  }

  /// id → хвост ключа (…abcd) для подписи в настройках.
  summary(): Record<string, string> {
    const out: Record<string, string> = {};
    for (const id of Object.keys(this.data)) {
      const key = this.get(id);
      if (key) out[id] = "…" + key.slice(-4);
    }
    return out;
  }
}
