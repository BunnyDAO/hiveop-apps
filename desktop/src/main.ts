import { app, BrowserWindow, ipcMain, net, session, shell, systemPreferences } from 'electron';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { isLoadFailure, isLoadSuccess, retryDelayMs } from './backoff';
import { decide, type Decision } from './navPolicy';
import { installNativeBrowser } from './nativeBrowser';
import { resolveSiteUrl, userAgentFor } from './site';
import { openAppPopup } from './popup';
import { createAuthBounce } from './authBounce';
import { randomBytes } from 'node:crypto';
import { loadPrefs, savePrefs, setWakeWordAction, setControlBarAction, setComputerGrants, attachWindow, declineTakeoverPref, setDevicesAction, installShell, isTakeoverDeclined, setBridgeStatus, setBridgeUpdatePending, setLocalAgentCounter, setUpdateActions, setUpdateState, startShell } from './shell';
import { createShellUpdater } from './shellUpdaterHost';
import { createBridgeHost } from './bridgeHost';
import { windowChrome } from './windowChrome';
import { installDevicesUi } from './devicesUi';
import { checkMedia, requestMedia, type MediaAccessDeps } from './mediaAccess';
import { createWakeListener, listenerPath, listenOnce } from './wakeListener';
import { createComputerHelperHost, helperSocketEnv, helperSocketPath } from './computerHelperHost';
import { parseGrants, type Grants } from './computerMenu';
import { isGrantName } from './computerGrantsApi';
import { createCommandBar } from './commandBar';

const APP_ID = 'io.hiveop.desktop';
const RETRY_SCHEME = 'hiveop-retry:';
const SMOKE = process.env.HIVEOP_SMOKE === '1'; // hidden window for automated checks

const site = resolveSiteUrl(process.env);
// Backend that starts Google sign-in (dsk-02). Override for staging.
// Same host the site's own Google button uses (NEXT_PUBLIC_API_URL on prod).
const OAUTH_API = process.env.HIVEOP_OAUTH_API || 'https://api.wenrwa.com/api/v1';
const authBounce = createAuthBounce({
  oauthApi: OAUTH_API,
  siteOrigin: site.origin,
  randomBytes,
  now: Date.now,
  // Smoke runs never open a real browser: log what would have opened.
  open: (url) => (SMOKE ? void console.log(`[smoke] openExternal ${url}`) : shell.openExternal(url)),
});
const offlineFile = path.join(__dirname, '..', 'resources', 'offline.html');
const offlineUrl = pathToFileURL(offlineFile).href;

app.setAppUserModelId(APP_ID);
app.userAgentFallback = userAgentFor(app.userAgentFallback, app.getVersion());

let win: BrowserWindow | null = null;
let commandBar: ReturnType<typeof createCommandBar> | null = null;
let attempt = 0;
let retryTimer: NodeJS.Timeout | null = null;
let probing = false;
let failedSinceStart = false;

/** Act on a decision for a URL the page wants to show. Returns true if it stays in this window. */
function route(url: string): Decision {
  const d = decide(url, { siteOrigin: site.origin });
  if (d === 'app-popup') {
    openAppPopup({ siteOrigin: site.origin, getMain: () => (win && !win.isDestroyed() ? win : null), smoke: SMOKE }, url);
  } else if (d === 'system-browser' && /^https?:/i.test(url)) {
    void shell.openExternal(url);
  }
  return d;
}

function clearRetry(): void {
  if (retryTimer) clearTimeout(retryTimer);
  retryTimer = null;
}

async function reachable(): Promise<boolean> {
  try {
    const res = await net.fetch(site.url, { method: 'HEAD', redirect: 'manual', signal: AbortSignal.timeout(5000) });
    return res.status > 0;
  } catch {
    return false;
  }
}

async function tryReconnect(): Promise<void> {
  if (probing || !win || win.isDestroyed()) return;
  probing = true;
  clearRetry();
  const ok = await reachable();
  probing = false;
  if (!win || win.isDestroyed()) return;
  if (ok) {
    void win.loadURL(site.url);
  } else {
    scheduleRetry();
  }
}

function scheduleRetry(): void {
  clearRetry();
  const delay = retryDelayMs(attempt++);
  retryTimer = setTimeout(() => void tryReconnect(), delay);
  // Tell the page how long until the next automatic try.
  if (win && !win.isDestroyed() && win.webContents.getURL().startsWith(offlineUrl.split('?')[0])) {
    void win.webContents.executeJavaScript(
      `document.getElementById('msg').textContent='Check your connection. Retrying in ${Math.round(delay / 1000)}s.'`,
    ).catch(() => undefined);
  }
}

function showOffline(): void {
  if (!win || win.isDestroyed()) return;
  const delay = retryDelayMs(attempt);
  void win.loadURL(`${offlineUrl}?next=${delay}`);
  scheduleRetry();
}

function createWindow(): BrowserWindow {
  const chrome = windowChrome(process.platform);
  const w = new BrowserWindow({
    width: 1280,
    height: 860,
    minWidth: 480,
    minHeight: 400,
    title: 'HiveOp',
    show: !SMOKE,
    backgroundColor: '#0b0d12',
    ...chrome,
    webPreferences: {
      contextIsolation: true,
      sandbox: true,
      nodeIntegration: false,
      webviewTag: true, // native browser views only; nativeBrowser.ts vets every attach
      preload: path.join(__dirname, 'preload.js'),
      additionalArguments: [`--hiveop-site-origin=${site.origin}`, `--hiveop-version=${app.getVersion()}`, `--hiveop-inset-titlebar=${chrome.titleBarStyle ? 1 : 0}`, `--hiveop-computer=${process.platform === 'darwin' && !SMOKE ? 1 : 0}`],
    },
  });
  const wc = w.webContents;
  installNativeBrowser(w, site.origin);

  wc.setWindowOpenHandler(({ url }) => {
    const d = route(url);
    if (d === 'in-window' && /^https?:/i.test(url)) void w.loadURL(url);
    return { action: 'deny' };
  });

  const guard = (event: { preventDefault(): void }, url: string): void => {
    if (url.startsWith(RETRY_SCHEME)) {
      event.preventDefault();
      attempt = 0;
      void tryReconnect();
      return;
    }
    if (url.split('?')[0] === offlineUrl) return; // our own error page
    const d = route(url);
    // hiveop: deep links are not handled by this slice; swallow rather than navigate.
    if (d !== 'in-window' || !/^https?:/i.test(url)) event.preventDefault();
  };
  wc.on('will-navigate', (e, url) => guard(e, url));
  wc.on('will-redirect', (e, url) => guard(e, url));

  wc.on('did-start-loading', () => {
    failedSinceStart = false;
  });
  wc.on('did-fail-load', (_e, code, _desc, validatedURL, isMainFrame) => {
    if (isLoadFailure(code, isMainFrame, validatedURL, offlineUrl)) {
      failedSinceStart = true;
      showOffline();
    }
  });
  wc.on('did-finish-load', () => {
    if (isLoadSuccess(wc.getURL(), failedSinceStart)) {
      attempt = 0;
      clearRetry();
    }
  });

  attachWindow(w);
  w.on('closed', () => {
    clearRetry();
    if (win === w) win = null;
  });
  void w.loadURL(site.url);
  return w;
}

const bridgeHost = createBridgeHost({
  // ADR-0062: the bridge reaches the Computer Helper (started right after it) at this socket.
  helperEnv: () => (SMOKE ? {} : helperSocketEnv(process.platform, helperSocketPath(app.getPath('userData')))),
  siteOrigin: site.origin,
  getWindow: () => (win && !win.isDestroyed() ? win : null),
  takeoverDeclined: isTakeoverDeclined,
  declineTakeover: declineTakeoverPref,
  onUpdatePending: (v) => setBridgeUpdatePending(v),
  onChange: () => {
    const v = bridgeHost.view();
    setBridgeStatus(v, v.agents);
  },
});

// ryc (PRD reach-your-computer D3) — a phone asking to reach this Mac is approved HERE, natively.
// Same home the managed bridge runs under (HIVEOP_BRIDGE_HOME is the test seam).
const bridgeHome = process.env.HIVEOP_BRIDGE_HOME || os.homedir();
const devicesUi = installDevicesUi({ dir: () => path.join(bridgeHome, '.wen-market'), smoke: SMOKE });

const shellUpdater = createShellUpdater({ env: process.env, onChange: (s) => {
    if (SMOKE) console.log(`[smoke] update ${JSON.stringify(s)}`);
    setUpdateState(s);
  },
});

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  installShell({
    siteOrigin: site.origin,
    smoke: SMOKE,
    authBounce,
    getWindow: () => (win && !win.isDestroyed() ? win : null),
    ensureWindow: () => {
      if (!win || win.isDestroyed()) win = createWindow();
      return win;
    },
  });
  app.whenReady().then(() => {
    if (SMOKE) app.dock?.hide();
    if (process.platform === 'darwin') installMediaAccess();
    win = createWindow();
    startShell();
    setLocalAgentCounter(() => bridgeHost.localAgents());
    void bridgeHost.start();
    startComputerHelper();
    setDevicesAction(() => devicesUi.openDevices());
    // The app's own windows pair with this Mac without the "Allow a new device?" prompt:
    // the request must come from the main window or the control bar, showing the site.
    ipcMain.handle('hiveop:approve-own-pairing', (e, a: unknown) => {
      const own = (!!win && !win.isDestroyed() && e.sender === win.webContents) || !!commandBar?.owns(e.sender);
      let onSite = false;
      try {
        onSite = new URL(e.sender.getURL()).origin === site.origin;
      } catch {
        onSite = false;
      }
      const o = a as { keyId?: unknown; code?: unknown } | null;
      if (!own || !onSite || typeof o?.keyId !== 'string' || typeof o?.code !== 'string') return false;
      return devicesUi.approveOwn(o.keyId, o.code);
    });
    // Smoke runs never poll the owner's real bridge.
    if (!SMOKE || process.env.HIVEOP_BRIDGE_HOME) devicesUi.start();
    setUpdateActions({
      openRelease: (url) => (SMOKE ? void console.log(`[smoke] openExternal ${url}`) : void shell.openExternal(url)),
      restart: () => shellUpdater.restart(),
    });
    shellUpdater.start();
    // The floating "Control your Mac" bar (⌥Space, else ⌥⇧H): Mac only, never in smoke runs.
    if (process.platform === 'darwin' && !SMOKE) {
      commandBar = createCommandBar({ siteOrigin: site.origin, preload: path.join(__dirname, 'preload.js'), log: (m) => console.log(`[bar] ${m}`) });
      const acc = commandBar.install();
      const bar = commandBar;
      setControlBarAction(() => bar.toggle(), acc);
      // "HiveOp" / "Hey HiveOp" (owner 2026-12-18), off until the tray checkbox turns it on.
      const wake = createWakeListener({
        bin: listenerPath({ packaged: app.isPackaged, resourcesPath: process.resourcesPath, appRoot: app.getAppPath() }),
        onWake: (rest) => bar.wake(rest),
        onFatal: (reason) => {
          console.log(`[wake] off: ${reason}`);
          savePrefs({ ...loadPrefs(), wakeWord: false });
          setWakeWordAction((on) => wake.set(on));
        },
        log: (m) => console.log(`[wake] ${m}`),
      });
      setWakeWordAction((on) => wake.set(on));
      wake.set(loadPrefs().wakeWord);
      wakeStop = () => wake.set(false);
      // A Mac task started from HiveOp: hide HiveOp so the app you were in is in
      // front (the bridge stops a task while HiveOp is the front app).
      ipcMain.on('hiveop:hide-for-task', (e) => {
        const fromBar = bar.owns(e.sender);
        const own = (!!win && !win.isDestroyed() && e.sender === win.webContents) || fromBar;
        if (!own) return;
        // The bar is a non-activating panel: the app you were in is already in front, and
        // the bar stays up on top while the task runs.
        if (fromBar) return;
        bar.hide();
        app.hide();
        // The bar comes back without focus so the task's progress stays in view
        // (owner 2026-12-18: it "just disappeared"). Never activates HiveOp.
        setTimeout(() => bar.showInactive(), 350);
      });
      // The main window's own "Control this Mac" button (arena header) opens the same bar.
      ipcMain.on('hiveop:bar-open', (e) => {
        if (!!win && !win.isDestroyed() && e.sender === win.webContents) bar.toggle();
      });
      ipcMain.on('hiveop:bar-resize', (e, h: unknown) => {
        if (bar.owns(e.sender)) bar.resize(h);
      });
      ipcMain.on('hiveop:bar-hide', (e) => {
        if (bar.owns(e.sender)) bar.hide();
      });
      // The bar's mic (owner 2026-12-18 "<1 sec"): one command heard on this Mac, no upload.
      let hearing: ReturnType<typeof listenOnce> | null = null;
      const listenerBin = listenerPath({ packaged: app.isPackaged, resourcesPath: process.resourcesPath, appRoot: app.getAppPath() });
      ipcMain.on('hiveop:bar-listen', (e) => {
        if (!bar.owns(e.sender)) return;
        hearing?.stop();
        const to = e.sender;
        const h = listenOnce({
          bin: listenerBin,
          onPartial: (text) => { if (!to.isDestroyed()) to.send('hiveop:bar-heard', { partial: text }); },
          log: (m) => console.log(`[bar] ${m}`),
        });
        hearing = h;
        void h.done.then((r) => {
          if (hearing === h) hearing = null;
          if (to.isDestroyed()) return;
          to.send('hiveop:bar-heard', r.ok ? { final: r.text } : { error: r.reason });
        });
      });
      ipcMain.on('hiveop:bar-listen-stop', (e) => {
        if (bar.owns(e.sender)) hearing?.stop();
      });
    }
  });
  app.on('will-quit', () => {
    shellUpdater.stop();
    devicesUi.stop();
    bridgeHost.stop();
    computerHelper?.stop();
    commandBar?.dispose();
    wakeStop?.();
  }); // stops only the bridge this app started
}

let wakeStop: (() => void) | null = null;

/** ADR-0062 (cch-01): the helper that will hold the screen / accessibility grants. Asks for nothing yet. */
let computerHelper: ReturnType<typeof createComputerHelperHost> | null = null;
function startComputerHelper(): void {
  if (process.platform !== 'darwin' || SMOKE) return;
  computerHelper = createComputerHelperHost({
    userData: app.getPath('userData'),
    packaged: app.isPackaged,
    resourcesPath: process.resourcesPath,
    appRoot: app.getAppPath(),
    log: (m) => console.log(`[computer] ${m}`),
  });
  if (!computerHelper.available()) return void console.log('[computer] helper not built; skipped');
  const helper = computerHelper;
  // cch-04: Settings (the site) and the tray show the two grants live; a click asks
  // macOS (the helper asks, so the Settings list says HiveOp).
  let last = '';
  const refresh = async (): Promise<Grants | null> => {
    const g = parseGrants(await helper.request('status'));
    setComputerGrants(g, ask);
    const w = win && !win.isDestroyed() ? win : null;
    if (g && JSON.stringify(g) !== last && w) w.webContents.send('hiveop:computer-state-changed', g);
    if (g) last = JSON.stringify(g);
    return g;
  };
  const request = async (grant: 'screen' | 'accessibility'): Promise<Grants | null> => {
    await helper.request('request', { grant }, 60_000);
    return refresh();
  };
  const ask = (grant: 'screen' | 'accessibility') => void request(grant);
  const fromMainWindow = (e: Electron.IpcMainInvokeEvent) => !!win && !win.isDestroyed() && e.sender === win.webContents;
  ipcMain.handle('hiveop:computer-state', (e) => (fromMainWindow(e) ? refresh() : null));
  ipcMain.handle('hiveop:computer-request', (e, grant: unknown) => (fromMainWindow(e) && isGrantName(grant) ? request(grant) : null));
  void helper.start().then(refresh);
  setInterval(() => void refresh(), 5000).unref();
}

/** Mac: the site's mic/camera checks report macOS's setting; a click asks macOS (see mediaAccess). */
function installMediaAccess(): void {
  const deps: MediaAccessDeps = {
    status: (d) => systemPreferences.getMediaAccessStatus(d),
    ask: (d) => systemPreferences.askForMediaAccess(d),
  };
  const ses = session.defaultSession;
  ses.setPermissionCheckHandler((_wc, permission, _origin, details) =>
    checkMedia(deps, permission, (details as { mediaType?: string }).mediaType),
  );
  ses.setPermissionRequestHandler((_wc, permission, cb, details) => {
    void requestMedia(deps, permission, (details as { mediaTypes?: string[] }).mediaTypes ?? []).then(cb, () => cb(false));
  });
}
