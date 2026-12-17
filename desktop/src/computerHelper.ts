// HiveOp Computer Helper client (ADR-0062, cch-01). The helper is a signed
// Swift binary inside HiveOp.app that holds the Mac's Screen Recording /
// Accessibility grants; it decides nothing. This module only talks to it:
// one JSON line per request, replies matched by id. All effects are
// injected so it is tested without a helper (computerHelper.test.ts).
import path from 'node:path';
import { retryDelayMs } from './backoff';

export type HelperReply = { ok: boolean; reason?: string; [k: string]: unknown };

/** The socket, as the client needs it (a net.Socket in the app). */
export interface HelperConn {
  write(s: string): unknown;
  destroy(): void;
  on(ev: 'data', cb: (b: Buffer) => void): unknown;
  on(ev: 'close' | 'error', cb: () => void): unknown;
}

const DEFAULT_TIMEOUT_MS = 10_000;
const MAX_BUFFER = 64 * 1024 * 1024; // a 4K JPEG in base64 fits many times over

export class HelperClient {
  private seq = 0;
  private buf = '';
  private gone = false;
  private pending = new Map<string, { resolve: (r: HelperReply) => void; timer: ReturnType<typeof setTimeout> }>();

  constructor(private conn: HelperConn) {
    conn.on('data', (b: Buffer) => this.onData(b));
    conn.on('close', () => this.onGone());
    conn.on('error', () => this.onGone());
  }

  request(op: string, args: Record<string, unknown> = {}, timeoutMs = DEFAULT_TIMEOUT_MS): Promise<HelperReply> {
    if (this.gone) return Promise.resolve({ ok: false, reason: 'helper-gone' });
    const id = `r${++this.seq}`;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        resolve({ ok: false, reason: 'timeout' });
      }, timeoutMs);
      this.pending.set(id, { resolve, timer });
      this.conn.write(JSON.stringify({ ...args, id, op }) + '\n');
    });
  }

  close(): void {
    this.conn.destroy();
  }

  private onData(b: Buffer): void {
    this.buf += b.toString('utf8');
    if (this.buf.length > MAX_BUFFER) return this.conn.destroy();
    let nl: number;
    while ((nl = this.buf.indexOf('\n')) >= 0) {
      const line = this.buf.slice(0, nl);
      this.buf = this.buf.slice(nl + 1);
      let msg: HelperReply & { id?: unknown };
      try { msg = JSON.parse(line); } catch { continue; }
      const p = typeof msg.id === 'string' ? this.pending.get(msg.id) : undefined;
      if (!p) continue;
      clearTimeout(p.timer);
      this.pending.delete(msg.id as string);
      p.resolve(msg);
    }
  }

  private onGone(): void {
    if (this.gone) return;
    this.gone = true;
    for (const [, p] of this.pending) {
      clearTimeout(p.timer);
      p.resolve({ ok: false, reason: 'helper-gone' });
    }
    this.pending.clear();
  }
}

export const HELPER_NAME = 'HiveOp Computer Helper';

/** Packaged: HiveOp.app/Contents/Helpers. Dev: `npm run helper:build` output (desktop/helper/dist). */
export function helperPath(o: { packaged: boolean; resourcesPath: string; appRoot: string }): string {
  return o.packaged
    ? path.join(o.resourcesPath, '..', 'Helpers', HELPER_NAME)
    : path.join(o.appRoot, 'helper', 'dist', HELPER_NAME);
}

export interface HelperProc {
  kill(): void;
  onExit(cb: (code: number | null) => void): void;
}

export interface HelperSupervisorDeps {
  spawn(): HelperProc;
  /** Resolves once the helper's socket accepts a connection. */
  connect(): Promise<HelperConn>;
  log(msg: string): void;
}

/** One helper for the app's life: start, restart on crash (2s, 4s … 30s), stop on quit. */
export function createHelperSupervisor(deps: HelperSupervisorDeps) {
  let proc: HelperProc | null = null;
  let client: HelperClient | null = null;
  let stopped = true;
  let attempt = 0;
  let retry: ReturnType<typeof setTimeout> | null = null;

  async function launch(): Promise<void> {
    if (stopped) return;
    const mine = deps.spawn();
    proc = mine;
    mine.onExit((code) => {
      if (proc !== mine) return;
      proc = null;
      client?.close();
      client = null;
      if (stopped) return;
      const wait = retryDelayMs(attempt++);
      deps.log(`helper exited (${code}); restarting in ${wait} ms`);
      retry = setTimeout(() => { retry = null; void launch(); }, wait);
    });
    try {
      const conn = await deps.connect();
      if (proc !== mine) return conn.destroy();
      client = new HelperClient(conn);
      attempt = 0;
    } catch (e) {
      deps.log(`helper connect failed: ${String(e)}`);
      mine.kill();
    }
  }

  return {
    async start(): Promise<void> {
      if (!stopped) return;
      stopped = false;
      await launch();
    },
    stop(): void {
      stopped = true;
      if (retry) clearTimeout(retry);
      retry = null;
      client?.close();
      client = null;
      proc?.kill();
      proc = null;
    },
    request(op: string, args?: Record<string, unknown>, timeoutMs?: number): Promise<HelperReply> {
      if (!client) return Promise.resolve({ ok: false, reason: 'not-running' });
      return client.request(op, args, timeoutMs);
    },
  };
}
