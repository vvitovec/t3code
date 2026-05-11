import { createRequire } from "node:module";

import type * as Electron from "electron";

const require = createRequire(import.meta.url);

interface NativeRect {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
  readonly maxX: number;
  readonly maxY: number;
}

interface NativeInsets {
  readonly top: number;
  readonly left: number;
  readonly bottom: number;
  readonly right: number;
}

export interface MacNotchScreenInfo {
  readonly frame: NativeRect;
  readonly visibleFrame: NativeRect;
  readonly safeAreaInsets: NativeInsets;
  readonly auxiliaryTopLeftArea: NativeRect;
  readonly auxiliaryTopRightArea: NativeRect;
  readonly notchGap: NativeRect;
  readonly topStripHeight: number;
  readonly displayId: number;
  readonly builtIn: boolean;
  readonly hasNotch: boolean;
}

interface MacNotchEnterResult {
  readonly entered: boolean;
  readonly reason: string;
  readonly screen?: MacNotchScreenInfo;
}

interface MacNotchNativeBinding {
  readonly getScreenInfo: (handle: Buffer) => MacNotchScreenInfo | null;
  readonly enterCustomFullscreen: (handle: Buffer) => MacNotchEnterResult;
  readonly exitCustomFullscreen: (handle: Buffer) => boolean;
  readonly isCustomFullscreen: (handle: Buffer) => boolean;
  readonly installWindowButtonHandler: (handle: Buffer, callback: () => void) => boolean;
}

interface FullscreenController {
  readonly toggle: () => Promise<void>;
  readonly setFullScreen: (flag: boolean) => Promise<void>;
}

type FullscreenWindow = Electron.BrowserWindow & {
  isSimpleFullScreen?: () => boolean;
  setSimpleFullScreen?: (flag: boolean) => void;
  setFullScreenable?: (fullscreenable: boolean) => void;
};

const controllers = new WeakMap<Electron.BrowserWindow, FullscreenController>();
let nativeBinding: MacNotchNativeBinding | null | undefined;

function loadNativeBinding(): MacNotchNativeBinding | null {
  if (process.platform !== "darwin") {
    return null;
  }
  if (nativeBinding !== undefined) {
    return nativeBinding;
  }

  const unpackedDirname = __dirname.includes("app.asar")
    ? __dirname.replace("app.asar", "app.asar.unpacked")
    : null;

  for (const candidate of [
    `${__dirname}/MacNotchFullscreen.node`,
    unpackedDirname ? `${unpackedDirname}/MacNotchFullscreen.node` : null,
    `${__dirname}/../native/build/MacNotchFullscreen.node`,
  ].filter((candidate): candidate is string => candidate !== null)) {
    try {
      nativeBinding = require(candidate) as MacNotchNativeBinding;
      return nativeBinding;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "MODULE_NOT_FOUND") {
        nativeBinding = null;
        return nativeBinding;
      }
    }
  }

  nativeBinding = null;
  return nativeBinding;
}

function getWindowHandle(window: Electron.BrowserWindow): Buffer | null {
  if (window.isDestroyed()) {
    return null;
  }
  return window.getNativeWindowHandle();
}

async function hasImportantUiInNotchGap(
  window: Electron.BrowserWindow,
  screen: MacNotchScreenInfo,
): Promise<boolean> {
  const notchGap = {
    left: screen.notchGap.x - screen.frame.x,
    top: 0,
    right: screen.notchGap.x - screen.frame.x + screen.notchGap.width,
    bottom: screen.topStripHeight,
  };

  if (notchGap.right <= notchGap.left || notchGap.bottom <= notchGap.top) {
    return false;
  }

  return await window.webContents.executeJavaScript(
    `
(() => {
  const notchGap = ${JSON.stringify(notchGap)};
  const intersects = (rect) =>
    rect.left < notchGap.right &&
    rect.right > notchGap.left &&
    rect.top < notchGap.bottom &&
    rect.bottom > notchGap.top;
  const isVisible = (element, rect) => {
    const style = window.getComputedStyle(element);
    return (
      rect.width > 0 &&
      rect.height > 0 &&
      style.visibility !== "hidden" &&
      style.display !== "none" &&
      Number(style.opacity || "1") > 0.01
    );
  };
  const isImportant = (element) => {
    if (!(element instanceof HTMLElement)) return false;
    if (element.closest("[aria-hidden='true']")) return false;
    if (element.matches("button,a,input,select,textarea,[role='button'],[role='menuitem'],[tabindex]:not([tabindex='-1'])")) return true;
    if (element.getAttribute("aria-label") || element.getAttribute("title")) return true;
    const text = (element.innerText || element.textContent || "").trim();
    return text.length > 0;
  };

  const elements = document.querySelectorAll("header *, [role='toolbar'] *, button, a, input, select, textarea, [aria-label], [title], h1, h2, h3");
  for (const element of elements) {
    const rect = element.getBoundingClientRect();
    if (isVisible(element, rect) && intersects(rect) && isImportant(element)) {
      return true;
    }
  }
  return false;
})()
`,
    true,
  );
}

function isNativeFullscreen(window: FullscreenWindow): boolean {
  return window.isFullScreen() || window.isSimpleFullScreen?.() === true;
}

function createFullscreenController(window: Electron.BrowserWindow): FullscreenController | null {
  const native = loadNativeBinding();
  if (!native) {
    return null;
  }

  const fullscreenWindow = window as FullscreenWindow;
  const originalSetFullScreen = fullscreenWindow.setFullScreen.bind(fullscreenWindow);
  let windowButtonHandlerInstalled = false;

  const exitCustomFullscreen = () => {
    const handle = getWindowHandle(window);
    if (!handle || !native.isCustomFullscreen(handle)) {
      return false;
    }
    return native.exitCustomFullscreen(handle);
  };

  const enter = async () => {
    const handle = getWindowHandle(window);
    if (!handle || isNativeFullscreen(fullscreenWindow)) {
      originalSetFullScreen(true);
      return;
    }

    const screen = native.getScreenInfo(handle);
    if (!screen?.hasNotch) {
      originalSetFullScreen(true);
      return;
    }

    const result = native.enterCustomFullscreen(handle);
    if (!result.entered || !result.screen) {
      originalSetFullScreen(true);
      return;
    }

    let hasOverlap = true;
    try {
      hasOverlap = await hasImportantUiInNotchGap(window, result.screen);
    } catch {
      hasOverlap = true;
    }

    if (hasOverlap) {
      native.exitCustomFullscreen(handle);
      originalSetFullScreen(true);
    }
  };

  const setFullScreen = async (flag: boolean) => {
    if (window.isDestroyed()) {
      return;
    }

    if (!flag) {
      if (exitCustomFullscreen()) {
        return;
      }
      originalSetFullScreen(false);
      return;
    }

    await enter();
  };

  const toggle = async () => {
    const handle = getWindowHandle(window);
    if (handle && native.isCustomFullscreen(handle)) {
      native.exitCustomFullscreen(handle);
      return;
    }
    if (isNativeFullscreen(fullscreenWindow)) {
      originalSetFullScreen(false);
      return;
    }
    await enter();
  };

  fullscreenWindow.setFullScreen = (flag: boolean) => {
    void setFullScreen(flag);
  };
  fullscreenWindow.setSimpleFullScreen = (flag: boolean) => {
    void setFullScreen(flag);
  };
  fullscreenWindow.setFullScreenable?.(false);

  const installWindowButtonHandler = () => {
    if (windowButtonHandlerInstalled) {
      return;
    }
    const handle = getWindowHandle(window);
    if (!handle) {
      return;
    }
    windowButtonHandlerInstalled = native.installWindowButtonHandler(handle, () => {
      void toggle();
    });
  };

  installWindowButtonHandler();
  window.once("ready-to-show", installWindowButtonHandler);
  window.once("show", installWindowButtonHandler);
  window.once("focus", installWindowButtonHandler);

  window.on("closed", () => {
    exitCustomFullscreen();
  });

  return { toggle, setFullScreen };
}

function controllerFor(window: Electron.BrowserWindow): FullscreenController | null {
  const existing = controllers.get(window);
  if (existing) {
    return existing;
  }
  const controller = createFullscreenController(window);
  if (controller) {
    controllers.set(window, controller);
  }
  return controller;
}

export function install(window: Electron.BrowserWindow): void {
  controllerFor(window);
}

export async function toggle(window: Electron.BrowserWindow): Promise<void> {
  const controller = controllerFor(window);
  if (!controller) {
    window.setFullScreen(!window.isFullScreen());
    return;
  }
  await controller.toggle();
}
