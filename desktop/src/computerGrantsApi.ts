// `hiveopDesktop.computer.*` (cch-04, capability `computer-grants`): the site's
// Settings shows the two macOS grants the helper holds and asks for a missing one.
import type { HiveopDesktop } from './bridge';
import type { GrantName, Grants } from './computerMenu';

export interface ComputerGrantsApi {
  /** null: the helper isn't running (not built, or still starting). */
  readonly state: () => Promise<Grants | null>;
  /** Shows macOS's prompt / opens the exact Privacy pane. Only ever from a click. */
  readonly request: (grant: GrantName) => Promise<Grants | null>;
  readonly onState: (cb: (g: Grants) => void) => () => void;
}

export interface ComputerGrantsHost {
  state(): Promise<unknown>;
  request(grant: GrantName): Promise<unknown>;
  onState(cb: (v: unknown) => void): () => void;
}

export function sanitizeGrants(v: unknown): Grants | null {
  if (typeof v !== 'object' || v === null) return null;
  const o = v as Record<string, unknown>;
  return typeof o.screen === 'boolean' && typeof o.accessibility === 'boolean' ? { screen: o.screen, accessibility: o.accessibility } : null;
}

export function isGrantName(g: unknown): g is GrantName {
  return g === 'screen' || g === 'accessibility';
}

export function withComputerGrants<T extends HiveopDesktop>(base: T, host: ComputerGrantsHost | undefined): T & { readonly computer?: ComputerGrantsApi } {
  if (!host) return base;
  const computer: ComputerGrantsApi = Object.freeze({
    state: async () => sanitizeGrants(await host.state()),
    request: async (grant: GrantName) => (isGrantName(grant) ? sanitizeGrants(await host.request(grant)) : null),
    onState: (cb: (g: Grants) => void) =>
      host.onState((v) => {
        const g = sanitizeGrants(v);
        if (g) cb(g);
      }),
  });
  return Object.freeze({ ...base, capabilities: Object.freeze([...base.capabilities, 'computer-grants']), computer });
}
