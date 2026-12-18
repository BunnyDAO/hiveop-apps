export interface Prefs {
  startAtLogin: boolean;
  /** The user said "Not now" to HiveOp managing their CLI bridge (dsk-12): never ask again. */
  takeoverDeclined: boolean;
  /** Listen for "HiveOp" / "Hey HiveOp" (owner 2026-12-18): off until the user turns it on. */
  wakeWord: boolean;
}

export const DEFAULT_PREFS: Prefs = { startAtLogin: true, takeoverDeclined: false, wakeWord: false };

export function parsePrefs(text: string | undefined): Prefs {
  if (!text) return { ...DEFAULT_PREFS };
  try {
    const o = JSON.parse(text) as { startAtLogin?: unknown; takeoverDeclined?: unknown; wakeWord?: unknown } | null;
    if (typeof o?.startAtLogin === 'boolean') {
      return { startAtLogin: o.startAtLogin, takeoverDeclined: o.takeoverDeclined === true, wakeWord: o.wakeWord === true };
    }
  } catch {
    /* fall through */
  }
  return { ...DEFAULT_PREFS };
}

export function serializePrefs(p: Prefs): string {
  return JSON.stringify({ startAtLogin: p.startAtLogin, takeoverDeclined: p.takeoverDeclined, wakeWord: p.wakeWord });
}
