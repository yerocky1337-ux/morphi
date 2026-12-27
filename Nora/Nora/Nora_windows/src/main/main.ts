import { app, BrowserWindow, dialog, ipcMain, Menu, nativeTheme, shell } from "electron";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { extname, join } from "node:path";
import { pathToFileURL } from "node:url";
import type { ChatRequest } from "../shared/ai";
import type { ChangelogFile, PickedFile } from "../shared/api";
import { cancelChat, chat } from "./ai";
import { KeyStore, Store } from "./store";

app.setName("Nora Desktop");
app.setAppUserModelId("ru.nora.desktop.windows");
// Служебно: NORA_USER_DATA=папка — проверочный запуск со своими данными, настройки человека не трогаются.
if (process.env.NORA_USER_DATA) app.setPath("userData", process.env.NORA_USER_DATA);

// Вторая копия не открывается — вместо неё поднимается уже запущенное окно.
if (!app.requestSingleInstanceLock()) app.quit();

let store: Store;
let keys: KeyStore;
let window: BrowserWindow | null = null;

const AUDIO = new Set([".mp3", ".m4a", ".aac", ".flac", ".wav", ".ogg", ".oga", ".opus", ".webm"]);

interface Bounds { x?: number; y?: number; width: number; height: number; maximized?: boolean }

function createWindow() {
  const saved = (store.all().window as Bounds | undefined) ?? { width: 1180, height: 760 };
  window = new BrowserWindow({
    ...saved,
    minWidth: 860,
    minHeight: 560,
    show: false,
    title: "Nora Desktop",
    backgroundColor: "#580003",
    // Своя полоса заголовка: на Windows справа остаются системные кнопки окна, на macOS — светофор слева.
    titleBarStyle: "hidden",
    titleBarOverlay: process.platform === "win32" ? { color: "#000000", symbolColor: "#ffffff", height: 36 } : undefined,
    trafficLightPosition: { x: 14, y: 12 },
    webPreferences: {
      preload: join(__dirname, "preload.js"),
      contextIsolation: true,
      sandbox: true,
      nodeIntegration: false,
      spellcheck: false,
    },
  });
  if (saved.maximized) window.maximize();
  window.once("ready-to-show", () => window?.show());
  window.loadFile(join(__dirname, "renderer", "index.html"));

  // Ссылки из окна открываются в браузере, а не внутри Норы.
  window.webContents.setWindowOpenHandler(({ url }) => {
    openExternal(url);
    return { action: "deny" };
  });
  // Уходить со своей страницы окну незачем (перезагрузка той же страницы разрешена).
  window.webContents.on("will-navigate", (event, url) => {
    if (url !== window?.webContents.getURL()) event.preventDefault();
  });

  const remember = () => {
    if (!window || window.isMinimized()) return;
    store.set("window", { ...window.getNormalBounds(), maximized: window.isMaximized() });
  };
  window.on("resize", remember);
  window.on("move", remember);
  window.on("closed", () => (window = null));
}

function openExternal(url: string) {
  if (/^https:\/\/[^\s]+$/.test(url)) shell.openExternal(url);
}

/// Файлы и папки → список аудиофайлов (папки обходятся вглубь, до 20 000 файлов).
function expand(paths: string[]): PickedFile[] {
  const out: PickedFile[] = [];
  const walk = (path: string, depth: number) => {
    if (out.length >= 20_000 || depth > 12) return;
    let info;
    try {
      info = statSync(path);
    } catch {
      return;
    }
    if (info.isDirectory()) {
      let names: string[] = [];
      try {
        names = readdirSync(path).sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
      } catch {
        return;
      }
      for (const name of names) if (!name.startsWith(".")) walk(join(path, name), depth + 1);
    } else if (AUDIO.has(extname(path).toLowerCase())) {
      out.push({ path, url: pathToFileURL(path).href });
    }
  };
  for (const path of paths) walk(path, 0);
  return out;
}

function changelog(): ChangelogFile[] {
  const folder = app.isPackaged ? join(process.resourcesPath, "changelog") : join(app.getAppPath(), "changelog");
  try {
    return readdirSync(folder)
      .map((name) => /^Nora\(v (.+)\)\.md$/.exec(name))
      .filter((m): m is RegExpExecArray => m !== null)
      .map((m) => ({ version: m[1], text: readFileSync(join(folder, m[0]), "utf8") }))
      .sort((a, b) => b.version.localeCompare(a.version, undefined, { numeric: true }));
  } catch {
    return [];
  }
}

function registerIPC() {
  ipcMain.on("app:version", (event) => (event.returnValue = app.getVersion()));
  ipcMain.handle("app:changelog", () => changelog());
  ipcMain.on("app:open", (_event, url: string) => openExternal(url));

  ipcMain.handle("store:all", () => store.all());
  ipcMain.on("store:set", (_event, key: string, value: unknown) => store.set(key, value));

  ipcMain.handle("keys:summary", () => keys.summary());
  ipcMain.handle("keys:set", (_event, id: string, key: string) => {
    keys.set(id, key);
    return keys.summary();
  });

  ipcMain.handle("ai:chat", (_event, request: ChatRequest) => chat(request, keys.get(request.provider.id)));
  ipcMain.on("ai:cancel", (_event, id: string) => cancelChat(id));

  const audioFilter = [{ name: "Музыка", extensions: [...AUDIO].map((e) => e.slice(1)) }];
  ipcMain.handle("music:pickFiles", async () => {
    const result = await dialog.showOpenDialog(window!, {
      title: "Добавить музыку", properties: ["openFile", "multiSelections"], filters: audioFilter });
    return result.canceled ? [] : expand(result.filePaths);
  });
  ipcMain.handle("music:pickFolder", async () => {
    const result = await dialog.showOpenDialog(window!, { title: "Папка с музыкой", properties: ["openDirectory"] });
    return result.canceled ? [] : expand(result.filePaths);
  });
  ipcMain.handle("music:expand", (_event, paths: string[]) => expand(paths.filter(Boolean)));
}

app.whenReady().then(() => {
  store = new Store();
  keys = new KeyStore();
  nativeTheme.themeSource = "dark";
  // Меню окна не нужно на Windows; на macOS оставляем стандартное (копировать, вставить, выход).
  if (process.platform !== "darwin") Menu.setApplicationMenu(null);
  registerIPC();
  createWindow();
});

app.on("second-instance", () => {
  if (!window) return;
  if (window.isMinimized()) window.restore();
  window.focus();
});

app.on("activate", () => {
  if (!window) createWindow();
});

app.on("window-all-closed", () => app.quit());
app.on("before-quit", () => store?.flush());
