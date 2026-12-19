import { describe, expect, it } from 'vitest';
import { EventEmitter } from 'node:events';
import { parseListenerLine, FATAL_EXITS } from './wakeListener';

describe('wake listener lines', () => {
  it('a wake carries the words after the cue', () => {
    expect(parseListenerLine('{"wake":true,"rest":" open Chrome "}')).toEqual({ kind: 'wake', rest: 'open Chrome' });
    expect(parseListenerLine('{"wake":true,"rest":""}')).toEqual({ kind: 'wake', rest: '' });
  });
  it('ready, errors, and noise', () => {
    expect(parseListenerLine('{"ready":true,"onDevice":true}')).toEqual({ kind: 'ready' });
    expect(parseListenerLine('{"error":"speech-denied"}')).toEqual({ kind: 'error', reason: 'speech-denied' });
    expect(parseListenerLine('garbage')).toBeNull();
    expect(parseListenerLine('{"wake":"yes"}')).toBeNull();
  });
  it('denied / unavailable / no mic are never respawned', () => {
    expect([3, 4, 5].every((c) => FATAL_EXITS.has(c))).toBe(true);
    expect(FATAL_EXITS.has(1)).toBe(false);
  });
});

describe('listenOnce — one command heard on this Mac', () => {
  it('parses partial / final / error lines', async () => {
    const { parseOnceLine } = await import('./wakeListener');
    expect(parseOnceLine('{"partial":"open chr"}')).toEqual({ kind: 'partial', text: 'open chr' });
    expect(parseOnceLine('{"final":" open chrome "}')).toEqual({ kind: 'final', text: 'open chrome' });
    expect(parseOnceLine('{"error":"speech-denied"}')).toEqual({ kind: 'error', reason: 'speech-denied' });
    expect(parseOnceLine('nope')).toBeNull();
  });

  it('streams partials, resolves with the final words; stop closes stdin', async () => {
    const { listenOnce } = await import('./wakeListener');
    const fs = await import('node:fs');
    const os = await import('node:os');
    const path = await import('node:path');
    const bin = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'lo-')), 'L');
    fs.writeFileSync(bin, '');
    const child = new EventEmitter() as EventEmitter & { stdout: EventEmitter; stderr: EventEmitter; stdin: { end: () => void } };
    child.stdout = new EventEmitter();
    child.stderr = new EventEmitter();
    let ended = false;
    child.stdin = { end: () => { ended = true; } };
    const args: string[][] = [];
    const spawnFn = ((_b: string, a: string[]) => { args.push(a); return child; }) as never;
    const partials: string[] = [];
    const h = listenOnce({ bin, onPartial: (t) => partials.push(t), spawnFn });
    expect(args[0]).toEqual(['--once']);
    child.stdout.emit('data', Buffer.from('{"ready":true}\n{"partial":"open"}\n{"partial":"open chrome"}\n'));
    h.stop();
    expect(ended).toBe(true);
    child.stdout.emit('data', Buffer.from('{"final":"open chrome"}\n'));
    await expect(h.done).resolves.toEqual({ ok: true, text: 'open chrome' });
    expect(partials).toEqual(['open', 'open chrome']);
  });

  it('a missing listener says so (the bar falls back to the server mic)', async () => {
    const { listenOnce } = await import('./wakeListener');
    await expect(listenOnce({ bin: '/nope/L', onPartial: () => undefined }).done).resolves.toEqual({ ok: false, reason: 'listener-missing' });
  });
});
