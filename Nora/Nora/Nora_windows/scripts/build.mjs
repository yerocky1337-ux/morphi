// Сборка: основной процесс и preload — для Node (CommonJS), окно — один файл для браузера.
import { build } from "esbuild";
import { cpSync, mkdirSync, rmSync } from "node:fs";

rmSync("dist", { recursive: true, force: true });
mkdirSync("dist/renderer", { recursive: true });

const node = { bundle: true, platform: "node", format: "cjs", target: "node22", external: ["electron"], logLevel: "warning" };
await build({ ...node, entryPoints: ["src/main/main.ts"], outfile: "dist/main.js" });
await build({ ...node, entryPoints: ["src/main/preload.ts"], outfile: "dist/preload.js" });
await build({
  entryPoints: ["src/renderer/app.ts"], outfile: "dist/renderer/app.js",
  bundle: true, platform: "browser", format: "iife", target: "chrome130", logLevel: "warning",
});
cpSync("src/renderer/index.html", "dist/renderer/index.html");
cpSync("src/renderer/styles.css", "dist/renderer/styles.css");
console.log("Готово: dist/");
