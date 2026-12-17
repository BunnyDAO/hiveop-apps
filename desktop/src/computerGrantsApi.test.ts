import { describe, it, expect, vi } from 'vitest';
import { buildBridge } from './bridge';
import { sanitizeGrants, withComputerGrants } from './computerGrantsApi';

const host = (state: unknown) => ({
  state: vi.fn(async () => state),
  request: vi.fn(async () => state),
  onState: vi.fn((cb: (v: unknown) => void) => {
    cb({ screen: 'yes' });
    cb(state);
    return () => undefined;
  }),
});

describe('computer-grants', () => {
  it('no host, no capability (Windows, Linux)', () => {
    const d = withComputerGrants(buildBridge('0.1.8'), undefined);
    expect(d.capabilities).not.toContain('computer-grants');
    expect((d as { computer?: unknown }).computer).toBeUndefined();
  });
  it('the site sees only two booleans', async () => {
    const h = host({ screen: true, accessibility: false, extra: 'x', ok: true });
    const d = withComputerGrants(buildBridge('0.1.8'), h);
    expect(d.capabilities).toContain('computer-grants');
    expect(await d.computer!.state()).toEqual({ screen: true, accessibility: false });
    const seen: unknown[] = [];
    d.computer!.onState((g) => seen.push(g));
    expect(seen).toEqual([{ screen: true, accessibility: false }]);
  });
  it('only the two grants can be requested', async () => {
    const h = host({ screen: true, accessibility: true });
    const d = withComputerGrants(buildBridge('0.1.8'), h);
    expect(await d.computer!.request('accessibility')).toEqual({ screen: true, accessibility: true });
    expect(await d.computer!.request('microphone' as never)).toBeNull();
    expect(h.request).toHaveBeenCalledTimes(1);
  });
  it('helper not running → null', () => {
    expect(sanitizeGrants({ ok: false, reason: 'not-running' })).toBeNull();
    expect(sanitizeGrants(null)).toBeNull();
  });
});
