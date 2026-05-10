import { existsSync, mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";

const __dirname = dirname(fileURLToPath(import.meta.url));
const desktopDir = resolve(__dirname, "..");
const sourcePath = join(desktopDir, "native", "MacNotchFullscreen.mm");
const outputDir = join(desktopDir, "dist-electron");
const outputPath = join(outputDir, "MacNotchFullscreen.node");

function resolveNodeIncludeDir() {
  const candidates = [
    process.env.npm_config_nodedir ? join(process.env.npm_config_nodedir, "include", "node") : null,
    resolve(dirname(process.execPath), "..", "include", "node"),
    "/opt/homebrew/include/node",
    "/usr/local/include/node",
    "/opt/homebrew/opt/node/include/node",
    "/usr/local/opt/node/include/node",
  ].filter(Boolean);

  for (const candidate of candidates) {
    if (existsSync(join(candidate, "node_api.h"))) {
      return candidate;
    }
  }

  throw new Error(`Could not find node_api.h. Checked: ${candidates.join(", ")}`);
}

if (process.platform !== "darwin") {
  process.exit(0);
}

mkdirSync(outputDir, { recursive: true });

const includeDir = resolveNodeIncludeDir();
const args = [
  "-std=c++17",
  "-ObjC++",
  "-fobjc-arc",
  "-bundle",
  "-undefined",
  "dynamic_lookup",
  "-framework",
  "AppKit",
  "-framework",
  "ApplicationServices",
  "-I",
  includeDir,
  sourcePath,
  "-o",
  outputPath,
];

const result = spawnSync("clang++", args, { stdio: "inherit" });
if (result.status !== 0) {
  process.exit(result.status ?? 1);
}
