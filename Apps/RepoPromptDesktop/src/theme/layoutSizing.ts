/**
 * Exact 3-column layout sizing formulas matching:
 * - `Sources/RepoPrompt/Infrastructure/UI/Components/AppSidebarSizing.swift:9-44`
 * - `Sources/RepoPrompt/Features/AgentMode/Views/AgentModeDetailWithSidebarView.swift:157-184`
 * - `Sources/RepoPrompt/Infrastructure/UI/FontPreset.swift:15-107`
 */

export type FontScalePreset = 'normal' | 'large' | 'extraLarge';

export interface FontScaleSpec {
  readonly id: FontScalePreset;
  readonly label: string;
  readonly basePx: number;
  readonly scaleFactor: number;
}

export const FONT_SCALE_PRESETS: Record<FontScalePreset, FontScaleSpec> = {
  normal: { id: 'normal', label: 'Normal (14px)', basePx: 14, scaleFactor: 1 },
  large: { id: 'large', label: 'Large (16px)', basePx: 16, scaleFactor: 16 / 14 },
  extraLarge: { id: 'extraLarge', label: 'Extra Large (18px)', basePx: 18, scaleFactor: 18 / 14 },
};

export function scaledMetric(value: number, preset: FontScalePreset): number {
  return value * FONT_SCALE_PRESETS[preset].scaleFactor;
}

export function scaledClamped(
  value: number,
  max: number,
  preset: FontScalePreset,
  min?: number,
): number {
  const scaled = scaledMetric(value, preset);
  const clampedHigh = Math.min(max, scaled);
  return min !== undefined ? Math.max(min, clampedHigh) : clampedHigh;
}

export const AGENT_SIDEBAR_BASE = {
  minWidth: 300,
  idealWidth: 340,
  maxWidth: 425,
  minimumDetailWidth: 560,
  minClampMax: 390,
  idealClampMax: 460,
  maxClampMax: 560,
} as const;

export const CONTEXT_DRAWER_BASE = {
  minWidth: 320,
  maxWidthCap: 800,
  minimumChatColumnWidth: 360,
} as const;

export interface ColumnBounds {
  readonly min: number;
  readonly ideal: number;
  readonly max: number;
}

/**
 * Computes exact sidebar bounds matching `AgentSidebarSizing` in `AppSidebarSizing.swift:15-35`.
 */
export function computeSidebarBounds(
  containerWidth: number,
  preset: FontScalePreset,
): ColumnBounds {
  const min = Math.round(
    scaledClamped(AGENT_SIDEBAR_BASE.minWidth, AGENT_SIDEBAR_BASE.minClampMax, preset),
  );
  const presetIdeal = Math.round(
    Math.max(
      min,
      scaledClamped(AGENT_SIDEBAR_BASE.idealWidth, AGENT_SIDEBAR_BASE.idealClampMax, preset),
    ),
  );
  const presetMax = Math.round(
    Math.max(
      presetIdeal,
      scaledClamped(AGENT_SIDEBAR_BASE.maxWidth, AGENT_SIDEBAR_BASE.maxClampMax, preset),
    ),
  );

  const availableForSidebar = Math.max(
    min,
    Math.round(containerWidth - AGENT_SIDEBAR_BASE.minimumDetailWidth),
  );
  const max = Math.min(presetMax, availableForSidebar);
  const ideal = Math.min(presetIdeal, max);

  return { min, ideal, max: Math.max(min, max) };
}

/**
 * Computes exact right Context Composer Inspector bounds matching `AgentContextInspectorColumnSizing`:
 * min: 320, max: max(320, min(800, detailWidth - 360)), ideal: clamp(detailWidth * 2/3, 320, max)
 */
export function computeContextDrawerBounds(detailWidth: number): ColumnBounds {
  const min = CONTEXT_DRAWER_BASE.minWidth;
  const max = Math.max(
    min,
    Math.min(
      CONTEXT_DRAWER_BASE.maxWidthCap,
      Math.round(detailWidth - CONTEXT_DRAWER_BASE.minimumChatColumnWidth),
    ),
  );
  const ideal = Math.max(min, Math.min(max, Math.round((detailWidth * 2) / 3)));
  return { min, ideal, max };
}

export function clampWidth(width: number, bounds: ColumnBounds): number {
  return Math.max(bounds.min, Math.min(bounds.max, Math.round(width)));
}
