// cch-04 (ADR-0062): the tray's "Computer control" rows. The helper holds the
// grants; these rows only show them and ask macOS for a missing one.
import type { HelperReply } from './computerHelper';

export type Grants = { screen: boolean; accessibility: boolean };
export type GrantName = keyof Grants;
export type ComputerRow = { label: string; enabled?: false; action?: GrantName };

export function parseGrants(r: HelperReply): Grants | null {
  if (!r.ok || typeof r.screen !== 'boolean' || typeof r.accessibility !== 'boolean') return null;
  return { screen: r.screen, accessibility: r.accessibility };
}

export function computerMenuRows(g: Grants | null): ComputerRow[] {
  if (!g) return [];
  return [
    { label: 'Computer control', enabled: false },
    g.screen ? { label: '✓ HiveOp can see this Mac', enabled: false } : { label: 'Let HiveOp see this Mac…', action: 'screen' },
    g.accessibility ? { label: '✓ HiveOp can use this Mac', enabled: false } : { label: 'Let HiveOp use this Mac…', action: 'accessibility' },
  ];
}
