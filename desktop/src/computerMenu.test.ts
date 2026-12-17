import { describe, it, expect } from 'vitest';
import { computerMenuRows, parseGrants } from './computerMenu';

describe('computerMenuRows', () => {
  it('nothing when the helper is not running (not a Mac, not built)', () => {
    expect(computerMenuRows(null)).toEqual([]);
  });
  it('asks for what is missing, shows ✓ for what is held', () => {
    expect(computerMenuRows({ screen: false, accessibility: true })).toEqual([
      { label: 'Computer control', enabled: false },
      { label: 'Let HiveOp see this Mac…', action: 'screen' },
      { label: '✓ HiveOp can use this Mac', enabled: false },
    ]);
    expect(computerMenuRows({ screen: true, accessibility: false })[1]).toEqual({ label: '✓ HiveOp can see this Mac', enabled: false });
    expect(computerMenuRows({ screen: true, accessibility: false })[2]).toEqual({ label: 'Let HiveOp use this Mac…', action: 'accessibility' });
  });
  it('every label stays short (tight copy: ≤ 6 words)', () => {
    for (const s of [{ screen: false, accessibility: false }, { screen: true, accessibility: true }]) {
      for (const r of computerMenuRows(s)) expect(r.label.replace('…', '').split(/\s+/).filter(Boolean).length).toBeLessThanOrEqual(6);
    }
  });
});

describe('parseGrants', () => {
  it('reads a helper status reply', () => {
    expect(parseGrants({ ok: true, screen: true, accessibility: false })).toEqual({ screen: true, accessibility: false });
  });
  it('anything else is unknown', () => {
    expect(parseGrants({ ok: false, reason: 'not-running' })).toBeNull();
    expect(parseGrants({ ok: true, screen: 'yes' })).toBeNull();
  });
});
