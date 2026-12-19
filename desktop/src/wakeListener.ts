// The "HiveOp" / "Hey HiveOp" wake cue (owner 2026-12-18). Runs the HiveOp
// Listener binary (helper/Sources/HiveOpListener: on-device speech, its own
// identity so the Computer Helper's grants never move) while the tray toggle
// is on, and turns its JSON lines into wakes. Mac only.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

export const LISTENER_NAME = 'HiveOp Listener';

export function listenerPath(o: { packaged: boolean; resourcesPath: string; appRoot: string }): string {
  return o.packaged
    ? path.join(o.resourcesPath, '..', 'Helpers', LISTENER_NAME)
    : path.join(o.appRoot, 'helper', 'dist', LISTENER_NAME);
}

export type ListenerEvent = { kind: 'wake'; rest: string } | { kind: 'ready' } | { kind: 'error'; reason: string };

/** One stdout line → an event, or null. Pure. */
export function parseListenerLine(line: string): ListenerEvent | null {
  try {
    const o = JSON.parse(line) as { wake?: unknown; rest?: unknown; ready?: unknown; error?: unknown } | null;
    if (o?.wake === true) return { kind: 'wake', rest: typeof o.rest === 'string' ? o.rest.slice(0, 500).trim() : '' };
    if (o?.ready === true) return { kind: 'ready' };
    if (typeof o?.error === 'string') return { kind: 'error', reason: o.error.slice(0, 60) };
  } catch { /* not ours */ }
  return null;
}

/** Exit codes that mean "won't work until the user changes something": never respawn. */
export const FATAL_EXITS: ReadonlySet<number> = new Set([3, 4, 5]);

export function createWakeListener(o: {
  bin: string;
  onWake: (rest: string) => void;
  onFatal: (reason: string) => void;
  log: (m: string) => void;
  spawnFn?: typeof spawn;
}) {
  const sp = o.spawnFn ?? spawn;
  let child: ReturnType<typeof spawn> | null = null;
  let wanted = false;
  let backoff = 1000;
  let timer: NodeJS.Timeout | null = null;

  const run = (): void => {
    if (!wanted || child) return;
    if (!fs.existsSync(o.bin)) { o.log('listener not built; skipped'); return; }
    const c = sp(o.bin, [], { stdio: ['ignore', 'pipe', 'pipe'] });
    child = c;
    let buf = '';
    let lastError = '';
    c.stdout?.on('data', (b: Buffer) => {
      buf += b.toString();
      let i: number;
      while ((i = buf.indexOf('\n')) >= 0) {
        const ev = parseListenerLine(buf.slice(0, i));
        buf = buf.slice(i + 1);
        if (!ev) continue;
        if (ev.kind === 'wake') o.onWake(ev.rest);
        else if (ev.kind === 'ready') { backoff = 1000; o.log('listening for "HiveOp"'); }
        else lastError = ev.reason;
      }
    });
    c.stderr?.on('data', (b: Buffer) => o.log(`listener: ${b.toString().trim()}`));
    c.on('error', (e) => o.log(`listener spawn: ${e.message}`));
    c.on('exit', (code) => {
      child = null;
      if (!wanted) return;
      if (code !== null && FATAL_EXITS.has(code)) { o.onFatal(lastError || `exit ${code}`); return; }
      timer = setTimeout(run, backoff);
      backoff = Math.min(backoff * 2, 60_000);
    });
  };

  return {
    set(on: boolean): void {
      wanted = on;
      if (on) run();
      else {
        if (timer) clearTimeout(timer);
        timer = null;
        child?.kill();
        child = null;
      }
    },
    running: () => !!child,
  };
}

/*
 * One spoken command for the Control bar (owner 2026-12-18: "<1 sec"): the
 * Listener in `--once` mode, on-device, no upload. Partial words stream while
 * the person speaks; the final words arrive 0.6 s after they stop.
 */
export type OnceEvent = { kind: 'partial'; text: string } | { kind: 'final'; text: string } | { kind: 'error'; reason: string } | { kind: 'ready' };

/** One `--once` stdout line → an event, or null. Pure. */
export function parseOnceLine(line: string): OnceEvent | null {
  try {
    const o = JSON.parse(line) as { partial?: unknown; final?: unknown; error?: unknown; ready?: unknown } | null;
    if (typeof o?.partial === 'string') return { kind: 'partial', text: o.partial.slice(0, 1000) };
    if (typeof o?.final === 'string') return { kind: 'final', text: o.final.slice(0, 1000).trim() };
    if (typeof o?.error === 'string') return { kind: 'error', reason: o.error.slice(0, 60) };
    if (o?.ready === true) return { kind: 'ready' };
  } catch { /* not ours */ }
  return null;
}

export type OnceResult = { ok: true; text: string } | { ok: false; reason: string };

export function listenOnce(o: {
  bin: string;
  onPartial: (text: string) => void;
  log?: (m: string) => void;
  spawnFn?: typeof spawn;
}): { stop: () => void; done: Promise<OnceResult> } {
  const sp = o.spawnFn ?? spawn;
  if (!fs.existsSync(o.bin)) return { stop: () => undefined, done: Promise.resolve({ ok: false, reason: 'listener-missing' }) };
  const c = sp(o.bin, ['--once'], { stdio: ['pipe', 'pipe', 'pipe'] });
  let settle!: (r: OnceResult) => void;
  const done = new Promise<OnceResult>((res) => { settle = res; });
  let settled = false;
  const finish = (r: OnceResult): void => { if (!settled) { settled = true; settle(r); } };
  let buf = '';
  let lastError = '';
  let heard = '';
  c.stdout?.on('data', (b: Buffer) => {
    buf += b.toString();
    let i: number;
    while ((i = buf.indexOf('\n')) >= 0) {
      const ev = parseOnceLine(buf.slice(0, i));
      buf = buf.slice(i + 1);
      if (!ev) continue;
      if (ev.kind === 'partial') { heard = ev.text; o.onPartial(ev.text); }
      else if (ev.kind === 'final') finish({ ok: true, text: ev.text });
      else if (ev.kind === 'error') lastError = ev.reason;
    }
  });
  c.stderr?.on('data', (b: Buffer) => o.log?.(`listen: ${b.toString().trim()}`));
  c.on('error', (e) => finish({ ok: false, reason: `spawn: ${e.message}`.slice(0, 60) }));
  c.on('exit', (code) => finish(code === 0 ? { ok: true, text: heard.trim() } : { ok: false, reason: lastError || `exit ${code}` }));
  return {
    stop: () => { try { c.stdin?.end(); } catch { /* gone */ } },
    done,
  };
}
