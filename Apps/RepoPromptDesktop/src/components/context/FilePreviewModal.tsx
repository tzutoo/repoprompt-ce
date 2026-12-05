import { useEffect, useMemo, useState } from 'react';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { CodeMirrorViewer } from '../CodeMirrorViewer';
import { CheckIcon, CodeIcon, CopyIcon, LayersIcon, PlusIcon, TrashIcon, XMarkIcon } from '../icons';
import {
  computeEffectiveTokensForFile,
  copyTextToClipboard,
  extractCodeMapOutline,
  extractSlicedContent,
  formatCompactTokens,
  formatSliceRange,
  useContextDrawerStore,
} from './contextDrawerStore';

export interface FilePreviewModalProps {
  /** Workspace relative file path (when previewing a workspace file). */
  filePath?: string | null;
  /** Optional static document mode (e.g., Context Builder generated plan preview). */
  documentTitle?: string;
  documentSubtitle?: string;
  documentContent?: string;
  documentFilePath?: string;
  /** Focus the slice start input automatically when opened via "Edit Slices". */
  focusSliceEditor?: boolean;
  onClose: () => void;
}

export function FilePreviewModal({
  filePath,
  documentTitle,
  documentSubtitle,
  documentContent,
  documentFilePath,
  focusSliceEditor = false,
  onClose,
}: FilePreviewModalProps) {
  const isDocumentMode = documentContent !== undefined;
  const client = useWorkbenchStore((s) => s.client);
  const workspace = useWorkbenchStore((s) => s.workspace);
  const tree = useWorkbenchStore((s) => s.tree);
  const activeFilePath = useWorkbenchStore((s) => s.activeFilePath);
  const activeFileContent = useWorkbenchStore((s) => s.activeFileContent);

  const fileModes = useContextDrawerStore((s) => s.fileModes);
  const fileSlices = useContextDrawerStore((s) => s.fileSlices);
  const setFileMode = useContextDrawerStore((s) => s.setFileMode);
  const addFileSlice = useContextDrawerStore((s) => s.addFileSlice);
  const removeFileSlice = useContextDrawerStore((s) => s.removeFileSlice);
  const clearFileSlices = useContextDrawerStore((s) => s.clearFileSlices);

  const [content, setContent] = useState<string>(
    isDocumentMode
      ? documentContent ?? ''
      : filePath && activeFilePath === filePath
        ? activeFileContent
        : '',
  );
  const [loading, setLoading] = useState<boolean>(!isDocumentMode && Boolean(filePath));
  const [loadError, setLoadError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);

  const [startInput, setStartInput] = useState('1');
  const [endInput, setEndInput] = useState('50');
  const [sliceError, setSliceError] = useState<string | null>(null);

  const resolvedPath = isDocumentMode ? documentFilePath ?? 'plan.md' : filePath ?? '';
  const slices = !isDocumentMode && filePath ? fileSlices[filePath] ?? [] : [];
  const currentMode =
    !isDocumentMode && filePath
      ? fileModes[filePath] ?? (slices.length > 0 ? 'slice' : 'full')
      : 'full';
  const isCodeMapMode = currentMode === 'codemap' || currentMode === 'autoMap';

  const treeEntry = useMemo(
    () => (!isDocumentMode && filePath ? tree.find((e) => !e.isDirectory && e.relativePath === filePath) : undefined),
    [isDocumentMode, filePath, tree],
  );

  // Close on Escape
  useEffect(() => {
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.stopPropagation();
        onClose();
      }
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [onClose]);

  // Load workspace file content via daemon client.readFile
  useEffect(() => {
    if (isDocumentMode) {
      setContent(documentContent ?? '');
      setLoading(false);
      setLoadError(null);
      return;
    }
    if (!filePath) return;

    let cancelled = false;
    setLoading(true);
    setLoadError(null);

    const load = async () => {
      try {
        if (workspace) {
          const result = await client.readFile(filePath);
          if (!cancelled) {
            setContent(result.content);
            setLoading(false);
          }
          return;
        }
        if (!cancelled) {
          setContent(
            activeFilePath === filePath
              ? activeFileContent
              : `// Connect to a workspace daemon to load ${filePath}`,
          );
          setLoading(false);
        }
      } catch (err) {
        if (!cancelled) {
          setLoadError(err instanceof Error ? err.message : String(err));
          setLoading(false);
        }
      }
    };

    void load();
    return () => {
      cancelled = true;
    };
  }, [isDocumentMode, documentContent, filePath, workspace, client, activeFilePath, activeFileContent]);

  const totalLines = useMemo(() => {
    if (!content) return 0;
    return content.split('\n').length;
  }, [content]);

  const displayedContent = useMemo(() => {
    if (isDocumentMode) return content;
    if (isCodeMapMode) {
      return extractCodeMapOutline(content, resolvedPath);
    }
    if (slices.length > 0) {
      return extractSlicedContent(content, slices);
    }
    return content;
  }, [isDocumentMode, isCodeMapMode, content, resolvedPath, slices]);

  const estimatedTokens = useMemo(() => {
    if (isDocumentMode) {
      return Math.max(1, Math.ceil(displayedContent.length / 4));
    }
    const rawTokens = treeEntry?.estimatedTokens ?? Math.ceil(content.length / 4);
    return computeEffectiveTokensForFile(rawTokens, currentMode, slices, Math.max(1, totalLines));
  }, [isDocumentMode, displayedContent, treeEntry, content, currentMode, slices, totalLines]);

  const handleAddSlice = () => {
    if (!filePath) return;
    const start = Number.parseInt(startInput, 10);
    const end = Number.parseInt(endInput, 10);
    const res = addFileSlice(filePath, start, end, totalLines > 0 ? totalLines : undefined);
    if (!res.valid) {
      setSliceError(res.error ?? 'Invalid line range');
      return;
    }
    setSliceError(null);
  };

  const handleCopy = async () => {
    const ok = await copyTextToClipboard(displayedContent);
    if (ok) {
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    }
  };

  const headerTitle = isDocumentMode
    ? documentTitle ?? 'Preview'
    : resolvedPath.split('/').pop() || resolvedPath;

  return (
    <div
      className="rp-modal-scrim rp-ctx-preview-scrim"
      role="dialog"
      aria-modal="true"
      aria-label={`Preview ${headerTitle}`}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) {
          onClose();
        }
      }}
    >
      <div className="rp-modal-dialog rp-ctx-preview-modal">
        <div className="rp-ctx-preview-header">
          <div className="rp-ctx-preview-title-block">
            <div className="rp-ctx-preview-title-row">
              {isCodeMapMode ? <LayersIcon size={15} /> : <CodeIcon size={15} />}
              <h3 className="rp-ctx-preview-title rp-truncate">{headerTitle}</h3>
              <span className="rp-ctx-preview-token-chip rp-mono">
                ~{formatCompactTokens(estimatedTokens)}t
              </span>
              {totalLines > 0 && (
                <span className="rp-ctx-preview-meta-chip rp-mono">
                  {totalLines} {totalLines === 1 ? 'line' : 'lines'}
                </span>
              )}
            </div>
            <div className="rp-ctx-preview-subtitle rp-mono rp-truncate">
              {isDocumentMode ? documentSubtitle ?? resolvedPath : resolvedPath}
            </div>
          </div>

          <div className="rp-ctx-preview-actions">
            {!isDocumentMode && filePath && (
              <div className="rp-segmented" role="group" aria-label="Preview representation">
                <button
                  type="button"
                  className={`rp-segmented-btn ${!isCodeMapMode ? 'is-active' : ''}`}
                  onClick={() => setFileMode(filePath, slices.length > 0 ? 'slice' : 'full')}
                >
                  Full
                </button>
                <button
                  type="button"
                  className={`rp-segmented-btn ${isCodeMapMode ? 'is-active' : ''}`}
                  onClick={() => setFileMode(filePath, 'codemap')}
                >
                  CodeMap
                </button>
              </div>
            )}

            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-sm"
              onClick={() => void handleCopy()}
              disabled={loading || !displayedContent}
            >
              {copied ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
              <span>{copied ? 'Copied' : 'Copy'}</span>
            </button>

            <button
              type="button"
              className="rp-icon-btn rp-icon-btn-sm"
              onClick={onClose}
              aria-label="Close Preview"
              title="Close (Esc)"
            >
              <XMarkIcon size={14} />
            </button>
          </div>
        </div>

        {!isDocumentMode && filePath && (
          <div className="rp-ctx-slice-bar">
            <div className="rp-ctx-slice-bar-top">
              <span className="rp-ctx-slice-label">Line Slices</span>
              <div className="rp-ctx-slice-inputs">
                <label className="rp-ctx-slice-field">
                  <span>Start</span>
                  <input
                    type="number"
                    min={1}
                    max={totalLines > 0 ? totalLines : undefined}
                    className="rp-input rp-input-xs rp-ctx-slice-num"
                    value={startInput}
                    autoFocus={focusSliceEditor}
                    onChange={(e) => setStartInput(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter') handleAddSlice();
                    }}
                  />
                </label>
                <span className="rp-muted">–</span>
                <label className="rp-ctx-slice-field">
                  <span>End</span>
                  <input
                    type="number"
                    min={1}
                    max={totalLines > 0 ? totalLines : undefined}
                    className="rp-input rp-input-xs rp-ctx-slice-num"
                    value={endInput}
                    onChange={(e) => setEndInput(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter') handleAddSlice();
                    }}
                  />
                </label>
                <button
                  type="button"
                  className="rp-btn rp-btn-subtle rp-btn-xs"
                  onClick={handleAddSlice}
                >
                  <PlusIcon size={11} />
                  <span>Add Slice</span>
                </button>
                {slices.length > 0 && (
                  <button
                    type="button"
                    className="rp-btn rp-btn-ghost rp-btn-xs"
                    onClick={() => clearFileSlices(filePath)}
                  >
                    <TrashIcon size={11} />
                    <span>Clear Slices</span>
                  </button>
                )}
              </div>
            </div>

            {(slices.length > 0 || sliceError) && (
              <div className="rp-ctx-slice-chips-row">
                {slices.map((slice) => (
                  <span key={slice.id} className="rp-ctx-slice-chip rp-mono">
                    {formatSliceRange(slice)}
                    <button
                      type="button"
                      className="rp-ctx-slice-chip-remove"
                      onClick={() => removeFileSlice(filePath, slice.id)}
                      aria-label={`Remove slice ${formatSliceRange(slice)}`}
                    >
                      <XMarkIcon size={10} />
                    </button>
                  </span>
                ))}
                {sliceError && <span className="rp-ctx-slice-error">{sliceError}</span>}
              </div>
            )}
          </div>
        )}

        <div className="rp-ctx-preview-body">
          {loading ? (
            <div className="rp-ctx-preview-status">Loading file contents…</div>
          ) : loadError ? (
            <div className="rp-ctx-preview-status is-error">Failed to load file: {loadError}</div>
          ) : (
            <CodeMirrorViewer filePath={resolvedPath} content={displayedContent} />
          )}
        </div>
      </div>
    </div>
  );
}
