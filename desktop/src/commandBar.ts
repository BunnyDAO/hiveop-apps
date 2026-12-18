// The floating "Control your Mac" bar: a hotkey (⌥⇧H) shows a small window at
// the top of the screen under the pointer, above every app and in every Space.
// It loads the site's /bar page in the main window's session, so it is signed
// in and uses this Mac's paired bridge exactly like the "Your Mac" pane.
// Esc (or the hotkey again) hides it; it is never closed, so a running task's
// status stays live behind it.
import { BrowserWindow, globalShortcut, screen } from 'electron';
import path from 'node:path';
import { decide } from './navPolicy';

export const BAR_ACCELERATOR = 'Alt+Shift+H';
export const BAR_WIDTH = 640;
export const BAR_HEIGHT = 300;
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
  const height = Math.min(BAR_HEIGHT, Math.max(160, work.height - 32));
  return { x: Math.round(work.x + (work.width - width) / 2), y: work.y + TOP_GAP, width, height };
}

export function barUrl(siteOrigin: string): string {
  return `${siteOrigin.replace(/\/$/, '')}/bar`;
}

export function createCommandBar(deps: BarDeps): { install(): boolean; toggle(): void; dispose(): void } {
  let w: BrowserWindow | null = null;

  function make(): BrowserWindow {
    const bar = new BrowserWindow({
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
      hasShadow: true,
      backgroundColor: '#0b1118',
      title: 'Control this Mac',
      webPreferences: {
        contextIsolation: true,
        sandbox: true,
        nodeIntegration: false,
        preload: deps.preload,
        additionalArguments: [`--hiveop-site-origin=${deps.siteOrigin}`, '--hiveop-control-bar=1'],
      },
    });
    bar.setAlwaysOnTop(true, 'floating');
    bar.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
    const wc = bar.webContents;
    // The bar never navigates away from /bar, and opens nothing.
    wc.setWindowOpenHandler(() => ({ action: 'deny' }));
    wc.on('will-navigate', (e, url) => {
      if (decide(url, { siteOrigin: deps.siteOrigin }) !== 'in-window' || !url.startsWith(barUrl(deps.siteOrigin))) e.preventDefault();
    });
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
    bar.show();
    bar.focus();
  }

  return {
    install() {
      const ok = globalShortcut.register(BAR_ACCELERATOR, toggle);
      deps.log(ok ? `control bar on ${BAR_ACCELERATOR}` : `control bar: ${BAR_ACCELERATOR} is taken by another app`);
      return ok;
    },
    toggle,
    dispose() {
      globalShortcut.unregister(BAR_ACCELERATOR);
      if (w && !w.isDestroyed()) w.destroy();
      w = null;
    },
  };
}

export const defaultBarPreload = (dir: string): string => path.join(dir, 'preload.js');
