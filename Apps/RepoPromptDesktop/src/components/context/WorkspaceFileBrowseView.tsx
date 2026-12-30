import { useEffect, useMemo, useRef, useState } from 'react';
import { DaemonSearchMatch } from '../../protocol/daemonClient';
import { basenameOfPath, useWorkbenchStore } from '../../store/workbenchStore';
import {
  ChevronDownIcon,
  ChevronRightIcon,
  CodeIcon,
  CollapseAllIcon,
  EyeIcon,
  FolderIcon,
  LayersIcon,
  SearchIcon,
  XMarkIcon,
} from '../icons';
import {
  CheckboxState,
  FileSelectionMode,
  WorkspaceTreeNode,
  applyBatchSelection,
  buildWorkspaceFileTree,
  computeFolderCheckboxState,
  formatCompactTokens,
  formatSliceRangesBadge,
  useContextDrawerStore,
} from './contextDrawerStore';

interface WorkspaceFileBrowseViewProps {
  onDone: () => void;
  onPreviewFile: (relativePath: string) => void;
}

function TriStateCheckbox({
  state,
  onChange,
  ariaLabel,
}: {
  state: CheckboxState;
  onChange: () => void;
  ariaLabel: string;
}) {
  const inputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    if (inputRef.current) {
      inputRef.current.indeterminate = state === 'indeterminate';
    }
  }, [state]);

  return (
    <input
      ref={inputRef}
      type="checkbox"
      className="rp-ctx-checkbox"
      checked={state === 'checked'}
      onChange={onChange}
      aria-label={ariaLabel}
      aria-checked={state === 'indeterminate' ? 'mixed' : state === 'checked'}
    />
  );
}

export function WorkspaceFileBrowseView({
  onDone,
  onPreviewFile,
}: WorkspaceFileBrowseViewProps) {
  const tree = useWorkbenchStore((s) => s.tree);
  const selectedPaths = useWorkbenchStore((s) => s.selectedPaths);
  const toggleSelectFile = useWorkbenchStore((s) => s.toggleSelectFile);
  const workspace = useWorkbenchStore((s) => s.workspace);
  const extraRootPaths = useWorkbenchStore((s) => s.extraRootPaths);
  const client = useWorkbenchStore((s) => s.client);

  const browseCodemapMode = useContextDrawerStore((s) => s.browseCodemapMode);
  const setBrowseCodemapMode = useContextDrawerStore((s) => s.setBrowseCodemapMode);
  const browseScopeRoot = useContextDrawerStore((s) => s.browseScopeRoot);
  const setBrowseScopeRoot = useContextDrawerStore((s) => s.setBrowseScopeRoot);
  const fileModes = useContextDrawerStore((s) => s.fileModes);
  const fileSlices = useContextDrawerStore((s) => s.fileSlices);
  const setFileMode = useContextDrawerStore((s) => s.setFileMode);

  const [query, setQuery] = useState('');
  const [contentSearchEnabled, setContentSearchEnabled] = useState(false);
  const [contentMatches, setContentMatches] = useState<DaemonSearchMatch[]>([]);
  const [searchingDaemon, setSearchingDaemon] = useState(false);
  const [collapsedDirs, setCollapsedDirs] = useState<Record<string, boolean>>({});

  const allRootPaths = useMemo(() => {
    const base = workspace?.rootPaths ?? [];
    const extras = extraRootPaths.filter((p) => !base.includes(p));
    return [...base, ...extras];
  }, [workspace, extraRootPaths]);

  const rootChips = useMemo(
    () =>
      allRootPaths.map((path) => ({
        path,
        label: basenameOfPath(path),
      })),
    [allRootPaths],
  );

  const selectedSet = useMemo(() => new Set(selectedPaths), [selectedPaths]);

  // Optional daemon content search when user toggles "In Content" or searches with >= 2 chars
  useEffect(() => {
    const trimmed = query.trim();
    if (!contentSearchEnabled || !workspace || trimmed.length < 2) {
      setContentMatches([]);
      setSearchingDaemon(false);
      return;
    }

    let cancelled = false;
    setSearchingDaemon(true);
    const timer = setTimeout(() => {
      void client
        .search(trimmed, 'both', 80)
        .then(({ matches }) => {
          if (!cancelled) {
            setContentMatches(matches);
            setSearchingDaemon(false);
          }
        })
        .catch(() => {
          if (!cancelled) {
            setContentMatches([]);
            setSearchingDaemon(false);
          }
        });
    }, 180);

    return () => {
      cancelled = true;
      clearTimeout(timer);
    };
  }, [query, contentSearchEnabled, workspace, client]);

  const contentMatchPaths = useMemo(
    () => new Set(contentMatches.map((m) => m.relativePath)),
    [contentMatches],
  );

  const effectiveEntries = useMemo(() => {
    if (!contentSearchEnabled || !query.trim() || contentMatches.length === 0) {
      return tree;
    }
    const lower = query.trim().toLowerCase();
    return tree.filter(
      (entry) =>
        !entry.isDirectory &&
        (contentMatchPaths.has(entry.relativePath) ||
          entry.relativePath.toLowerCase().includes(lower)),
    );
  }, [tree, contentSearchEnabled, query, contentMatches.length, contentMatchPaths]);

  const treeNodes = useMemo(
    () =>
      buildWorkspaceFileTree(effectiveEntries, {
        rootPaths: allRootPaths,
        scopeRootLabel: browseScopeRoot,
        query: contentSearchEnabled && contentMatches.length > 0 ? '' : query,
      }),
    [effectiveEntries, allRootPaths, browseScopeRoot, query, contentSearchEnabled, contentMatches.length],
  );

  const collectAllDirPaths = (nodes: readonly WorkspaceTreeNode[], out: string[] = []): string[] => {
    for (const node of nodes) {
      if (node.isDirectory) {
        out.push(node.relativePath);
        collectAllDirPaths(node.children, out);
      }
    }
    return out;
  };

  const handleToggleDirCollapse = (dirPath: string) => {
    setCollapsedDirs((prev) => ({
      ...prev,
      [dirPath]: !prev[dirPath],
    }));
  };

  const handleCollapseAll = () => {
    const dirs = collectAllDirPaths(treeNodes);
    const allCurrentlyCollapsed = dirs.length > 0 && dirs.every((d) => collapsedDirs[d]);
    if (allCurrentlyCollapsed) {
      setCollapsedDirs({});
    } else {
      const next: Record<string, boolean> = {};
      for (const d of dirs) next[d] = true;
      setCollapsedDirs(next);
    }
  };

  const handleToggleFolderSelection = async (node: WorkspaceTreeNode) => {
    const state = computeFolderCheckboxState(node.descendantFilePaths, selectedSet);
    if (state === 'checked') {
      const removeSet = new Set(node.descendantFilePaths);
      const next = selectedPaths.filter((p) => !removeSet.has(p));
      await applyBatchSelection(next);
      return;
    }

    const next = Array.from(new Set([...selectedPaths, ...node.descendantFilePaths]));
    if (browseCodemapMode) {
      for (const filePath of node.descendantFilePaths) {
        if (!selectedSet.has(filePath)) {
          setFileMode(filePath, 'codemap');
        }
      }
    }
    await applyBatchSelection(next);
  };

  const handleToggleSingleFile = async (relativePath: string) => {
    const willSelect = !selectedSet.has(relativePath);
    if (willSelect && browseCodemapMode) {
      setFileMode(relativePath, 'codemap');
    } else if (willSelect && !fileModes[relativePath]) {
      setFileMode(relativePath, 'full');
    }
    await toggleSelectFile(relativePath);
  };

  const resolveBadgeForFile = (
    relativePath: string,
    isSelected: boolean,
  ): { label: string; tone: 'full' | 'slice' | 'map' | 'autoMap' } | null => {
    if (!isSelected) return null;
    const mode: FileSelectionMode | undefined = fileModes[relativePath];
    const slices = fileSlices[relativePath] ?? [];
    if (mode === 'codemap') return { label: 'Map', tone: 'map' };
    if (mode === 'autoMap') return { label: 'Auto Map', tone: 'autoMap' };
    if (slices.length > 0 || mode === 'slice') {
      return { label: formatSliceRangesBadge(slices, true) ?? 'Slice', tone: 'slice' };
    }
    return { label: 'Full', tone: 'full' };
  };

  const renderNode = (node: WorkspaceTreeNode, depth: number) => {
    if (node.isDirectory) {
      const isCollapsed = query.trim().length > 0 ? false : Boolean(collapsedDirs[node.relativePath]);
      const checkboxState = computeFolderCheckboxState(node.descendantFilePaths, selectedSet);

      return (
        <div key={node.id} className="rp-ctx-tree-branch">
          <div
            className="rp-ctx-tree-row is-folder"
            style={{ paddingLeft: `${8 + depth * 16}px` }}
          >
            <button
              type="button"
              className="rp-ctx-tree-chevron"
              onClick={() => handleToggleDirCollapse(node.relativePath)}
              aria-label={isCollapsed ? `Expand ${node.name}` : `Collapse ${node.name}`}
            >
              {isCollapsed ? <ChevronRightIcon size={12} /> : <ChevronDownIcon size={12} />}
            </button>

            <TriStateCheckbox
              state={checkboxState}
              onChange={() => void handleToggleFolderSelection(node)}
              ariaLabel={`Select all files in ${node.relativePath}`}
            />

            <button
              type="button"
              className="rp-ctx-tree-folder-btn"
              onClick={() => handleToggleDirCollapse(node.relativePath)}
              title={node.relativePath}
            >
              <FolderIcon size={13} className="rp-ctx-tree-folder-icon" />
              <span className="rp-ctx-tree-name rp-truncate">{node.name}</span>
              <span className="rp-ctx-tree-count rp-mono">
                {node.descendantFilePaths.length}
              </span>
            </button>

            <span className="rp-ctx-tree-tokens rp-mono">
              ~{formatCompactTokens(node.totalTokens)}
            </span>
          </div>

          {!isCollapsed && (
            <div className="rp-ctx-tree-children">
              {node.children.map((child) => renderNode(child, depth + 1))}
            </div>
          )}
        </div>
      );
    }

    const isSelected = selectedSet.has(node.relativePath);
    const badge = resolveBadgeForFile(node.relativePath, isSelected);

    return (
      <div
        key={node.id}
        className={`rp-ctx-tree-row is-file ${isSelected ? 'is-selected' : ''}`}
        style={{ paddingLeft: `${26 + depth * 16}px` }}
      >
        <input
          type="checkbox"
          className="rp-ctx-checkbox"
          checked={isSelected}
          onChange={() => void handleToggleSingleFile(node.relativePath)}
          aria-label={`Select ${node.relativePath}`}
        />

        <button
          type="button"
          className="rp-ctx-tree-file-btn"
          onClick={() => void handleToggleSingleFile(node.relativePath)}
          title={node.relativePath}
        >
          <CodeIcon size={12} className="rp-ctx-tree-file-icon" />
          <span className="rp-ctx-tree-name rp-truncate">{node.name}</span>
        </button>

        {badge && (
          <button
            type="button"
            className={`rp-ctx-mode-pill is-${badge.tone}`}
            title="Click to toggle Full vs CodeMap"
            onClick={() =>
              setFileMode(
                node.relativePath,
                badge.tone === 'map' || badge.tone === 'autoMap' ? 'full' : 'codemap',
              )
            }
          >
            {badge.label}
          </button>
        )}

        <button
          type="button"
          className="rp-tiny-icon-btn rp-ctx-tree-preview-btn"
          onClick={() => onPreviewFile(node.relativePath)}
          title={`Preview ${node.name}`}
          aria-label={`Preview ${node.name}`}
        >
          <EyeIcon size={11} />
        </button>

        <span className="rp-ctx-tree-tokens rp-mono">
          ~{formatCompactTokens(node.estimatedTokens)}
        </span>
      </div>
    );
  };

  return (
    <div className="rp-ctx-browse" data-testid="workspace-file-browse-view">
      <div className="rp-ctx-browse-metarow">
        <div className="rp-ctx-browse-title-group">
          <span className="rp-ctx-browse-title">Add files</span>
          <span className="rp-pill-badge">{selectedPaths.length} selected</span>
        </div>

        <div className="rp-ctx-browse-meta-actions">
          <button
            type="button"
            className="rp-tiny-icon-btn"
            onClick={handleCollapseAll}
            title="Collapse / expand all folders"
            aria-label="Collapse or expand all folders"
          >
            <CollapseAllIcon size={13} />
          </button>
          <button
            type="button"
            className="rp-btn rp-btn-subtle rp-btn-xs"
            onClick={onDone}
          >
            Done
          </button>
        </div>
      </div>

      <div className="rp-ctx-search-row">
        <SearchIcon size={13} className="rp-ctx-search-icon" />
        <input
          type="text"
          className="rp-ctx-search-input"
          placeholder={contentSearchEnabled ? 'Search paths & file contents…' : 'Fuzzy filter files…'}
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === 'Escape') {
              if (query) {
                setQuery('');
              } else {
                onDone();
              }
            }
          }}
        />
        {query && (
          <button
            type="button"
            className="rp-tiny-icon-btn"
            onClick={() => setQuery('')}
            aria-label="Clear search"
          >
            <XMarkIcon size={11} />
          </button>
        )}
        <button
          type="button"
          className={`rp-ctx-inline-toggle ${contentSearchEnabled ? 'is-active' : ''}`}
          onClick={() => setContentSearchEnabled((prev) => !prev)}
          title="Also query daemon full-text search"
        >
          {searchingDaemon ? '…' : 'Content'}
        </button>
      </div>

      <div className="rp-ctx-scope-row" role="group" aria-label="Workspace root scope">
        <button
          type="button"
          className={`rp-ctx-scope-chip ${browseScopeRoot === null ? 'is-active' : ''}`}
          onClick={() => setBrowseScopeRoot(null)}
        >
          All Roots
        </button>

        {rootChips.map((root) => (
          <button
            key={root.path}
            type="button"
            className={`rp-ctx-scope-chip ${browseScopeRoot === root.label ? 'is-active' : ''}`}
            title={root.path}
            onClick={() => setBrowseScopeRoot(root.label)}
          >
            {root.label}
          </button>
        ))}

        <span className="rp-ctx-scope-divider" aria-hidden="true" />

        <button
          type="button"
          className={`rp-ctx-scope-chip is-codemap-toggle ${browseCodemapMode ? 'is-active' : ''}`}
          onClick={() => setBrowseCodemapMode(!browseCodemapMode)}
          title="When enabled, newly checked files are added as CodeMaps"
        >
          <LayersIcon size={11} />
          <span>CodeMap</span>
        </button>
      </div>

      <div className="rp-ctx-tree-scroll" role="tree" aria-label="Workspace files">
        {treeNodes.length > 0 ? (
          treeNodes.map((node) => renderNode(node, 0))
        ) : (
          <div className="rp-ctx-empty-state">
            <FolderIcon size={24} className="rp-ctx-empty-icon" />
            <strong>No matching files</strong>
            <p className="rp-muted-note">
              {tree.length === 0
                ? 'Open a workspace to browse and select files.'
                : 'Try adjusting your search query or root filter.'}
            </p>
          </div>
        )}
      </div>
    </div>
  );
}
