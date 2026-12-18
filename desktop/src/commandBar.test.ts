import { describe, expect, it, vi } from 'vitest';
vi.mock('electron', () => ({ BrowserWindow: class {}, globalShortcut: {}, screen: {} }));
import { barBounds, barUrl } from './commandBar';

describe('control bar placement', () => {
  it('centres near the top of the display under the pointer', () => {
    expect(barBounds({ x: 0, y: 25, width: 1440, height: 875 })).toEqual({ x: 400, y: 37, width: 640, height: 300 });
    expect(barBounds({ x: 1440, y: 0, width: 1920, height: 1080 })).toEqual({ x: 2080, y: 12, width: 640, height: 300 });
  });
  it('shrinks to fit a small display', () => {
    const b = barBounds({ x: 0, y: 0, width: 500, height: 200 });
    expect(b.width).toBe(468);
    expect(b.height).toBe(168);
  });
  it('loads the site /bar page', () => {
    expect(barUrl('https://app.hiveop.io/')).toBe('https://app.hiveop.io/bar');
  });
});
