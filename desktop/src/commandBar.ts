// The floating "Control your Mac" bar: a hotkey (⌥⇧H) shows a small window at
// the top of the screen under the pointer, above every app and in every Space.
// It loads the site's /bar page in the main window's session, so it is signed
// in and uses this Mac's paired bridge exactly like the "Your Mac" pane.
// Esc (or the hotkey again) hides it; it is never closed, so a running task's
// status stays live behind it.
import { BrowserWindow, globalShortcut, screen } from 'electron';
import path from 'node:path';
import { decide } from './navPolicy';

/** ⌥Space first (two keys, owner 2026-12-18: three was too many); ⌥⇧H only if another app owns ⌥Space. */
export const BAR_ACCELERATORS = ['Alt+Space', 'Alt+Shift+H'] as const;
/** The first accelerator `register` accepts, or null. Pure over the register function. */
export function pickAccelerator(register: (acc: string) => boolean): string | null {
  for (const acc of BAR_ACCELERATORS) if (register(acc)) return acc;
  return null;
}
/** Skydive-small (owner 2026-12-18): one slim line. */
export const BAR_WIDTH = 340;
/** One slim line (Spotlight-like); the page asks for more only while a task is shown. */
export const BAR_HEIGHT = 36;
export const BAR_MAX_HEIGHT = 420;
/** Gap below the menu bar. */
const TOP_GAP = 12;

export interface BarDeps {
  siteOrigin: string;
  preload: string;
  log(line: string): void;
}

/** Where the bar sits on a display's work area: centred, near the top. Pure. */
export function barBounds(work: { x: number; y: number; width: number; height: number }): { x: number; y: number; width: number; height: number } {
  const width = Math.min(BAR_WIDTH, Math.max(320, work.width - 32));
  const height = Math.min(BAR_HEIGHT, Math.max(48, work.height - 32));
  return { x: Math.round(work.x + (work.width - width) / 2), y: work.y + TOP_GAP, width, height };
}

export function barUrl(siteOrigin: string): string {
  return `${siteOrigin.replace(/\/$/, '')}/bar`;
}

/** Whether a URL is the bar's own page (any query or hash). Pure. */
export function onBarPage(url: string, siteOrigin: string): boolean {
  const base = barUrl(siteOrigin);
  return url === base || url.startsWith(`${base}?`) || url.startsWith(`${base}#`) || url.startsWith(`${base}/`);
}

/** The height the page asked for, clamped. Pure. */
export function barHeight(asked: unknown): number | null {
  const n = typeof asked === 'number' && Number.isFinite(asked) ? Math.round(asked) : null;
  return n === null ? null : Math.min(BAR_MAX_HEIGHT, Math.max(BAR_HEIGHT, n));
}

export function createCommandBar(deps: BarDeps): { install(): string | null; toggle(): void; dispose(): void; owns(wc: Electron.WebContents): boolean; resize(h: unknown): void; hide(): void; wake(rest: string): void; showInactive(): void } {
  let w: BrowserWindow | null = null;
  let bound: string | null = null;

  function make(): BrowserWindow {
    const bar = new BrowserWindow({
      // A non-activating panel (owner 2026-12-18): you type into it while the app you
      // were in stays the front app, so it never hides itself for a task and stays up.
      type: 'panel',
      width: BAR_WIDTH,
      height: BAR_HEIGHT,
      show: false,
      frame: false,
      resizable: false,
      minimizable: false,
      maximizable: false,
      fullscreenable: false,
      skipTaskbar: true,
      alwaysOnTop: true,
      hasShadow: false,
      transparent: true,
      backgroundColor: '#00000000',
      roundedCorners: true,
      title: 'Control this Mac',
      webPreferences: {
        contextIsolation: true,
        sandbox: true,
        nodeIntegration: false,
        preload: deps.preload,
        additionalArguments: [`--hiveop-site-origin=${deps.siteOrigin}`, '--hiveop-control-bar=1'],
      },
    });
    // Above HiveOp's own overlay (boxes, notes), so pointing never covers where you type.
    bar.setAlwaysOnTop(true, 'screen-saver');
    bar.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
    const wc = bar.webContents;
    // The bar never navigates away from /bar, and opens nothing.
    wc.setWindowOpenHandler(() => ({ action: 'deny' }));
    wc.on('will-navigate', (e, url) => {
      if (decide(url, { siteOrigin: deps.siteOrigin }) !== 'in-window' || !url.startsWith(barUrl(deps.siteOrigin))) e.preventDefault();
    });
    // In-page route changes slip past will-navigate (owner 2026-12-18: the bar showed the
    // app's phone layout): anything that is not /bar goes straight back to /bar.
    const back = (_e: unknown, url: string): void => {
      if (!onBarPage(url, deps.siteOrigin)) void wc.loadURL(barUrl(deps.siteOrigin));
    };
    wc.on('did-navigate-in-page', back);
    wc.on('did-navigate', back);
    wc.on('before-input-event', (e, input) => {
      if (input.type === 'keyDown' && input.key === 'Escape') {
        e.preventDefault();
        bar.hide();
      }
    });
    bar.on('closed', () => {
      if (w === bar) w = null;
    });
    void bar.loadURL(barUrl(deps.siteOrigin));
    return bar;
  }

  function toggle(): void {
    if (!w || w.isDestroyed()) w = make();
    const bar = w;
    if (bar.isVisible() && bar.isFocused()) {
      bar.hide();
      return;
    }
    const at = screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
    bar.setBounds(barBounds(at.workArea));
    bar.showInactive();
    bar.focus();
    focusInput(bar);
  }

  /** Typing goes into the bar's box, never to the page's own shortcuts. */
  function focusInput(bar: BrowserWindow): void {
    if (bar.webContents.isLoading()) return;
    void bar.webContents.executeJavaScript("document.querySelector('textarea')?.focus()", false).catch(() => undefined);
  }

  return {
    owns: (wc) => !!w && !w.isDestroyed() && w.webContents === wc,
    resize(h) {
      const height = barHeight(h);
      if (!w || w.isDestroyed() || height === null) return;
      const b = w.getBounds();
      if (b.height !== height) w.setBounds({ ...b, height });
    },
    hide() {
      if (w && !w.isDestroyed()) w.hide();
    },
    /** "HiveOp" was said: the bar opens and runs the words after it, or starts its mic. */
    wake(rest) {
      if (!w || w.isDestroyed()) w = make();
      const bar = w;
      const at = screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
      if (!bar.isVisible()) bar.setBounds(barBounds(at.workArea));
      bar.showInactive();
      bar.focus();
      focusInput(bar);
      const send = () => bar.webContents.send('hiveop:bar-voice', rest);
      if (bar.webContents.isLoading()) bar.webContents.once('did-finish-load', () => setTimeout(send, 400)); else send();
    },
    /** Back on screen without taking focus (a task's status while it runs in another app). */
    showInactive() {
      if (w && !w.isDestroyed()) w.showInactive();
    },
    install() {
      bound = pickAccelerator((acc) => globalShortcut.register(acc, toggle));
      deps.log(bound ? `control bar on ${bound}` : `control bar: ${BAR_ACCELERATORS.join(' and ')} are taken by other apps`);
      return bound;
    },
    toggle,
    dispose() {
      if (bound) globalShortcut.unregister(bound);
      if (w && !w.isDestroyed()) w.destroy();
      w = null;
    },
  };
}

export const defaultBarPreload = (dir: string): string => path.join(dir, 'preload.js');
