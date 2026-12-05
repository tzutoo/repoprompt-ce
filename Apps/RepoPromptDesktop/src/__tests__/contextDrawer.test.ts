import { beforeEach, describe, expect, it } from 'vitest';
import type { DaemonTreeEntry, DaemonVCSStatusResponse } from '../protocol/daemonClient';
import {
  buildSelectedFileItems,
  buildWorkspaceFileTree,
  computeEffectiveTokensForFile,
  computeFolderCheckboxState,
  computeSlicedLineCount,
  computeTokenBudgetBreakdown,
  extractSlicedContent,
  formatCompactTokens,
  formatSliceRangesBadge,
  sortSelectedItems,
  useContextDrawerStore,
  validateSliceRange,
} from '../components/context/contextDrawerStore';

const SAMPLE_TREE: DaemonTreeEntry[] = [
  { relativePath: 'src', name: 'src', isDirectory: true, sizeBytes: 0, estimatedTokens: 0 },
  { relativePath: 'src/index.ts', name: 'index.ts', isDirectory: false, sizeBytes: 1200, estimatedTokens: 300 },
  { relativePath: 'src/components/Drawer.tsx', name: 'Drawer.tsx', isDirectory: false, sizeBytes: 6800, estimatedTokens: 1700 },
  { relativePath: 'src/components/Button.tsx', name: 'Button.tsx', isDirectory: false, sizeBytes: 1600, estimatedTokens: 400 },
  { relativePath: 'src/utils/format.ts', name: 'format.ts', isDirectory: false, sizeBytes: 1600, estimatedTokens: 400 },
  { relativePath: 'README.md', name: 'README.md', isDirectory: false, sizeBytes: 800, estimatedTokens: 200 },
];

describe('UI-3 Context Composer Inspector', () => {
  beforeEach(() => {
    useContextDrawerStore.setState({
      selectionsSubtab: 'files',
      selectionsFilter: '',
      selectionSort: 'tokensDesc',
      browseOpen: false,
      browseCodemapMode: false,
      browseScopeRoot: null,
      fileModes: {},
      fileSlices: {},
      activePresetId: 'standard',
      activeStoredPromptIds: [],
      fileTreeOption: 'selected',
      codeMapOption: 'auto',
      gitDiffScope: 'none',
      gitCompareRef: 'HEAD',
      gitSelectedRoot: null,
      gitSelectedDiffPaths: [],
    });
  });

  it('builds a sorted hierarchical file tree and computes tri-state folder checkboxes accurately', () => {
    const roots = buildWorkspaceFileTree(SAMPLE_TREE, {
      rootPaths: ['/workspace/repoprompt'],
    });

    // Folders come before files at every level
    expect(roots.map((n) => n.name)).toEqual(['src', 'README.md']);
    const srcNode = roots[0];
    expect(srcNode.isDirectory).toBe(true);
    expect(srcNode.children.map((c) => c.name)).toEqual(['components', 'utils', 'index.ts']);
    expect(srcNode.descendantFilePaths).toHaveLength(4);
    expect(srcNode.totalTokens).toBe(300 + 1700 + 400 + 400);

    const componentsNode = srcNode.children[0];
    expect(componentsNode.descendantFilePaths).toEqual([
      'src/components/Drawer.tsx',
      'src/components/Button.tsx',
    ]);

    // Tri-state checkbox math: unchecked / indeterminate / checked
    expect(computeFolderCheckboxState(componentsNode.descendantFilePaths, new Set())).toBe('unchecked');
    expect(
      computeFolderCheckboxState(
        componentsNode.descendantFilePaths,
        new Set(['src/components/Drawer.tsx']),
      ),
    ).toBe('indeterminate');
    expect(
      computeFolderCheckboxState(
        componentsNode.descendantFilePaths,
        new Set(['src/components/Drawer.tsx', 'src/components/Button.tsx']),
      ),
    ).toBe('checked');

    // Parent folder is indeterminate when only one nested child is selected
    expect(
      computeFolderCheckboxState(
        srcNode.descendantFilePaths,
        new Set(['src/components/Drawer.tsx', 'src/components/Button.tsx']),
      ),
    ).toBe('indeterminate');
    expect(
      computeFolderCheckboxState(
        srcNode.descendantFilePaths,
        new Set([
          'src/index.ts',
          'src/components/Drawer.tsx',
          'src/components/Button.tsx',
          'src/utils/format.ts',
        ]),
      ),
    ).toBe('checked');
    expect(computeFolderCheckboxState([], new Set(['anything']))).toBe('unchecked');
  });

  it('supports multi-root scoping and fuzzy filtering in WorkspaceFileBrowseView tree construction', () => {
    const multiRootEntries: DaemonTreeEntry[] = [
      { relativePath: 'frontend/src/App.tsx', name: 'App.tsx', isDirectory: false, sizeBytes: 2000, estimatedTokens: 500 },
      { relativePath: 'backend/Sources/Daemon.swift', name: 'Daemon.swift', isDirectory: false, sizeBytes: 4000, estimatedTokens: 1000 },
    ];
    const roots = ['/repo/frontend', '/repo/backend'];

    const scopedBackend = buildWorkspaceFileTree(multiRootEntries, {
      rootPaths: roots,
      scopeRootLabel: 'backend',
    });
    expect(scopedBackend).toHaveLength(1);
    expect(scopedBackend[0].name).toBe('backend');
    expect(scopedBackend[0].descendantFilePaths).toEqual(['backend/Sources/Daemon.swift']);

    // Fuzzy subsequence search ("dmn") matches Daemon.swift
    const fuzzy = buildWorkspaceFileTree(multiRootEntries, {
      rootPaths: roots,
      query: 'dmn',
    });
    expect(fuzzy).toHaveLength(1);
    expect(fuzzy[0].descendantFilePaths).toEqual(['backend/Sources/Daemon.swift']);
  });

  it('sorts selected items deterministically by Tokens ↓/↑ and Name A→Z/Z→A', () => {
    const items = buildSelectedFileItems({
      tree: SAMPLE_TREE,
      selectedPaths: [
        'src/index.ts',
        'src/components/Drawer.tsx',
        'src/components/Button.tsx',
        'src/utils/format.ts',
        'README.md',
      ],
      fileModes: {},
      fileSlices: {},
      rootPaths: ['/workspace/app'],
    });

    expect(sortSelectedItems(items, 'tokensDesc').map((i) => i.name)).toEqual([
      'Drawer.tsx',
      'Button.tsx',
      'format.ts',
      'index.ts',
      'README.md',
    ]);

    expect(sortSelectedItems(items, 'tokensAsc').map((i) => i.name)).toEqual([
      'README.md',
      'index.ts',
      'Button.tsx',
      'format.ts',
      'Drawer.tsx',
    ]);

    expect(sortSelectedItems(items, 'nameAsc').map((i) => i.name)).toEqual([
      'Button.tsx',
      'Drawer.tsx',
      'format.ts',
      'index.ts',
      'README.md',
    ]);

    expect(sortSelectedItems(items, 'nameDesc').map((i) => i.name)).toEqual([
      'README.md',
      'index.ts',
      'format.ts',
      'Drawer.tsx',
      'Button.tsx',
    ]);
  });

  it('validates, formats, merges, and extracts line slice ranges accurately', () => {
    expect(validateSliceRange(0, 10).valid).toBe(false);
    expect(validateSliceRange(20, 10).valid).toBe(false);
    expect(validateSliceRange(Number.NaN, 10).valid).toBe(false);
    expect(validateSliceRange(150, 200, 100).valid).toBe(false);

    // Clamps endLine to file length when startLine is valid
    const clamped = validateSliceRange(10, 120, 84);
    expect(clamped).toEqual({
      valid: true,
      normalized: { startLine: 10, endLine: 84 },
    });

    // Badge formatting
    expect(formatSliceRangesBadge([])).toBeNull();
    expect(formatSliceRangesBadge([{ startLine: 10, endLine: 84 }])).toBe('L10–84');
    expect(formatSliceRangesBadge([{ startLine: 42, endLine: 42 }])).toBe('L42');
    expect(
      formatSliceRangesBadge(
        [
          { startLine: 120, endLine: 145 },
          { startLine: 10, endLine: 84 },
        ],
        true,
      ),
    ).toBe('L10–84 +1');
    expect(
      formatSliceRangesBadge(
        [
          { startLine: 120, endLine: 145 },
          { startLine: 10, endLine: 84 },
        ],
        false,
      ),
    ).toBe('L10–84, L120–145');

    // Overlapping/adjacent slice merging for line count
    expect(
      computeSlicedLineCount([
        { startLine: 1, endLine: 10 },
        { startLine: 8, endLine: 20 },
        { startLine: 21, endLine: 25 },
      ]),
    ).toBe(25);

    // Effective tokens shrink proportionally for slices & codemaps
    expect(
      computeEffectiveTokensForFile(1000, 'slice', [{ startLine: 1, endLine: 50 }], 200),
    ).toBe(250);
    expect(computeEffectiveTokensForFile(1000, 'codemap', [], 200)).toBe(180);

    // Sliced content extraction
    const extracted = extractSlicedContent('a\nb\nc\nd\ne', [
      { startLine: 2, endLine: 3 },
      { startLine: 5, endLine: 5 },
    ]);
    expect(extracted).toContain('// --- Lines 2–3 ---\nb\nc');
    expect(extracted).toContain('// --- Lines 5–5 ---\ne');
  });

  it('computes token-budget breakdown across files, codemaps, prompt, stored prompts, and git diff', () => {
    const vcsStatus: DaemonVCSStatusResponse = {
      isGitRepo: true,
      branch: 'main',
      clean: false,
      entries: [
        { status: 'M', path: 'src/index.ts' },
        { status: 'A', path: 'src/newFile.ts' },
        { status: '??', path: 'notes.md' },
      ],
    };

    const breakdown = computeTokenBudgetBreakdown({
      tree: SAMPLE_TREE,
      selectedPaths: ['src/components/Drawer.tsx', 'src/index.ts', 'README.md'],
      fileModes: {
        'src/index.ts': 'codemap',
      },
      fileSlices: {
        'src/components/Drawer.tsx': [{ id: 's1', startLine: 1, endLine: 100 }],
      },
      promptText: 'Refactor the drawer header and add tests.', // 41 chars -> 11 tokens
      activeStoredPrompts: [
        {
          id: 'p1',
          title: 'Review',
          content: 'Check concurrency and error paths carefully.', // 44 chars -> 11 tokens
          updatedAtISO: '2026-12-05T00:00:00.000Z',
        },
      ],
      vcsStatus,
      gitDiffScope: 'selected',
      gitSelectedDiffPaths: ['src/index.ts', 'src/newFile.ts'],
      contextWindowTokens: 200_000,
    });

    // Drawer.tsx: 6800 bytes / 34 = 200 est lines, 100 sliced lines -> 50% of 1700 = 850 tokens
    // README.md: 200 tokens (full) -> filesTokens = 1050
    expect(breakdown.fileCount).toBe(2);
    expect(breakdown.filesTokens).toBe(1050);

    // src/index.ts: codemap -> round(300 * 0.18) = 54 tokens
    expect(breakdown.codemapCount).toBe(1);
    expect(breakdown.codemapTokens).toBe(54);

    // Prompt (11) + Stored Prompt (11) = 22 tokens
    expect(breakdown.promptTokens).toBe(22);

    // Git diff selected: 2 files * 180 = 360 tokens
    expect(breakdown.gitDiffTokens).toBe(360);

    expect(breakdown.totalTokens).toBe(1050 + 54 + 22 + 360);
    expect(breakdown.usedPercent).toBeCloseTo((1486 / 200_000) * 100, 4);

    expect(formatCompactTokens(842)).toBe('842');
    expect(formatCompactTokens(1486)).toBe('1.5K');
    expect(formatCompactTokens(1_250_000)).toBe('1.3M');
  });

  it('mutates slices, file modes, stored prompts, presets, and git selections in contextDrawerStore', () => {
    const store = useContextDrawerStore.getState();

    // Slices & modes
    const res = store.addFileSlice('src/index.ts', 10, 40, 120);
    expect(res.valid).toBe(true);
    expect(useContextDrawerStore.getState().fileModes['src/index.ts']).toBe('slice');
    expect(useContextDrawerStore.getState().fileSlices['src/index.ts']).toHaveLength(1);

    store.setFileMode('src/index.ts', 'codemap');
    expect(useContextDrawerStore.getState().fileModes['src/index.ts']).toBe('codemap');

    store.clearFileSlices('src/index.ts');
    expect(useContextDrawerStore.getState().fileSlices['src/index.ts']).toBeUndefined();

    // Stored prompts
    const saved = store.saveStoredPrompt('Perf Audit', 'Check hot loops and allocations.');
    expect(useContextDrawerStore.getState().storedPrompts.some((p) => p.id === saved.id)).toBe(true);
    expect(useContextDrawerStore.getState().activeStoredPromptIds).toContain(saved.id);
    store.deleteStoredPrompt(saved.id);
    expect(useContextDrawerStore.getState().storedPrompts.some((p) => p.id === saved.id)).toBe(false);

    // Custom preset + manual override transition
    store.setFileTreeOption('compact');
    expect(useContextDrawerStore.getState().activePresetId).toBe('manual');
    const customPreset = store.addCustomPreset({
      label: 'Tight Budget',
      description: 'Compact tree, no git diff',
      fileTree: 'compact',
      codeMap: 'selected',
      gitDiff: 'none',
      exportFormat: 'markdown',
    });
    expect(useContextDrawerStore.getState().activePresetId).toBe(customPreset.id);

    // Git file toggling auto-enables selected scope
    store.toggleGitDiffFile('src/index.ts');
    expect(useContextDrawerStore.getState().gitDiffScope).toBe('selected');
    expect(useContextDrawerStore.getState().gitSelectedDiffPaths).toEqual(['src/index.ts']);
  });
});
