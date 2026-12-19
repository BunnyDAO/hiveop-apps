import { describe, expect, it, vi } from 'vitest';
vi.mock('electron', () => ({ BrowserWindow: class {}, globalShortcut: {}, screen: {} }));
import { barBounds, barHeight, barUrl, pickAccelerator } from './commandBar';

describe('control bar placement', () => {
  it('centres near the top of the display under the pointer', () => {
    expect(barBounds({ x: 0, y: 25, width: 1440, height: 875 })).toEqual({ x: 490, y: 37, width: 460, height: 48 });
    expect(barBounds({ x: 1440, y: 0, width: 1920, height: 1080 })).toEqual({ x: 2170, y: 12, width: 460, height: 48 });
  });
  it('shrinks to fit a small display', () => {
    const b = barBounds({ x: 0, y: 0, width: 400, height: 200 });
    expect(b.width).toBe(368);
    expect(b.height).toBe(48);
  });
  it('loads the site /bar page', () => {
    expect(barUrl('https://app.hiveop.io/')).toBe('https://app.hiveop.io/bar');
  });
});

describe('control bar height', () => {
  it('follows the page, clamped to one line .. 420', () => {
    expect(barHeight(200)).toBe(200);
    expect(barHeight(10)).toBe(48);
    expect(barHeight(9999)).toBe(420);
    expect(barHeight('x')).toBeNull();
  });
});

describe('control bar shortcut', () => {
  it('takes ⌥Space when free', () => {
    expect(pickAccelerator(() => true)).toBe('Alt+Space');
  });
  it('falls back to ⌥⇧H when another app owns ⌥Space, else none', () => {
    expect(pickAccelerator((a) => a !== 'Alt+Space')).toBe('Alt+Shift+H');
    expect(pickAccelerator(() => false)).toBeNull();
  });
});
