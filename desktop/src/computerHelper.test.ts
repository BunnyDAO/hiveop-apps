import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { EventEmitter } from 'node:events';
import { HelperClient, helperPath, createHelperSupervisor, type HelperProc } from './computerHelper';

class FakeConn extends EventEmitter {
  written: string[] = [];
  destroyed = false;
  write(s: string) { this.written.push(s); return true; }
  destroy() { this.destroyed = true; this.emit('close'); }
  /** The helper answers. */
  reply(o: object) { this.emit('data', Buffer.from(JSON.stringify(o) + '\n')); }
  lastRequest() { return JSON.parse(this.written[this.written.length - 1]); }
}

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

describe('HelperClient', () => {
  it('sends one line per request and matches the reply by id', async () => {
    const c = new FakeConn();
    const client = new HelperClient(c);
    const p = client.request('status');
    const req = c.lastRequest();
    expect(req).toMatchObject({ op: 'status' });
    expect(c.written[0].endsWith('\n')).toBe(true);
    c.reply({ id: 'other', ok: true });
    c.reply({ id: req.id, ok: true, screen: true });
    await expect(p).resolves.toEqual({ id: req.id, ok: true, screen: true });
  });

  it('carries the op arguments', () => {
    const c = new FakeConn();
    void new HelperClient(c).request('capture', { maxWidth: 960, quality: 0.5 });
    expect(c.lastRequest()).toMatchObject({ op: 'capture', maxWidth: 960, quality: 0.5 });
  });

  it('reassembles replies split across chunks, and several in one chunk', async () => {
    const c = new FakeConn();
    const client = new HelperClient(c);
    const a = client.request('status');
    const b = client.request('status');
    const [ia, ib] = c.written.map((w) => JSON.parse(w).id);
    const both = JSON.stringify({ id: ia, ok: true }) + '\n' + JSON.stringify({ id: ib, ok: false, reason: 'x' }) + '\n';
    c.emit('data', Buffer.from(both.slice(0, 10)));
    c.emit('data', Buffer.from(both.slice(10)));
    await expect(a).resolves.toMatchObject({ ok: true });
    await expect(b).resolves.toMatchObject({ reason: 'x' });
  });

  it('times out a request the helper never answers', async () => {
    const c = new FakeConn();
    const p = new HelperClient(c).request('capture', {}, 1000);
    vi.advanceTimersByTime(1001);
    await expect(p).resolves.toEqual({ ok: false, reason: 'timeout' });
  });

  it('a helper that goes away answers every pending request', async () => {
    const c = new FakeConn();
    const client = new HelperClient(c);
    const p = client.request('status');
    c.emit('close');
    await expect(p).resolves.toEqual({ ok: false, reason: 'helper-gone' });
    await expect(client.request('status')).resolves.toEqual({ ok: false, reason: 'helper-gone' });
  });

  it('ignores garbage lines', async () => {
    const c = new FakeConn();
    const client = new HelperClient(c);
    const p = client.request('status');
    c.emit('data', Buffer.from('not json\n'));
    c.reply({ id: c.lastRequest().id, ok: true });
    await expect(p).resolves.toMatchObject({ ok: true });
  });
});

describe('helperPath', () => {
  it('packaged: Contents/Helpers next to Resources', () => {
    expect(helperPath({ packaged: true, resourcesPath: '/A/HiveOp.app/Contents/Resources', appRoot: '/x' }))
      .toBe('/A/HiveOp.app/Contents/Helpers/HiveOp Computer Helper');
  });
  it('dev: the helper:build output', () => {
    expect(helperPath({ packaged: false, resourcesPath: '/r', appRoot: '/repo/desktop' }))
      .toBe('/repo/desktop/helper/dist/HiveOp Computer Helper');
  });
});

describe('createHelperSupervisor', () => {
  function rig() {
    const procs: Array<HelperProc & { exit: (c: number | null) => void; killed: boolean }> = [];
    const conns: FakeConn[] = [];
    const sup = createHelperSupervisor({
      spawn: () => {
        let onExit: (c: number | null) => void = () => {};
        const p = { killed: false, kill() { this.killed = true; }, onExit(cb: (c: number | null) => void) { onExit = cb; }, exit: (c: number | null) => onExit(c) };
        procs.push(p);
        return p;
      },
      connect: async () => { const c = new FakeConn(); conns.push(c); return c; },
      log: () => {},
    });
    return { sup, procs, conns };
  }

  it('starts the helper and serves requests through it', async () => {
    const { sup, procs, conns } = rig();
    await sup.start();
    expect(procs).toHaveLength(1);
    const p = sup.request('status');
    conns[0].reply({ id: conns[0].lastRequest().id, ok: true });
    await expect(p).resolves.toMatchObject({ ok: true });
  });

  it('answers not-running before start and after stop, and stop kills it', async () => {
    const { sup, procs } = rig();
    await expect(sup.request('status')).resolves.toEqual({ ok: false, reason: 'not-running' });
    await sup.start();
    sup.stop();
    expect(procs[0].killed).toBe(true);
    await expect(sup.request('status')).resolves.toEqual({ ok: false, reason: 'not-running' });
  });

  it('restarts a crashed helper with backoff, never after stop', async () => {
    const { sup, procs } = rig();
    await sup.start();
    procs[0].exit(1);
    expect(procs).toHaveLength(1);
    await vi.advanceTimersByTimeAsync(2000);
    expect(procs).toHaveLength(2);
    sup.stop();
    procs[1].exit(null);
    await vi.advanceTimersByTimeAsync(60_000);
    expect(procs).toHaveLength(2);
  });
});
