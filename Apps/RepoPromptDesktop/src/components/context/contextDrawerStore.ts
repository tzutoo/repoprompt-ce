import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { create } from 'zustand';
import type {
  DaemonTreeEntry,
  DaemonVCSStatusResponse,
} from '../../protocol/daemonClient';
import {
  basenameOfPath,
  useWorkbenchStore,
} from '../../store/workbenchStore';

export type SelectionsSubtab = 'files' | 'codemaps';
export type SelectionSortOption = 'tokensDesc' | 'tokensAsc' | 'nameAsc' | 'nameDesc';
export type FileSelectionMode = 'full' | 'slice' | 'codemap' | 'autoMap';
export type CheckboxState = 'unchecked' | 'indeterminate' | 'checked';

export type CopyPresetId = 'standard' | 'plan' | 'review' | 'manual' | string;
export type FileTreeOption = 'none' | 'selected' | 'full' | 'compact';
export type CodeMapOption = 'none' | 'auto' | 'selected' | 'all';
export type GitDiffScope = 'none' | 'selected' | 'all';

export interface LineSliceRange {
  id: string;
  startLine: number;
  endLine: number;
}

export interface SliceValidationResult {
  valid: boolean;
  error?: string;
  normalized?: { startLine: number; endLine: number };
}

export interface SelectedFileItem {
  relativePath: string;
  name: string;
  directoryPath: string | null;
  rootName: string;
  showRootPill: boolean;
  mode: FileSelectionMode;
  slices: LineSliceRange[];
  rawTokens: number;
  estimatedTokens: number;
  estimatedLines: number;
  contextPercent: number;
}

export interface WorkspaceTreeNode {
  id: string;
  name: string;
  relativePath: string;
  isDirectory: boolean;
  sizeBytes: number;
  estimatedTokens: number;
  totalTokens: number;
  descendantFilePaths: string[];
  children: WorkspaceTreeNode[];
  rootLabel: string;
}

export interface TokenBudgetBreakdown {
  filesTokens: number;
  codemapTokens: number;
  promptTokens: number;
  gitDiffTokens: number;
  totalTokens: number;
  contextWindowTokens: number | null;
  usedPercent: number | null;
  fileCount: number;
  codemapCount: number;
}

export interface CopyPresetDefinition {
  id: CopyPresetId;
  label: string;
  description: string;
  fileTree: FileTreeOption;
  codeMap: CodeMapOption;
  gitDiff: GitDiffScope;
  exportFormat: 'xml' | 'markdown';
  defaultPromptIds?: string[];
  builtIn?: boolean;
}

export interface StoredPrompt {
  id: string;
  title: string;
  content: string;
  builtIn?: boolean;
  updatedAtISO: string;
}

export interface ContextBuilderLogRow {
  id: string;
  timestampISO: string;
  kind: 'scan' | 'tool' | 'budget' | 'info' | 'done' | 'error';
  title: string;
  detail?: string;
}

export interface ContextBuilderClarification {
  id: string;
  question: string;
  options: string[];
  selectedOption: string | null;
  customAnswer: string;
  status: 'pending' | 'answered' | 'skipped';
}

export interface ContextBuilderRunState {
  status: 'idle' | 'running' | 'clarifying' | 'ready' | 'stopped' | 'error';
  providerId: string;
  modelId: string;
  instructions: string;
  autoFollowUp: boolean;
  filesScanned: number;
  totalFiles: number;
  tokenBudgetUsed: number;
  tokenBudgetLimit: number;
  matchedPaths: string[];
  logs: ContextBuilderLogRow[];
  clarification: ContextBuilderClarification | null;
  generatedPlan: string;
  errorMessage: string | null;
}

export const BUILT_IN_COPY_PRESETS: readonly CopyPresetDefinition[] = [
  {
    id: 'standard',
    label: 'Standard',
    description: 'Balanced copy context for everyday coding tasks.',
    fileTree: 'selected',
    codeMap: 'auto',
    gitDiff: 'none',
    exportFormat: 'xml',
    builtIn: true,
  },
  {
    id: 'plan',
    label: 'Plan · Architect',
    description: 'Architectural planning handoff with Architect stored prompt and full code map.',
    fileTree: 'full',
    codeMap: 'auto',
    gitDiff: 'none',
    exportFormat: 'xml',
    defaultPromptIds: ['builtin-architect'],
    builtIn: true,
  },
  {
    id: 'review',
    label: 'Review',
    description: 'Code review handoff with selected git diff and review checklist prompt.',
    fileTree: 'selected',
    codeMap: 'selected',
    gitDiff: 'selected',
    exportFormat: 'markdown',
    defaultPromptIds: ['builtin-review'],
    builtIn: true,
  },
  {
    id: 'manual',
    label: 'Manual',
    description: 'Use the current manual File Tree, Code Map, Git, and Prompt controls.',
    fileTree: 'selected',
    codeMap: 'none',
    gitDiff: 'none',
    exportFormat: 'xml',
    builtIn: true,
  },
];

export const BUILT_IN_STORED_PROMPTS: readonly StoredPrompt[] = [
  {
    id: 'builtin-architect',
    title: 'Architect Plan',
    content:
      'Analyze the selected files and propose a clear, staged implementation plan covering architecture, edge cases, state invariants, and verification tests before editing code.',
    builtIn: true,
    updatedAtISO: '2026-01-01T00:00:00.000Z',
  },
  {
    id: 'builtin-review',
    title: 'Code Review',
    content:
      'Review the changes for correctness, concurrency safety, security regressions, performance bottlenecks, and missing test coverage. Prioritize actionable findings with exact file/line references.',
    builtIn: true,
    updatedAtISO: '2026-01-01T00:00:00.000Z',
  },
  {
    id: 'builtin-bug-triage',
    title: 'Root-Cause Triage',
    content:
      'Identify the root cause of the issue using direct evidence from the provided files, list concrete reproduction steps, and outline the minimal safe fix.',
    builtIn: true,
    updatedAtISO: '2026-01-01T00:00:00.000Z',
  },
];

const STORAGE_KEYS = {
  storedPrompts: 'rpce.desktop.contextDrawer.storedPrompts.v1',
  customPresets: 'rpce.desktop.contextDrawer.customPresets.v1',
} as const;

function readStorage<T>(key: string, fallback: T): T {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return fallback;
    const raw = window.localStorage.getItem(key);
    if (!raw) return fallback;
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

function writeStorage<T>(key: string, value: T): void {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return;
    window.localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // Ignore storage restrictions in tests/private mode.
  }
}

// ============================================================================
// Pure Domain Helpers (Tested in src/__tests__/contextDrawer.test.ts)
// ============================================================================

export function formatCompactTokens(count: number): string {
  const safe = Math.max(0, Math.round(count));
  if (safe >= 1_000_000) {
    return `${(safe / 1_000_000).toFixed(1)}M`;
  }
  if (safe >= 1000) {
    return `${(safe / 1000).toFixed(1)}K`;
  }
  return `${safe}`;
}

export function estimateLinesFromBytes(sizeBytes: number, fallbackTokens = 0): number {
  if (sizeBytes > 0) {
    return Math.max(1, Math.round(sizeBytes / 34));
  }
  if (fallbackTokens > 0) {
    return Math.max(1, Math.round(fallbackTokens / 9));
  }
  return 1;
}

export function validateSliceRange(
  startLine: number,
  endLine: number,
  maxLine?: number,
): SliceValidationResult {
  if (!Number.isFinite(startLine) || !Number.isFinite(endLine)) {
    return { valid: false, error: 'Enter valid start and end line numbers.' };
  }
  const start = Math.floor(startLine);
  const end = Math.floor(endLine);
  if (start < 1) {
    return { valid: false, error: 'Start line must be at least 1.' };
  }
  if (end < start) {
    return { valid: false, error: 'End line must be greater than or equal to start line.' };
  }
  if (maxLine !== undefined && maxLine > 0 && start > maxLine) {
    return { valid: false, error: `Start line exceeds file length (${maxLine} lines).` };
  }
  const clampedEnd = maxLine !== undefined && maxLine > 0 ? Math.min(end, maxLine) : end;
  return {
    valid: true,
    normalized: { startLine: start, endLine: clampedEnd },
  };
}

export function formatSliceRange(range: Pick<LineSliceRange, 'startLine' | 'endLine'>): string {
  return range.startLine === range.endLine
    ? `L${range.startLine}`
    : `L${range.startLine}–${range.endLine}`;
}

export function formatSliceRangesBadge(
  slices: readonly Pick<LineSliceRange, 'startLine' | 'endLine'>[],
  compact = true,
): string | null {
  if (slices.length === 0) return null;
  const sorted = [...slices].sort((a, b) => a.startLine - b.startLine || a.endLine - b.endLine);
  if (compact && sorted.length > 1) {
    return `${formatSliceRange(sorted[0])} +${sorted.length - 1}`;
  }
  return sorted.map(formatSliceRange).join(', ');
}

export function computeSlicedLineCount(
  slices: readonly Pick<LineSliceRange, 'startLine' | 'endLine'>[],
): number {
  if (slices.length === 0) return 0;
  const sorted = [...slices].sort((a, b) => a.startLine - b.startLine || a.endLine - b.endLine);
  const merged: Array<{ start: number; end: number }> = [];
  for (const s of sorted) {
    const start = Math.max(1, Math.floor(s.startLine));
    const end = Math.max(start, Math.floor(s.endLine));
    const last = merged[merged.length - 1];
    if (last && start <= last.end + 1) {
      last.end = Math.max(last.end, end);
    } else {
      merged.push({ start, end });
    }
  }
  return merged.reduce((sum, seg) => sum + (seg.end - seg.start + 1), 0);
}

export function computeEffectiveTokensForFile(
  rawTokens: number,
  mode: FileSelectionMode,
  slices: readonly Pick<LineSliceRange, 'startLine' | 'endLine'>[],
  estimatedTotalLines: number,
): number {
  const safeRaw = Math.max(0, rawTokens);
  if (mode === 'codemap' || mode === 'autoMap') {
    return Math.max(1, Math.round(safeRaw * 0.18));
  }
  if (slices.length > 0 && estimatedTotalLines > 0) {
    const slicedLines = computeSlicedLineCount(slices);
    const ratio = Math.min(1, Math.max(0.02, slicedLines / estimatedTotalLines));
    return Math.max(1, Math.round(safeRaw * ratio));
  }
  return safeRaw;
}

export function extractSlicedContent(
  fullContent: string,
  slices: readonly Pick<LineSliceRange, 'startLine' | 'endLine'>[],
): string {
  if (slices.length === 0) return fullContent;
  const lines = fullContent.split('\n');
  const sorted = [...slices].sort((a, b) => a.startLine - b.startLine || a.endLine - b.endLine);
  return sorted
    .map((slice) => {
      const startIdx = Math.max(0, slice.startLine - 1);
      const endIdx = Math.min(lines.length, slice.endLine);
      const header = `// --- Lines ${slice.startLine}–${Math.min(lines.length, slice.endLine)} ---`;
      return `${header}\n${lines.slice(startIdx, endIdx).join('\n')}`;
    })
    .join('\n\n');
}

export function extractCodeMapOutline(content: string, filePath: string): string {
  const lines = content.split('\n');
  const outline: string[] = [];
  const pattern =
    /^\s*(export\s+)?(default\s+)?(async\s+)?(function|class|interface|type|enum|const\s+\w+\s*=\s*(\(|async\s*\()|struct|protocol|actor|func|pub\s+(fn|struct|enum|trait|mod)|fn\s+|def\s+|class\s+)/;

  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    if (pattern.test(line)) {
      outline.push(`${String(i + 1).padStart(4, ' ')} │ ${line.trimEnd()}`);
    }
  }
  if (outline.length === 0) {
    return `// CodeMap outline for ${filePath}\n// (${lines.length} lines — no top-level symbols detected in local preview)`;
  }
  return `// CodeMap outline for ${filePath} (${outline.length} symbols / ${lines.length} lines)\n\n${outline.join('\n')}`;
}

export function splitParentDirectory(relativePath: string): {
  name: string;
  directoryPath: string | null;
} {
  const normalized = relativePath.replace(/\\/g, '/').replace(/^\/+/, '');
  const idx = normalized.lastIndexOf('/');
  if (idx === -1) {
    return { name: normalized, directoryPath: null };
  }
  return {
    name: normalized.slice(idx + 1),
    directoryPath: normalized.slice(0, idx) || null,
  };
}

export function inferRootLabelForPath(
  relativePath: string,
  rootPaths: readonly string[],
): { rootName: string; showRootPill: boolean } {
  const normalized = relativePath.replace(/\\/g, '/').replace(/^\/+/, '');
  const rootNames = rootPaths.map((p) => basenameOfPath(p));
  if (rootNames.length <= 1) {
    return {
      rootName: rootNames[0] ?? 'Workspace',
      showRootPill: false,
    };
  }
  const firstSegment = normalized.split('/')[0];
  const matchedRoot = rootNames.find(
    (name) => name.toLowerCase() === firstSegment.toLowerCase(),
  );
  return {
    rootName: matchedRoot ?? rootNames[0],
    showRootPill: true,
  };
}

export function sortSelectedItems(
  items: readonly SelectedFileItem[],
  sortOption: SelectionSortOption,
): SelectedFileItem[] {
  const copy = [...items];
  copy.sort((a, b) => {
    switch (sortOption) {
      case 'tokensDesc':
        if (b.estimatedTokens !== a.estimatedTokens) {
          return b.estimatedTokens - a.estimatedTokens;
        }
        return a.relativePath.localeCompare(b.relativePath, undefined, { sensitivity: 'base' });
      case 'tokensAsc':
        if (a.estimatedTokens !== b.estimatedTokens) {
          return a.estimatedTokens - b.estimatedTokens;
        }
        return a.relativePath.localeCompare(b.relativePath, undefined, { sensitivity: 'base' });
      case 'nameAsc': {
        const nameCmp = a.name.localeCompare(b.name, undefined, { sensitivity: 'base' });
        if (nameCmp !== 0) return nameCmp;
        return a.relativePath.localeCompare(b.relativePath, undefined, { sensitivity: 'base' });
      }
      case 'nameDesc': {
        const nameCmp = b.name.localeCompare(a.name, undefined, { sensitivity: 'base' });
        if (nameCmp !== 0) return nameCmp;
        return b.relativePath.localeCompare(a.relativePath, undefined, { sensitivity: 'base' });
      }
    }
  });
  return copy;
}

export function computeFolderCheckboxState(
  descendantFilePaths: readonly string[],
  selectedSet: ReadonlySet<string>,
): CheckboxState {
  if (descendantFilePaths.length === 0) return 'unchecked';
  let selectedCount = 0;
  for (const path of descendantFilePaths) {
    if (selectedSet.has(path)) {
      selectedCount += 1;
    }
  }
  if (selectedCount === 0) return 'unchecked';
  if (selectedCount === descendantFilePaths.length) return 'checked';
  return 'indeterminate';
}

export function buildWorkspaceFileTree(
  entries: readonly DaemonTreeEntry[],
  options?: {
    rootPaths?: readonly string[];
    scopeRootLabel?: string | null;
    query?: string;
  },
): WorkspaceTreeNode[] {
  const rootPaths = options?.rootPaths ?? [];
  const scopeRootLabel = options?.scopeRootLabel ?? null;
  const trimmedQuery = (options?.query ?? '').trim().toLowerCase();

  const fileEntries = entries.filter((entry) => !entry.isDirectory);
  const filteredFiles = fileEntries.filter((entry) => {
    const normalizedPath = entry.relativePath.replace(/\\/g, '/').replace(/^\/+/, '');
    const { rootName } = inferRootLabelForPath(normalizedPath, rootPaths);
    if (scopeRootLabel && rootName.toLowerCase() !== scopeRootLabel.toLowerCase()) {
      return false;
    }
    if (!trimmedQuery) return true;
    return (
      normalizedPath.toLowerCase().includes(trimmedQuery) ||
      entry.name.toLowerCase().includes(trimmedQuery) ||
      fuzzySubsequenceMatch(trimmedQuery, normalizedPath.toLowerCase())
    );
  });

  const rootChildrenMap = new Map<string, WorkspaceTreeNode>();
  const nodeByPath = new Map<string, WorkspaceTreeNode>();

  const getOrCreateFolder = (folderPath: string, rootLabel: string): WorkspaceTreeNode => {
    const existing = nodeByPath.get(`dir:${folderPath}`);
    if (existing) return existing;

    const segments = folderPath.split('/');
    const name = segments[segments.length - 1];
    const folderNode: WorkspaceTreeNode = {
      id: `dir:${folderPath}`,
      name,
      relativePath: folderPath,
      isDirectory: true,
      sizeBytes: 0,
      estimatedTokens: 0,
      totalTokens: 0,
      descendantFilePaths: [],
      children: [],
      rootLabel,
    };
    nodeByPath.set(folderNode.id, folderNode);

    if (segments.length === 1) {
      rootChildrenMap.set(folderNode.id, folderNode);
    } else {
      const parentPath = segments.slice(0, -1).join('/');
      const parent = getOrCreateFolder(parentPath, rootLabel);
      parent.children.push(folderNode);
    }
    return folderNode;
  };

  for (const entry of filteredFiles) {
    const normalizedPath = entry.relativePath.replace(/\\/g, '/').replace(/^\/+/, '');
    const segments = normalizedPath.split('/').filter(Boolean);
    if (segments.length === 0) continue;

    const { rootName } = inferRootLabelForPath(normalizedPath, rootPaths);
    const fileNode: WorkspaceTreeNode = {
      id: `file:${entry.relativePath}`,
      name: entry.name || segments[segments.length - 1],
      relativePath: entry.relativePath,
      isDirectory: false,
      sizeBytes: entry.sizeBytes,
      estimatedTokens: entry.estimatedTokens,
      totalTokens: entry.estimatedTokens,
      descendantFilePaths: [entry.relativePath],
      children: [],
      rootLabel: rootName,
    };

    if (segments.length === 1) {
      rootChildrenMap.set(fileNode.id, fileNode);
    } else {
      const parentPath = segments.slice(0, -1).join('/');
      const parent = getOrCreateFolder(parentPath, rootName);
      parent.children.push(fileNode);
    }
  }

  const finalizeNode = (node: WorkspaceTreeNode): void => {
    if (!node.isDirectory) return;
    const descendants: string[] = [];
    let tokenSum = 0;

    for (const child of node.children) {
      finalizeNode(child);
      if (child.isDirectory) {
        descendants.push(...child.descendantFilePaths);
        tokenSum += child.totalTokens;
      } else {
        descendants.push(child.relativePath);
        tokenSum += child.estimatedTokens;
      }
    }

    node.children.sort((a, b) => {
      if (a.isDirectory !== b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.localeCompare(b.name, undefined, { sensitivity: 'base' });
    });
    node.descendantFilePaths = descendants;
    node.totalTokens = tokenSum;
  };

  const roots = Array.from(rootChildrenMap.values());
  for (const root of roots) {
    finalizeNode(root);
  }
  roots.sort((a, b) => {
    if (a.isDirectory !== b.isDirectory) return a.isDirectory ? -1 : 1;
    return a.name.localeCompare(b.name, undefined, { sensitivity: 'base' });
  });
  return roots;
}

export function fuzzySubsequenceMatch(needle: string, haystack: string): boolean {
  if (!needle) return true;
  let ni = 0;
  for (let hi = 0; hi < haystack.length && ni < needle.length; hi += 1) {
    if (haystack[hi] === needle[ni]) {
      ni += 1;
    }
  }
  return ni === needle.length;
}

export function estimateTextTokens(text: string): number {
  const trimmed = text.trim();
  if (!trimmed) return 0;
  return Math.max(1, Math.ceil(trimmed.length / 4));
}

export function estimateGitDiffTokens(
  vcsStatus: DaemonVCSStatusResponse | null,
  gitDiffScope: GitDiffScope,
  selectedDiffPaths: readonly string[],
): number {
  if (!vcsStatus || !vcsStatus.isGitRepo || gitDiffScope === 'none') {
    return 0;
  }
  const entries = vcsStatus.entries;
  if (entries.length === 0) return 0;
  const activeEntries =
    gitDiffScope === 'all'
      ? entries
      : entries.filter((e) => selectedDiffPaths.includes(e.path));
  // Estimate ~180 tokens per changed file until daemon v2 returns exact patch byte counts.
  return activeEntries.length * 180;
}

export function getContextWindowForModel(providerId: string, modelId: string): number {
  const combined = `${providerId} ${modelId}`.toLowerCase();
  if (combined.includes('gemini-2.5')) return 1_000_000;
  if (combined.includes('claude')) return 200_000;
  if (combined.includes('gpt-5') || combined.includes('codex')) return 256_000;
  if (combined.includes('grok')) return 256_000;
  return 200_000;
}

export function computeTokenBudgetBreakdown(params: {
  tree: readonly DaemonTreeEntry[];
  selectedPaths: readonly string[];
  fileModes: Readonly<Record<string, FileSelectionMode>>;
  fileSlices: Readonly<Record<string, LineSliceRange[]>>;
  promptText: string;
  activeStoredPrompts: readonly StoredPrompt[];
  vcsStatus: DaemonVCSStatusResponse | null;
  gitDiffScope: GitDiffScope;
  gitSelectedDiffPaths: readonly string[];
  contextWindowTokens: number | null;
}): TokenBudgetBreakdown {
  const entryMap = new Map<string, DaemonTreeEntry>();
  for (const entry of params.tree) {
    if (!entry.isDirectory) {
      entryMap.set(entry.relativePath, entry);
    }
  }

  let filesTokens = 0;
  let codemapTokens = 0;
  let fileCount = 0;
  let codemapCount = 0;

  for (const path of params.selectedPaths) {
    const entry = entryMap.get(path);
    const rawTokens = entry?.estimatedTokens ?? 0;
    const estLines = estimateLinesFromBytes(entry?.sizeBytes ?? 0, rawTokens);
    const slices = params.fileSlices[path] ?? [];
    const configuredMode = params.fileModes[path];
    const effectiveMode: FileSelectionMode =
      configuredMode === 'codemap' || configuredMode === 'autoMap'
        ? configuredMode
        : slices.length > 0
          ? 'slice'
          : 'full';

    const effectiveTokens = computeEffectiveTokensForFile(
      rawTokens,
      effectiveMode,
      slices,
      estLines,
    );

    if (effectiveMode === 'codemap' || effectiveMode === 'autoMap') {
      codemapTokens += effectiveTokens;
      codemapCount += 1;
    } else {
      filesTokens += effectiveTokens;
      fileCount += 1;
    }
  }

  const storedPromptText = params.activeStoredPrompts.map((p) => p.content).join('\n\n');
  const promptTokens =
    estimateTextTokens(params.promptText) + estimateTextTokens(storedPromptText);
  const gitDiffTokens = estimateGitDiffTokens(
    params.vcsStatus,
    params.gitDiffScope,
    params.gitSelectedDiffPaths,
  );
  const totalTokens = filesTokens + codemapTokens + promptTokens + gitDiffTokens;
  const usedPercent =
    params.contextWindowTokens && params.contextWindowTokens > 0
      ? Math.min(100, Math.max(0, (totalTokens / params.contextWindowTokens) * 100))
      : null;

  return {
    filesTokens,
    codemapTokens,
    promptTokens,
    gitDiffTokens,
    totalTokens,
    contextWindowTokens: params.contextWindowTokens,
    usedPercent,
    fileCount,
    codemapCount,
  };
}

export function buildSelectedFileItems(params: {
  tree: readonly DaemonTreeEntry[];
  selectedPaths: readonly string[];
  fileModes: Readonly<Record<string, FileSelectionMode>>;
  fileSlices: Readonly<Record<string, LineSliceRange[]>>;
  rootPaths: readonly string[];
}): SelectedFileItem[] {
  const entryMap = new Map<string, DaemonTreeEntry>();
  for (const entry of params.tree) {
    if (!entry.isDirectory) {
      entryMap.set(entry.relativePath, entry);
    }
  }

  const draftItems = params.selectedPaths.map((relativePath) => {
    const entry = entryMap.get(relativePath);
    const { name, directoryPath } = splitParentDirectory(relativePath);
    const { rootName, showRootPill } = inferRootLabelForPath(relativePath, params.rootPaths);
    const rawTokens = entry?.estimatedTokens ?? 0;
    const totalLines = estimateLinesFromBytes(entry?.sizeBytes ?? 0, rawTokens);
    const slices = params.fileSlices[relativePath] ?? [];
    const configuredMode = params.fileModes[relativePath];
    const mode: FileSelectionMode =
      configuredMode === 'codemap' || configuredMode === 'autoMap'
        ? configuredMode
        : slices.length > 0
          ? 'slice'
          : 'full';
    const estimatedTokens = computeEffectiveTokensForFile(rawTokens, mode, slices, totalLines);
    const estimatedLines =
      slices.length > 0 && mode === 'slice' ? computeSlicedLineCount(slices) : totalLines;

    return {
      relativePath,
      name,
      directoryPath,
      rootName,
      showRootPill,
      mode,
      slices,
      rawTokens,
      estimatedTokens,
      estimatedLines,
      contextPercent: 0,
    };
  });

  const totalSelectedTokens = draftItems.reduce((sum, item) => sum + item.estimatedTokens, 0);
  return draftItems.map((item) => ({
    ...item,
    contextPercent: totalSelectedTokens > 0 ? item.estimatedTokens / totalSelectedTokens : 0,
  }));
}

/**
 * Batch-updates workspace file selections cleanly using the single-RPC `client.setSelection`
 * while keeping `useWorkbenchStore` synchronized without modifying `workbenchStore.ts`.
 */
export async function applyBatchSelection(nextPaths: string[]): Promise<void> {
  const deduped = Array.from(new Set(nextPaths));
  const state = useWorkbenchStore.getState();
  try {
    if (state.workspace) {
      await state.client.setSelection(deduped);
    }
    useWorkbenchStore.setState({ selectedPaths: deduped, error: null });
    if (state.workspace) {
      await useWorkbenchStore.getState().refreshExport();
    }
  } catch (err) {
    useWorkbenchStore.setState({
      error: err instanceof Error ? err.message : String(err),
    });
  }
}

export async function copyTextToClipboard(text: string): Promise<boolean> {
  try {
    await writeText(text);
    return true;
  } catch {
    try {
      if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(text);
        return true;
      }
    } catch {
      // Fallback below
    }
  }
  return false;
}

// ============================================================================
// Context Drawer Local Store (UI-3 Scoped)
// ============================================================================

export interface ContextDrawerState {
  // Selections tab state
  selectionsSubtab: SelectionsSubtab;
  selectionsFilter: string;
  selectionSort: SelectionSortOption;
  browseOpen: boolean;
  browseCodemapMode: boolean;
  browseScopeRoot: string | null;
  fileModes: Record<string, FileSelectionMode>;
  fileSlices: Record<string, LineSliceRange[]>;

  // Prompt tab state
  activePresetId: CopyPresetId;
  customPresets: CopyPresetDefinition[];
  storedPrompts: StoredPrompt[];
  activeStoredPromptIds: string[];
  fileTreeOption: FileTreeOption;
  codeMapOption: CodeMapOption;
  gitDiffScope: GitDiffScope;
  gitCompareRef: string;
  gitSelectedRoot: string | null;
  gitSelectedDiffPaths: string[];

  // Context Builder tab state
  builder: ContextBuilderRunState;

  // Actions — Selections
  setSelectionsSubtab: (tab: SelectionsSubtab) => void;
  setSelectionsFilter: (filter: string) => void;
  setSelectionSort: (sort: SelectionSortOption) => void;
  setBrowseOpen: (open: boolean) => void;
  setBrowseCodemapMode: (enabled: boolean) => void;
  setBrowseScopeRoot: (rootLabel: string | null) => void;
  setFileMode: (relativePath: string, mode: FileSelectionMode) => void;
  addFileSlice: (relativePath: string, startLine: number, endLine: number, maxLine?: number) => SliceValidationResult;
  removeFileSlice: (relativePath: string, sliceId: string) => void;
  clearFileSlices: (relativePath: string) => void;
  clearAllSelectionOverrides: () => void;

  // Actions — Prompt & Export
  selectCopyPreset: (presetId: CopyPresetId) => void;
  addCustomPreset: (preset: Omit<CopyPresetDefinition, 'id' | 'builtIn'>) => CopyPresetDefinition;
  setFileTreeOption: (opt: FileTreeOption) => void;
  setCodeMapOption: (opt: CodeMapOption) => void;
  setGitDiffScope: (scope: GitDiffScope) => void;
  setGitCompareRef: (ref: string) => void;
  setGitSelectedRoot: (root: string | null) => void;
  toggleGitDiffFile: (path: string) => void;
  setGitSelectedDiffPaths: (paths: string[]) => void;
  saveStoredPrompt: (title: string, content: string) => StoredPrompt;
  deleteStoredPrompt: (id: string) => void;
  toggleActiveStoredPrompt: (id: string) => void;
  getAllPresets: () => CopyPresetDefinition[];

  // Actions — Context Builder
  setBuilderProvider: (providerId: string, modelId?: string) => void;
  setBuilderModel: (modelId: string) => void;
  setBuilderInstructions: (instructions: string) => void;
  setBuilderAutoFollowUp: (enabled: boolean) => void;
  startBuilderRun: () => Promise<void>;
  stopBuilderRun: () => void;
  answerBuilderClarification: (option: string | null, customAnswer: string) => Promise<void>;
  skipBuilderClarification: () => Promise<void>;
  resetBuilderRun: () => void;
}

const initialCustomPrompts = readStorage<StoredPrompt[]>(STORAGE_KEYS.storedPrompts, []);
const initialCustomPresets = readStorage<CopyPresetDefinition[]>(STORAGE_KEYS.customPresets, []);

let activeBuilderRunToken = 0;

function mergeStoredPrompts(custom: StoredPrompt[]): StoredPrompt[] {
  const customOnly = custom.filter((p) => !p.builtIn);
  return [...BUILT_IN_STORED_PROMPTS, ...customOnly];
}

function makeLogRow(
  kind: ContextBuilderLogRow['kind'],
  title: string,
  detail?: string,
): ContextBuilderLogRow {
  return {
    id: `cb-log-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
    timestampISO: new Date().toISOString(),
    kind,
    title,
    detail,
  };
}

function extractKeywords(instructions: string): string[] {
  const stopWords = new Set([
    'the',
    'and',
    'for',
    'with',
    'that',
    'this',
    'from',
    'into',
    'about',
    'please',
    'find',
    'show',
    'build',
    'context',
    'plan',
    'files',
    'code',
  ]);
  return Array.from(
    new Set(
      instructions
        .toLowerCase()
        .split(/[^a-z0-9_/-]+/)
        .map((w) => w.trim())
        .filter((w) => w.length >= 3 && !stopWords.has(w)),
    ),
  ).slice(0, 6);
}

function buildGeneratedPlanMarkdown(params: {
  instructions: string;
  providerLabel: string;
  modelId: string;
  autoFollowUp: boolean;
  clarificationAnswer?: string;
  matchedFiles: DaemonTreeEntry[];
  workspaceName: string;
}): string {
  const totalTokens = params.matchedFiles.reduce((acc, f) => acc + f.estimatedTokens, 0);
  const fileBullets =
    params.matchedFiles.length > 0
      ? params.matchedFiles
          .map(
            (f) =>
              `- \`${f.relativePath}\` (~${formatCompactTokens(f.estimatedTokens)} tokens)`,
          )
          .join('\n')
      : '- No workspace files matched automatically; refine your instructions or add files manually.';

  const clarificationBlock = params.clarificationAnswer
    ? `\n### Clarification Applied\n> ${params.clarificationAnswer}\n`
    : '';

  const followUpBlock = params.autoFollowUp
    ? `\n### Follow-Up Analysis (Auto)\n- Cross-check public interfaces, store actions, and error boundaries across the discovered files.\n- Validate state transitions with targeted unit tests before final integration.\n`
    : '';

  return [
    `# Context Builder Plan — ${params.workspaceName}`,
    '',
    `**Discovery Engine:** ${params.providerLabel} (\`${params.modelId}\`)  `,
    `**Discovered Context:** ${params.matchedFiles.length} files (~${formatCompactTokens(totalTokens)} tokens)`,
    '',
    '### Objective',
    params.instructions.trim() || 'Explore the workspace and assemble focused context.',
    clarificationBlock,
    '### Relevant Files Selected',
    fileBullets,
    '',
    '### Recommended Execution Steps',
    '1. Review the selected files and slice large modules down to the relevant symbols if token budget grows tight.',
    '2. Verify existing invariants and tests covering these paths before modifying behavior.',
    '3. Implement the requested change incrementally, keeping UI/store boundaries cleanly separated.',
    followUpBlock,
  ]
    .filter((line, idx, arr) => !(line === '' && arr[idx - 1] === ''))
    .join('\n');
}

async function finishBuilderDiscovery(
  runToken: number,
  get: () => ContextDrawerState,
  set: (
    partial:
      | Partial<ContextDrawerState>
      | ((state: ContextDrawerState) => Partial<ContextDrawerState>),
  ) => void,
  clarificationAnswer?: string,
): Promise<void> {
  const wb = useWorkbenchStore.getState();
  const builder = get().builder;
  const allFiles = wb.tree.filter((e) => !e.isDirectory);
  const keywords = extractKeywords(
    `${builder.instructions} ${clarificationAnswer ?? ''}`,
  );

  // Score workspace files + query daemon search for the primary keyword if connected.
  const searchBoost = new Set<string>();
  if (wb.workspace && keywords.length > 0) {
    try {
      const { matches } = await wb.client.search(keywords[0], 'both', 30);
      for (const m of matches) {
        searchBoost.add(m.relativePath);
      }
    } catch {
      // Daemon search optional when running offline/disconnected.
    }
  }

  if (activeBuilderRunToken !== runToken) return;

  const scored = allFiles
    .map((entry) => {
      const lower = entry.relativePath.toLowerCase();
      let score = searchBoost.has(entry.relativePath) ? 5 : 0;
      for (const kw of keywords) {
        if (lower.includes(kw)) score += 3;
      }
      if (wb.selectedPaths.includes(entry.relativePath)) score += 1;
      return { entry, score };
    })
    .sort((a, b) => b.score - a.score || a.entry.estimatedTokens - b.entry.estimatedTokens);

  const picked: DaemonTreeEntry[] = [];
  let tokenUsed = 0;
  const budgetLimit = builder.tokenBudgetLimit;

  for (const item of scored) {
    if (picked.length >= 8) break;
    if (keywords.length > 0 && item.score === 0 && picked.length >= 3) break;
    if (tokenUsed + item.entry.estimatedTokens > budgetLimit && picked.length > 0) continue;
    picked.push(item.entry);
    tokenUsed += item.entry.estimatedTokens;
  }

  const providers = wb.getMergedProviders();
  const providerMeta = providers.find((p) => p.id === builder.providerId);
  const providerLabel = providerMeta?.displayName ?? builder.providerId;
  const workspaceName = wb.workspace?.name ?? 'Current Workspace';

  const plan = buildGeneratedPlanMarkdown({
    instructions: builder.instructions,
    providerLabel,
    modelId: builder.modelId,
    autoFollowUp: builder.autoFollowUp,
    clarificationAnswer,
    matchedFiles: picked,
    workspaceName,
  });

  if (activeBuilderRunToken !== runToken) return;

  set((state) => ({
    builder: {
      ...state.builder,
      status: 'ready',
      filesScanned: allFiles.length,
      totalFiles: allFiles.length,
      tokenBudgetUsed: tokenUsed,
      matchedPaths: picked.map((f) => f.relativePath),
      generatedPlan: plan,
      logs: [
        ...state.builder.logs,
        makeLogRow(
          'tool',
          `Ranked ${picked.length} candidate file${picked.length === 1 ? '' : 's'}`,
          keywords.length > 0 ? `Keywords: ${keywords.join(', ')}` : 'Workspace overview pass',
        ),
        makeLogRow(
          'budget',
          `Budget ${formatCompactTokens(tokenUsed)} / ${formatCompactTokens(budgetLimit)} tokens`,
          builder.autoFollowUp
            ? 'Analysis follow-up (Auto) synthesized'
            : 'Direct discovery complete',
        ),
        makeLogRow('done', 'Discovery plan ready'),
      ],
    },
  }));
}

export const useContextDrawerStore = create<ContextDrawerState>((set, get) => ({
  // Selections tab
  selectionsSubtab: 'files',
  selectionsFilter: '',
  selectionSort: 'tokensDesc',
  browseOpen: false,
  browseCodemapMode: false,
  browseScopeRoot: null,
  fileModes: {},
  fileSlices: {},

  // Prompt tab
  activePresetId: 'standard',
  customPresets: initialCustomPresets,
  storedPrompts: mergeStoredPrompts(initialCustomPrompts),
  activeStoredPromptIds: [],
  fileTreeOption: 'selected',
  codeMapOption: 'auto',
  gitDiffScope: 'none',
  gitCompareRef: 'HEAD',
  gitSelectedRoot: null,
  gitSelectedDiffPaths: [],

  // Context Builder tab
  builder: {
    status: 'idle',
    providerId: 'pi',
    modelId: 'pi/auto',
    instructions: '',
    autoFollowUp: true,
    filesScanned: 0,
    totalFiles: 0,
    tokenBudgetUsed: 0,
    tokenBudgetLimit: 48_000,
    matchedPaths: [],
    logs: [],
    clarification: null,
    generatedPlan: '',
    errorMessage: null,
  },

  setSelectionsSubtab: (tab) => set({ selectionsSubtab: tab }),
  setSelectionsFilter: (filter) => set({ selectionsFilter: filter }),
  setSelectionSort: (sort) => set({ selectionSort: sort }),
  setBrowseOpen: (open) => set({ browseOpen: open }),
  setBrowseCodemapMode: (enabled) => set({ browseCodemapMode: enabled }),
  setBrowseScopeRoot: (rootLabel) => set({ browseScopeRoot: rootLabel }),

  setFileMode: (relativePath, mode) => {
    set((state) => {
      const nextModes = { ...state.fileModes, [relativePath]: mode };
      const nextSlices = { ...state.fileSlices };
      if (mode === 'full' || mode === 'codemap' || mode === 'autoMap') {
        if (mode === 'full') {
          delete nextSlices[relativePath];
        }
      }
      return { fileModes: nextModes, fileSlices: nextSlices };
    });
    const wb = useWorkbenchStore.getState();
    if (wb.connected && wb.workspace) {
      const wireMode = mode === 'autoMap' ? 'auto_map' : mode;
      void wb.client.selectionSetMode(relativePath, wireMode).catch(() => {});
    }
  },

  addFileSlice: (relativePath, startLine, endLine, maxLine) => {
    const result = validateSliceRange(startLine, endLine, maxLine);
    if (!result.valid || !result.normalized) {
      return result;
    }
    const { startLine: s, endLine: e } = result.normalized;
    set((state) => {
      const existing = state.fileSlices[relativePath] ?? [];
      const duplicate = existing.some((r) => r.startLine === s && r.endLine === e);
      if (duplicate) return state;
      const nextSlice: LineSliceRange = {
        id: `slice-${s}-${e}-${Date.now()}`,
        startLine: s,
        endLine: e,
      };
      return {
        fileSlices: {
          ...state.fileSlices,
          [relativePath]: [...existing, nextSlice].sort(
            (a, b) => a.startLine - b.startLine || a.endLine - b.endLine,
          ),
        },
        fileModes: {
          ...state.fileModes,
          [relativePath]: 'slice',
        },
      };
    });
    const wb = useWorkbenchStore.getState();
    if (wb.connected && wb.workspace) {
      const slices = (get().fileSlices[relativePath] ?? []).map((sl) => ({
        startLine: sl.startLine,
        endLine: sl.endLine,
      }));
      void wb.client.selectionSetSlices(relativePath, slices).catch(() => {});
    }
    return result;
  },

  removeFileSlice: (relativePath, sliceId) => {
    set((state) => {
      const existing = state.fileSlices[relativePath] ?? [];
      const remaining = existing.filter((s) => s.id !== sliceId);
      const nextSlices = { ...state.fileSlices };
      const nextModes = { ...state.fileModes };
      if (remaining.length === 0) {
        delete nextSlices[relativePath];
        if (nextModes[relativePath] === 'slice') {
          nextModes[relativePath] = 'full';
        }
      } else {
        nextSlices[relativePath] = remaining;
      }
      return { fileSlices: nextSlices, fileModes: nextModes };
    });
    const wb = useWorkbenchStore.getState();
    if (wb.connected && wb.workspace) {
      const slices = (get().fileSlices[relativePath] ?? []).map((sl) => ({
        startLine: sl.startLine,
        endLine: sl.endLine,
      }));
      void wb.client.selectionSetSlices(relativePath, slices).catch(() => {});
    }
  },

  clearFileSlices: (relativePath) => {
    set((state) => {
      const nextSlices = { ...state.fileSlices };
      delete nextSlices[relativePath];
      const nextModes = { ...state.fileModes };
      if (nextModes[relativePath] === 'slice') {
        nextModes[relativePath] = 'full';
      }
      return { fileSlices: nextSlices, fileModes: nextModes };
    });
    const wb = useWorkbenchStore.getState();
    if (wb.connected && wb.workspace) {
      void wb.client.selectionSetSlices(relativePath, []).catch(() => {});
    }
  },

  clearAllSelectionOverrides: () =>
    set({
      fileModes: {},
      fileSlices: {},
    }),

  selectCopyPreset: (presetId) => {
    const all = get().getAllPresets();
    const preset = all.find((p) => p.id === presetId);
    if (!preset) return;
    set({
      activePresetId: preset.id,
      fileTreeOption: preset.fileTree,
      codeMapOption: preset.codeMap,
      gitDiffScope: preset.gitDiff,
      ...(preset.defaultPromptIds
        ? { activeStoredPromptIds: [...preset.defaultPromptIds] }
        : preset.id === 'standard'
          ? { activeStoredPromptIds: [] }
          : {}),
    });
    void useWorkbenchStore.getState().setExportFormat(preset.exportFormat);
  },

  addCustomPreset: (preset) => {
    const created: CopyPresetDefinition = {
      ...preset,
      id: `custom-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
      builtIn: false,
    };
    const nextCustom = [...get().customPresets, created];
    writeStorage(STORAGE_KEYS.customPresets, nextCustom);
    set({
      customPresets: nextCustom,
      activePresetId: created.id,
      fileTreeOption: created.fileTree,
      codeMapOption: created.codeMap,
      gitDiffScope: created.gitDiff,
    });
    return created;
  },

  setFileTreeOption: (opt) =>
    set({
      fileTreeOption: opt,
      activePresetId: 'manual',
    }),

  setCodeMapOption: (opt) =>
    set({
      codeMapOption: opt,
      activePresetId: 'manual',
    }),

  setGitDiffScope: (scope) =>
    set({
      gitDiffScope: scope,
      activePresetId: 'manual',
    }),

  setGitCompareRef: (ref) => set({ gitCompareRef: ref }),
  setGitSelectedRoot: (root) => set({ gitSelectedRoot: root }),

  toggleGitDiffFile: (path) =>
    set((state) => {
      const exists = state.gitSelectedDiffPaths.includes(path);
      const next = exists
        ? state.gitSelectedDiffPaths.filter((p) => p !== path)
        : [...state.gitSelectedDiffPaths, path];
      return {
        gitSelectedDiffPaths: next,
        gitDiffScope: next.length > 0 && state.gitDiffScope === 'none' ? 'selected' : state.gitDiffScope,
      };
    }),

  setGitSelectedDiffPaths: (paths) =>
    set((state) => ({
      gitSelectedDiffPaths: Array.from(new Set(paths)),
      gitDiffScope: paths.length > 0 && state.gitDiffScope === 'none' ? 'selected' : state.gitDiffScope,
    })),

  saveStoredPrompt: (title, content) => {
    const created: StoredPrompt = {
      id: `prompt-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
      title: title.trim() || 'Untitled Prompt',
      content: content.trim(),
      builtIn: false,
      updatedAtISO: new Date().toISOString(),
    };
    const customExisting = get().storedPrompts.filter((p) => !p.builtIn);
    const nextCustom = [created, ...customExisting];
    writeStorage(STORAGE_KEYS.storedPrompts, nextCustom);
    set((state) => ({
      storedPrompts: mergeStoredPrompts(nextCustom),
      activeStoredPromptIds: [...state.activeStoredPromptIds, created.id],
    }));
    return created;
  },

  deleteStoredPrompt: (id) => {
    const customNext = get().storedPrompts.filter((p) => !p.builtIn && p.id !== id);
    writeStorage(STORAGE_KEYS.storedPrompts, customNext);
    set((state) => ({
      storedPrompts: mergeStoredPrompts(customNext),
      activeStoredPromptIds: state.activeStoredPromptIds.filter((pid) => pid !== id),
    }));
  },

  toggleActiveStoredPrompt: (id) =>
    set((state) => {
      const exists = state.activeStoredPromptIds.includes(id);
      return {
        activeStoredPromptIds: exists
          ? state.activeStoredPromptIds.filter((pid) => pid !== id)
          : [...state.activeStoredPromptIds, id],
      };
    }),

  getAllPresets: () => [...BUILT_IN_COPY_PRESETS, ...get().customPresets],

  // Context Builder Actions
  setBuilderProvider: (providerId, modelId) =>
    set((state) => {
      const merged = useWorkbenchStore.getState().getMergedProviders();
      const found = merged.find((p) => p.id === providerId);
      const nextModel = modelId ?? found?.models[0]?.id ?? `${providerId}/default`;
      return {
        builder: {
          ...state.builder,
          providerId,
          modelId: nextModel,
        },
      };
    }),

  setBuilderModel: (modelId) =>
    set((state) => ({
      builder: { ...state.builder, modelId },
    })),

  setBuilderInstructions: (instructions) =>
    set((state) => ({
      builder: { ...state.builder, instructions },
    })),

  setBuilderAutoFollowUp: (enabled) =>
    set((state) => ({
      builder: { ...state.builder, autoFollowUp: enabled },
    })),

  startBuilderRun: async () => {
    const runToken = ++activeBuilderRunToken;
    const wb = useWorkbenchStore.getState();
    const { builder } = get();
    const allFiles = wb.tree.filter((e) => !e.isDirectory);
    const trimmed = builder.instructions.trim();
    if (!trimmed) {
      set((state) => ({
        builder: {
          ...state.builder,
          status: 'error',
          errorMessage: 'Enter discovery instructions before running Context Builder.',
        },
      }));
      return;
    }

    const providers = wb.getMergedProviders();
    const providerMeta = providers.find((p) => p.id === builder.providerId);

    set((state) => ({
      builder: {
        ...state.builder,
        status: 'running',
        errorMessage: null,
        generatedPlan: '',
        matchedPaths: [],
        clarification: null,
        filesScanned: Math.min(allFiles.length, Math.max(1, Math.floor(allFiles.length * 0.35))),
        totalFiles: allFiles.length,
        tokenBudgetUsed: 0,
        logs: [
          makeLogRow(
            'info',
            `Starting Context Builder via ${providerMeta?.displayName ?? builder.providerId}`,
            `Model: ${builder.modelId} · Follow-up: ${builder.autoFollowUp ? 'Auto' : 'Off'}`,
          ),
          makeLogRow(
            'scan',
            `Scanning ${allFiles.length} workspace file${allFiles.length === 1 ? '' : 's'}`,
            wb.workspace?.name ?? 'Active workspace',
          ),
        ],
      },
    }));

    // Pause briefly so progress UI transitions smoothly.
    await new Promise((resolve) => setTimeout(resolve, 180));
    if (activeBuilderRunToken !== runToken) return;

    // Trigger inline clarification slot if prompt is very short/broad so users can steer scope.
    const wordCount = trimmed.split(/\s+/).filter(Boolean).length;
    if (wordCount <= 3) {
      set((state) => ({
        builder: {
          ...state.builder,
          status: 'clarifying',
          filesScanned: Math.min(allFiles.length, Math.floor(allFiles.length * 0.65)),
          clarification: {
            id: `clarify-${Date.now()}`,
            question: 'Which focus should Context Builder prioritize for this brief request?',
            options: [
              'Architecture & entry points',
              'Implementation & state flow',
              'Tests & edge cases',
            ],
            selectedOption: 'Implementation & state flow',
            customAnswer: '',
            status: 'pending',
          },
          logs: [
            ...state.builder.logs,
            makeLogRow('info', 'Waiting for clarification before finalizing selection'),
          ],
        },
      }));
      return;
    }

    await finishBuilderDiscovery(runToken, get, set);
  },

  stopBuilderRun: () => {
    activeBuilderRunToken += 1;
    set((state) => ({
      builder: {
        ...state.builder,
        status: 'stopped',
        clarification: state.builder.clarification
          ? { ...state.builder.clarification, status: 'skipped' }
          : null,
        logs: [...state.builder.logs, makeLogRow('info', 'Discovery stopped by user')],
      },
    }));
  },

  answerBuilderClarification: async (option, customAnswer) => {
    const runToken = ++activeBuilderRunToken;
    const answerText = [option, customAnswer.trim()].filter(Boolean).join(' — ');
    set((state) => ({
      builder: {
        ...state.builder,
        status: 'running',
        clarification: state.builder.clarification
          ? {
              ...state.builder.clarification,
              selectedOption: option,
              customAnswer,
              status: 'answered',
            }
          : null,
        logs: [
          ...state.builder.logs,
          makeLogRow('info', 'Clarification answered', answerText || 'Default scope'),
        ],
      },
    }));
    await new Promise((resolve) => setTimeout(resolve, 140));
    if (activeBuilderRunToken !== runToken) return;
    await finishBuilderDiscovery(runToken, get, set, answerText);
  },

  skipBuilderClarification: async () => {
    const runToken = ++activeBuilderRunToken;
    set((state) => ({
      builder: {
        ...state.builder,
        status: 'running',
        clarification: state.builder.clarification
          ? { ...state.builder.clarification, status: 'skipped' }
          : null,
        logs: [
          ...state.builder.logs,
          makeLogRow('info', 'Clarification skipped — continuing with automatic discovery'),
        ],
      },
    }));
    await new Promise((resolve) => setTimeout(resolve, 120));
    if (activeBuilderRunToken !== runToken) return;
    await finishBuilderDiscovery(runToken, get, set);
  },

  resetBuilderRun: () => {
    activeBuilderRunToken += 1;
    set((state) => ({
      builder: {
        ...state.builder,
        status: 'idle',
        filesScanned: 0,
        totalFiles: 0,
        tokenBudgetUsed: 0,
        matchedPaths: [],
        logs: [],
        clarification: null,
        generatedPlan: '',
        errorMessage: null,
      },
    }));
  },
}));
