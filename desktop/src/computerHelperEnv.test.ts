import { describe, it, expect } from 'vitest';
import { helperSocketEnv, helperSocketPath } from './computerHelperHost';

describe('the managed bridge learns where the Computer Helper is (ADR-0062)', () => {
  const sock = helperSocketPath('/Users/me/Library/Application Support/HiveOp');
  it('the same socket the helper listens on', () => {
    expect(sock).toBe('/Users/me/Library/Application Support/HiveOp/helper/h.sock');
  });
  it('macOS: WENRWA_COMPUTER_HELPER_SOCKET (the CLI contract name)', () => {
    expect(helperSocketEnv('darwin', sock)).toEqual({ WENRWA_COMPUTER_HELPER_SOCKET: sock });
  });
  it('never elsewhere, never a path the CLI would refuse', () => {
    expect(helperSocketEnv('win32', sock)).toEqual({});
    expect(helperSocketEnv('darwin', null)).toEqual({});
    expect(helperSocketEnv('darwin', 'helper/h.sock')).toEqual({});
    expect(helperSocketEnv('darwin', '/' + 'x'.repeat(110))).toEqual({});
  });
});
