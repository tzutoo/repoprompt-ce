/**
 * Exact 14-color WorkspaceColor palette matching `Sources/RepoPrompt/Features/Workspaces/WorkspaceColor.swift:10-94`
 * and §5.7(C) of the Desktop UI Parity specification.
 *
 * Raw IDs are an external contract (`workspace.json` key `color`); declaration order is menu order.
 */

export type WorkspaceColorId =
  | 'red'
  | 'orange'
  | 'yellow'
  | 'lime'
  | 'green'
  | 'teal'
  | 'aqua'
  | 'blue'
  | 'indigo'
  | 'violet'
  | 'magenta'
  | 'pink'
  | 'brown'
  | 'grey';

export interface WorkspaceColorSwatch {
  readonly id: WorkspaceColorId;
  readonly label: string;
  readonly lightHex: string;
  readonly darkHex: string;
}

export const WORKSPACE_COLORS: readonly WorkspaceColorSwatch[] = [
  { id: 'red', label: 'Red', lightHex: '#B83A3A', darkHex: '#E06C6C' },
  { id: 'orange', label: 'Orange', lightHex: '#C8612C', darkHex: '#E38C5A' },
  { id: 'yellow', label: 'Amber', lightHex: '#AE7D16', darkHex: '#DCB750' },
  { id: 'lime', label: 'Lime', lightHex: '#708D28', darkHex: '#A6C564' },
  { id: 'green', label: 'Green', lightHex: '#2C7D46', darkHex: '#62B678' },
  { id: 'teal', label: 'Teal', lightHex: '#177A7A', darkHex: '#49B5B0' },
  { id: 'aqua', label: 'Sky', lightHex: '#2582B8', darkHex: '#63BCE8' },
  { id: 'blue', label: 'Blue', lightHex: '#305FBD', darkHex: '#6893E6' },
  { id: 'indigo', label: 'Indigo', lightHex: '#4343A2', darkHex: '#6F76CC' },
  { id: 'violet', label: 'Violet', lightHex: '#6E49B8', darkHex: '#A485E4' },
  { id: 'magenta', label: 'Plum', lightHex: '#983A84', darkHex: '#D076BA' },
  { id: 'pink', label: 'Rose', lightHex: '#C74A6E', darkHex: '#E8839E' },
  { id: 'brown', label: 'Brown', lightHex: '#8A6246', darkHex: '#BA9476' },
  { id: 'grey', label: 'Gray', lightHex: '#70757D', darkHex: '#9A9FA8' },
] as const;

const WORKSPACE_COLOR_MAP = new Map<WorkspaceColorId, WorkspaceColorSwatch>(
  WORKSPACE_COLORS.map((swatch) => [swatch.id, swatch]),
);

export function normalizeWorkspaceColorId(raw: string | null | undefined): WorkspaceColorId | null {
  if (!raw) return null;
  const trimmed = raw.trim().toLowerCase() as WorkspaceColorId;
  return WORKSPACE_COLOR_MAP.has(trimmed) ? trimmed : null;
}

export function getWorkspaceColor(id: WorkspaceColorId | null | undefined): WorkspaceColorSwatch | null {
  if (!id) return null;
  return WORKSPACE_COLOR_MAP.get(id) ?? null;
}

export function resolveWorkspaceColorCssVar(id: WorkspaceColorId | null | undefined): string | null {
  if (!id || !WORKSPACE_COLOR_MAP.has(id)) return null;
  return `var(--rp-ws-color-${id})`;
}

export function resolveWorkspaceColorHex(
  id: WorkspaceColorId | null | undefined,
  isDark: boolean,
): string | null {
  const swatch = getWorkspaceColor(id);
  if (!swatch) return null;
  return isDark ? swatch.darkHex : swatch.lightHex;
}
