import { contextBridge, ipcRenderer } from 'electron';
import { buildBridge, isSiteOrigin } from './bridge';
import { withManagedBridge } from './managedBridgeApi';
import { withClaudeSetup } from './claudeSetupApi';
import { withComputerGrants } from './computerGrantsApi';

// Sandboxed preloads cannot require sibling files, so build.mjs bundles this
// into dist/preload.js. main.ts passes the site origin and app version as args.
function arg(name: string): string {
  const hit = process.argv.find((a) => a.startsWith(`--${name}=`));
  return hit ? hit.slice(name.length + 3) : '';
}

// Top frame only, and only on the configured site: any other origin gets nothing.
if (window.top === window && isSiteOrigin(window.location.origin, arg('hiveop-site-origin'))) {
  const withComputer = <T extends Parameters<typeof withComputerGrants>[0]>(d: T) =>
    arg('hiveop-computer') === '1'
      ? withComputerGrants(d, {
          // cch-04 — the Mac grants (capability `computer-grants`). Channel names mirror main.ts.
          state: () => ipcRenderer.invoke('hiveop:computer-state'),
          request: (grant) => ipcRenderer.invoke('hiveop:computer-request', grant),
          onState: (cb) => {
            const listener = (_e: unknown, v: unknown): void => cb(v);
            ipcRenderer.on('hiveop:computer-state-changed', listener);
            return () => {
              ipcRenderer.removeListener('hiveop:computer-state-changed', listener);
            };
          },
        })
      : d;
  const desktop = withComputer(withClaudeSetup(withManagedBridge(buildBridge(arg('hiveop-version'), {
      onOpenTab: (cb) => {
        const listener = (_e: unknown, url: unknown, from: unknown): void => {
          if (typeof url === 'string' && typeof from === 'number') cb(url, from);
        };
        ipcRenderer.on('hiveop:browser-open-tab', listener);
        return () => {
          ipcRenderer.removeListener('hiveop:browser-open-tab', listener);
        };
      },
      bounce: async () => {
        await ipcRenderer.invoke('hiveop:auth-bounce');
      },
      onHandoff: (cb) => {
        const listener = (_e: unknown, p: unknown): void => {
          const o = p as { handoff?: unknown; verifier?: unknown } | null;
          if (o && typeof o.handoff === 'string' && typeof o.verifier === 'string') cb({ handoff: o.handoff, verifier: o.verifier });
        };
        ipcRenderer.on('hiveop:auth-handoff', listener);
        return () => {
          ipcRenderer.removeListener('hiveop:auth-handoff', listener);
        };
      },
      insetTitlebar: arg('hiveop-inset-titlebar') === '1',
    }), {
      // dsk-10 — managed bridge (capability `managed-bridge`). Channel names mirror bridgeHost.ts.
      pair: (token) => ipcRenderer.invoke('hiveop:bridge-pair', token) as Promise<boolean>,
      state: () => ipcRenderer.invoke('hiveop:bridge-state'),
      // dsk-12 — taking over a CLI bridge. Channel names mirror bridgeHost.ts.
      takeOver: () => ipcRenderer.invoke('hiveop:bridge-takeover') as Promise<boolean>,
      declineTakeover: () => ipcRenderer.invoke('hiveop:bridge-decline-takeover') as Promise<void>,
      onState: (cb) => {
        const listener = (_e: unknown, v: unknown): void => cb(v);
        ipcRenderer.on('hiveop:bridge-state-changed', listener);
        return () => {
          ipcRenderer.removeListener('hiveop:bridge-state-changed', listener);
        };
      },
    }), {
      // dsk-13 — Claude Code setup (capability `claude-setup`). Channel names mirror bridgeHost.ts.
      state: () => ipcRenderer.invoke('hiveop:claude-state'),
      ensure: () => ipcRenderer.invoke('hiveop:claude-ensure'),
      installGit: () => ipcRenderer.invoke('hiveop:claude-install-git') as Promise<boolean>,
      onState: (cb) => {
        const listener = (_e: unknown, v: unknown): void => cb(v);
        ipcRenderer.on('hiveop:claude-state-changed', listener);
        return () => {
          ipcRenderer.removeListener('hiveop:claude-state-changed', listener);
        };
      },
    }));
  contextBridge.exposeInMainWorld('hiveopDesktop', Object.freeze({
    ...desktop,
    capabilities: Object.freeze([...desktop.capabilities, 'local-checkout', 'own-pairing', ...(process.platform === 'darwin' ? ['open-control-bar', 'hide-for-task'] : []), ...(arg('hiveop-control-bar') === '1' ? ['control-bar'] : [])]),
    localCheckout: (repo: string) => ipcRenderer.invoke('hiveop:local-checkout', repo),
    // Pair this app window with this Mac: no prompt (main checks the sender and origin).
    approveOwnPairing: (keyId: string, code: string) => ipcRenderer.invoke('hiveop:approve-own-pairing', { keyId, code }) as Promise<boolean>,
    // Main window: open the floating Control bar (main accepts it only from the main window).
    openControlBar: () => ipcRenderer.send('hiveop:bar-open'),
    // A Mac task is starting from this window: step out of the way (main checks the sender).
    hideForTask: () => ipcRenderer.send('hiveop:hide-for-task'),
    ...(arg('hiveop-control-bar') === '1'
      ? { controlBar: Object.freeze({
          resize: (h: number) => ipcRenderer.send('hiveop:bar-resize', h),
          hide: () => ipcRenderer.send('hiveop:bar-hide'),
          // The "HiveOp" wake cue: the words said after it ('' = start the mic).
          onVoice: (cb: (rest: string) => void) => {
            const fn = (_e: unknown, rest: unknown) => cb(typeof rest === 'string' ? rest : '');
            ipcRenderer.on('hiveop:bar-voice', fn);
            return () => { ipcRenderer.removeListener('hiveop:bar-voice', fn); };
          },
          // One spoken command heard on this Mac (no upload): partial words, then the final words.
          listen: (cb: (ev: { partial?: string; final?: string; error?: string }) => void) => {
            const fn = (_e: unknown, ev: unknown) => {
              const o = (ev && typeof ev === 'object' ? ev : {}) as { partial?: unknown; final?: unknown; error?: unknown };
              if (typeof o.partial === 'string') cb({ partial: o.partial });
              else if (typeof o.final === 'string') { ipcRenderer.removeListener('hiveop:bar-heard', fn); cb({ final: o.final }); }
              else if (typeof o.error === 'string') { ipcRenderer.removeListener('hiveop:bar-heard', fn); cb({ error: o.error }); }
            };
            ipcRenderer.on('hiveop:bar-heard', fn);
            ipcRenderer.send('hiveop:bar-listen');
            return {
              stop: () => ipcRenderer.send('hiveop:bar-listen-stop'),
              cancel: () => { ipcRenderer.removeListener('hiveop:bar-heard', fn); ipcRenderer.send('hiveop:bar-listen-stop'); },
            };
          },
        }) }
      : {}),
  }));
}
