import { describe, expect, it } from 'vitest';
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
