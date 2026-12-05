import { useMemo, useState } from 'react';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { CodeIcon, LayersIcon, PlusIcon, SearchIcon, TrashIcon, XMarkIcon } from '../icons';
import { FilePreviewModal } from './FilePreviewModal';
import { SelectedFileCard } from './SelectedFileCard';
import { WorkspaceFileBrowseView } from './WorkspaceFileBrowseView';
import {
  SelectionSortOption,
  applyBatchSelection,
  buildSelectedFileItems,
  sortSelectedItems,
  useContextDrawerStore,
} from './contextDrawerStore';

const SORT_OPTIONS: { value: SelectionSortOption; label: string }[] = [
  { value: 'tokensDesc', label: 'Tokens ↓' },
  { value: 'tokensAsc', label: 'Tokens ↑' },
  { value: 'nameAsc', label: 'Name A→Z' },
  { value: 'nameDesc', label: 'Name Z→A' },
];

export function SelectionsTab() {
  const tree = useWorkbenchStore((s) => s.tree);
  const selectedPaths = useWorkbenchStore((s) => s.selectedPaths);
  const workspace = useWorkbenchStore((s) => s.workspace);
  const extraRootPaths = useWorkbenchStore((s) => s.extraRootPaths);

  const selectionsSubtab = useContextDrawerStore((s) => s.selectionsSubtab);
  const setSelectionsSubtab = useContextDrawerStore((s) => s.setSelectionsSubtab);
  const selectionsFilter = useContextDrawerStore((s) => s.selectionsFilter);
  const setSelectionsFilter = useContextDrawerStore((s) => s.setSelectionsFilter);
  const selectionSort = useContextDrawerStore((s) => s.selectionSort);
  const setSelectionSort = useContextDrawerStore((s) => s.setSelectionSort);
  const browseOpen = useContextDrawerStore((s) => s.browseOpen);
  const setBrowseOpen = useContextDrawerStore((s) => s.setBrowseOpen);
  const fileModes = useContextDrawerStore((s) => s.fileModes);
  const fileSlices = useContextDrawerStore((s) => s.fileSlices);
  const clearAllSelectionOverrides = useContextDrawerStore((s) => s.clearAllSelectionOverrides);

  const [previewTarget, setPreviewTarget] = useState<{
    path: string;
    focusSliceEditor: boolean;
  } | null>(null);

  const allRootPaths = useMemo(() => {
    const base = workspace?.rootPaths ?? [];
    const extras = extraRootPaths.filter((p) => !base.includes(p));
    return [...base, ...extras];
  }, [workspace, extraRootPaths]);

  const allItems = useMemo(
    () =>
      buildSelectedFileItems({
        tree,
        selectedPaths,
        fileModes,
        fileSlices,
        rootPaths: allRootPaths,
      }),
    [tree, selectedPaths, fileModes, fileSlices, allRootPaths],
  );

  const filteredItems = useMemo(() => {
    const q = selectionsFilter.trim().toLowerCase();
    if (!q) return allItems;
    return allItems.filter(
      (item) =>
        item.name.toLowerCase().includes(q) ||
        item.relativePath.toLowerCase().includes(q) ||
        item.rootName.toLowerCase().includes(q) ||
        (item.directoryPath?.toLowerCase().includes(q) ?? false),
    );
  }, [allItems, selectionsFilter]);

  const sortedItems = useMemo(
    () => sortSelectedItems(filteredItems, selectionSort),
    [filteredItems, selectionSort],
  );

  const fileItems = useMemo(
    () => sortedItems.filter((item) => item.mode !== 'codemap' && item.mode !== 'autoMap'),
    [sortedItems],
  );

  const codemapItems = useMemo(
    () => sortedItems.filter((item) => item.mode === 'codemap' || item.mode === 'autoMap'),
    [sortedItems],
  );

  const totalFilesCount = useMemo(
    () => allItems.filter((item) => item.mode !== 'codemap' && item.mode !== 'autoMap').length,
    [allItems],
  );

  const totalCodeMapsCount = useMemo(
    () => allItems.filter((item) => item.mode === 'codemap' || item.mode === 'autoMap').length,
    [allItems],
  );

  const displayedItems = selectionsSubtab === 'files' ? fileItems : codemapItems;

  const handleClearAll = async () => {
    clearAllSelectionOverrides();
    await applyBatchSelection([]);
  };

  return (
    <div className="rp-ctx-tab-panel" data-testid="context-selections-tab">
      {browseOpen ? (
        <WorkspaceFileBrowseView
          onDone={() => setBrowseOpen(false)}
          onPreviewFile={(path) => setPreviewTarget({ path, focusSliceEditor: false })}
        />
      ) : (
        <div className="rp-ctx-selections-view">
          <div className="rp-ctx-selections-top">
            <div
              className="rp-segmented rp-ctx-subtabs"
              role="tablist"
              aria-label="Selection kind"
            >
              <button
                type="button"
                role="tab"
                aria-selected={selectionsSubtab === 'files'}
                className={`rp-segmented-btn rp-ctx-subtab-btn ${
                  selectionsSubtab === 'files' ? 'is-active' : ''
                }`}
                onClick={() => setSelectionsSubtab('files')}
              >
                <span>Files</span>
                <span className="rp-ctx-subtab-count rp-mono">{totalFilesCount}</span>
              </button>

              <button
                type="button"
                role="tab"
                aria-selected={selectionsSubtab === 'codemaps'}
                className={`rp-segmented-btn rp-ctx-subtab-btn ${
                  selectionsSubtab === 'codemaps' ? 'is-active' : ''
                }`}
                onClick={() => setSelectionsSubtab('codemaps')}
              >
                <span>CodeMaps</span>
                <span className="rp-ctx-subtab-count rp-mono">{totalCodeMapsCount}</span>
              </button>
            </div>

            <button
              type="button"
              className="rp-btn rp-btn-primary rp-btn-xs rp-ctx-add-btn"
              onClick={() => setBrowseOpen(true)}
            >
              <PlusIcon size={11} />
              <span>Add</span>
            </button>
          </div>

          <div className="rp-ctx-selections-toolbar">
            <div className="rp-ctx-filter-box">
              <SearchIcon size={12} className="rp-ctx-search-icon" />
              <input
                type="text"
                className="rp-ctx-filter-input"
                placeholder="Filter selected…"
                value={selectionsFilter}
                onChange={(e) => setSelectionsFilter(e.target.value)}
                aria-label="Filter selected files"
              />
              {selectionsFilter && (
                <button
                  type="button"
                  className="rp-tiny-icon-btn"
                  onClick={() => setSelectionsFilter('')}
                  aria-label="Clear filter"
                >
                  <XMarkIcon size={10} />
                </button>
              )}
            </div>

            <select
              className="rp-select rp-select-xs rp-ctx-sort-select"
              value={selectionSort}
              onChange={(e) => setSelectionSort(e.target.value as SelectionSortOption)}
              aria-label="Sort selections"
            >
              {SORT_OPTIONS.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>

            <button
              type="button"
              className="rp-btn rp-btn-ghost rp-btn-xs"
              disabled={selectedPaths.length === 0}
              onClick={() => void handleClearAll()}
              title="Clear all selected files and codemaps"
            >
              <TrashIcon size={11} />
              <span>Clear All</span>
            </button>
          </div>

          <div className="rp-ctx-card-list">
            {displayedItems.length > 0 ? (
              displayedItems.map((item) => (
                <SelectedFileCard
                  key={item.relativePath}
                  item={item}
                  onPreview={(path, focusSliceEditor = false) =>
                    setPreviewTarget({ path, focusSliceEditor })
                  }
                />
              ))
            ) : (
              <div className="rp-ctx-empty-state">
                {selectionsSubtab === 'codemaps' ? (
                  <LayersIcon size={26} className="rp-ctx-empty-icon" />
                ) : (
                  <CodeIcon size={26} className="rp-ctx-empty-icon" />
                )}
                <strong>
                  {selectionsFilter.trim()
                    ? 'No matching selections'
                    : selectionsSubtab === 'codemaps'
                      ? 'No CodeMaps selected'
                      : 'No files selected'}
                </strong>
                <p className="rp-muted-note">
                  {selectionsFilter.trim()
                    ? 'Try clearing your filter or switching tabs.'
                    : selectionsSubtab === 'codemaps'
                      ? 'Demote a selected file to CodeMap or browse with CodeMap mode enabled.'
                      : 'Use + Add to browse workspace folders and attach files or slices.'}
                </p>
                {!selectionsFilter.trim() && (
                  <button
                    type="button"
                    className="rp-btn rp-btn-subtle rp-btn-sm"
                    onClick={() => setBrowseOpen(true)}
                  >
                    <PlusIcon size={12} />
                    <span>Add Files</span>
                  </button>
                )}
              </div>
            )}
          </div>
        </div>
      )}

      {previewTarget && (
        <FilePreviewModal
          filePath={previewTarget.path}
          focusSliceEditor={previewTarget.focusSliceEditor}
          onClose={() => setPreviewTarget(null)}
        />
      )}
    </div>
  );
}
