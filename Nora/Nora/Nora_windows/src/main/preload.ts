import { contextBridge, ipcRenderer, webUtils } from "electron";
import type { NoraAPI } from "../shared/api";

// preload работает в песочнице: здесь нет node:path/url, поэтому file:// собираем вручную.
function fileURL(path: string): string {
  const normal = path.replace(/\\/g, "/");
  const prefixed = normal.startsWith("/") ? normal : "/" + normal;
  return "file://" + prefixed.split("/").map(encodeURIComponent).join("/").replace(/^\/([A-Za-z])%3A/, "/$1:");
}

const api: NoraAPI = {
  platform: process.platform,
  version: ipcRenderer.sendSync("app:version"),
  storeAll: () => ipcRenderer.invoke("store:all"),
  storeSet: (key, value) => ipcRenderer.send("store:set", key, value),
  keysSummary: () => ipcRenderer.invoke("keys:summary"),
  keySet: (id, key) => ipcRenderer.invoke("keys:set", id, key),
  chat: (request) => ipcRenderer.invoke("ai:chat", request),
  chatCancel: (id) => ipcRenderer.send("ai:cancel", id),
  pickAudioFiles: () => ipcRenderer.invoke("music:pickFiles"),
  pickAudioFolder: () => ipcRenderer.invoke("music:pickFolder"),
  // Перетащенные файлы и папки: путь даёт только preload (webUtils), обход папок — основной процесс.
  filesFromDrop: (files) => ipcRenderer.invoke("music:expand", files.map((f) => webUtils.getPathForFile(f))),
  fileURL,
  changelog: () => ipcRenderer.invoke("app:changelog"),
  openExternal: (url) => ipcRenderer.send("app:open", url),
};

contextBridge.exposeInMainWorld("nora", api);
