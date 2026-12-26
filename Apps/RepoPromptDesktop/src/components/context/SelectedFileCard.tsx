import { useState } from 'react';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { usePopover } from '../chrome/usePopover';
import {
  CheckIcon,
  CodeIcon,
  CopyIcon,
  EllipsisIcon,
  EyeIcon,
  LayersIcon,
  SlidersIcon,
  TrashIcon,
  XMarkIcon,
} from '../icons';
import {
  SelectedFileItem,
  copyTextToClipboard,
  extractCodeMapOutline,
  extractSlicedContent,
  formatCompactTokens,
  formatSliceRangesBadge,
  useContextDrawerStore,
} from './contextDrawerStore';

interface SelectedFileCardProps {
  item: SelectedFileItem;
  onPreview: (relativePath: string, focusSliceEditor?: boolean) => void;
}

function formatContextPercent(percent: number): string {
  if (percent <= 0) return '0%';
  if (percent < 0.01) return '<1%';
  return `${Math.round(percent * 100)}%`;
}

export function SelectedFileCard({ item, onPreview }: SelectedFileCardProps) {
  const client = useWorkbenchStore((s) => s.client);
  const workspace = useWorkbenchStore((s) => s.workspace);
  const toggleSelectFile = useWorkbenchStore((s) => s.toggleSelectFile);

  const setFileMode = useContextDrawerStore((s) => s.setFileMode);
  const clearFileSlices = useContextDrawerStore((s) => s.clearFileSlices);

  const overflow = usePopover(false);
  const [copyState, setCopyState] = useState<'idle' | 'copying' | 'copied'>('idle');

  const isCodeMap = item.mode === 'codemap' || item.mode === 'autoMap';
  const sliceBadge = formatSliceRangesBadge(item.slices, true);
  const sliceFullList = formatSliceRangesBadge(item.slices, false);

  const handleCopyContent = async () => {
    if (copyState === 'copying') return;
    setCopyState('copying');
    try {
      let text = '';
      if (workspace) {
        const res = await client.readFile(item.relativePath);
        text = isCodeMap
          ? extractCodeMapOutline(res.content, item.relativePath)
          : item.slices.length > 0
            ? extractSlicedContent(res.content, item.slices)
            : res.content;
      } else {
        text = item.relativePath;
      }
      await copyTextToClipboard(text);
      setCopyState('copied');
      setTimeout(() => setCopyState('idle'), 1400);
    } catch {
      setCopyState('idle');
    }
  };

  return (
    <div
      className={`rp-ctx-file-card ${isCodeMap ? 'is-codemap' : ''} ${
        overflow.open ? 'has-open-menu' : ''
      }`}
      data-testid={`selected-file-card-${item.relativePath}`}
    >
      <div className={`rp-ctx-file-card-icon ${isCodeMap ? 'is-codemap' : ''}`}>
        {isCodeMap ? <LayersIcon size={14} /> : <CodeIcon size={14} />}
      </div>

      <div className="rp-ctx-file-card-content">
        <div className="rp-ctx-file-card-title-row">
          <span
            className="rp-ctx-file-card-name rp-truncate"
            title={item.relativePath}
          >
            {item.name}
          </span>

          {item.showRootPill && item.rootName && (
            <span
              className="rp-ctx-root-pill"
              title={`Workspace root: ${item.rootName}`}
            >
              {item.rootName}
            </span>
          )}

          {isCodeMap && (
            <span className="rp-ctx-mode-pill is-map">
              {item.mode === 'autoMap' ? 'Auto Map' : 'Map'}
            </span>
          )}

          {sliceBadge && !isCodeMap && (
            <button
              type="button"
              className="rp-ctx-slice-badge rp-mono"
              title={`Slices: ${sliceFullList} (click to edit)`}
              onClick={() => onPreview(item.relativePath, true)}
            >
              {sliceBadge}
            </button>
          )}
        </div>

        <div className="rp-ctx-file-card-detail-row">
          <div className="rp-ctx-file-card-metrics rp-mono rp-truncate" title={item.relativePath}>
            <span className="rp-ctx-metric-strong">~{formatCompactTokens(item.estimatedTokens)}</span>
            <span className="rp-ctx-metric-dot">·</span>
            <span>{formatContextPercent(item.contextPercent)}</span>
            {!isCodeMap && (
              <>
                <span className="rp-ctx-metric-dot">·</span>
                <span>{item.estimatedLines}L</span>
              </>
            )}
            {item.directoryPath && (
              <>
                <span className="rp-ctx-metric-dot">·</span>
                <span className="rp-ctx-metric-path rp-truncate">{item.directoryPath}</span>
              </>
            )}
          </div>

          <div className="rp-ctx-file-card-actions">
            <button
              type="button"
              className="rp-tiny-icon-btn"
              onClick={() => onPreview(item.relativePath, false)}
              title="Preview file & slices"
              aria-label={`Preview ${item.name}`}
            >
              <EyeIcon size={12} />
            </button>

            <button
              type="button"
              className="rp-tiny-icon-btn"
              onClick={() => void handleCopyContent()}
              title={copyState === 'copied' ? 'Copied to clipboard' : 'Copy file content'}
              aria-label={`Copy ${item.name}`}
            >
              {copyState === 'copied' ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
            </button>

            <div className="rp-popover-anchor" ref={overflow.containerRef}>
              <button
                type="button"
                className={`rp-tiny-icon-btn ${overflow.open ? 'is-open' : ''}`}
                onClick={() => overflow.setOpen((prev) => !prev)}
                title="More actions"
                aria-label={`More actions for ${item.name}`}
                aria-expanded={overflow.open}
              >
                <EllipsisIcon size={12} />
              </button>

              {overflow.open && (
                <div className="rp-popover align-right rp-ctx-card-menu" role="menu">
                  {(isCodeMap || item.slices.length > 0) && (
                    <button
                      type="button"
                      role="menuitem"
                      className="rp-ctx-menu-item"
                      onClick={() => {
                        setFileMode(item.relativePath, 'full');
                        overflow.setOpen(false);
                      }}
                    >
                      <CodeIcon size={12} />
                      <span>Promote to Full</span>
                    </button>
                  )}

                  {!isCodeMap && (
                    <button
                      type="button"
                      role="menuitem"
                      className="rp-ctx-menu-item"
                      onClick={() => {
                        setFileMode(item.relativePath, 'codemap');
                        overflow.setOpen(false);
                      }}
                    >
                      <LayersIcon size={12} />
                      <span>Demote to CodeMap</span>
                    </button>
                  )}

                  <button
                    type="button"
                    role="menuitem"
                    className="rp-ctx-menu-item"
                    onClick={() => {
                      overflow.setOpen(false);
                      onPreview(item.relativePath, true);
                    }}
                  >
                    <SlidersIcon size={12} />
                    <span>Edit Slices…</span>
                  </button>

                  {item.slices.length > 0 && (
                    <button
                      type="button"
                      role="menuitem"
                      className="rp-ctx-menu-item is-danger"
                      onClick={() => {
                        clearFileSlices(item.relativePath);
                        overflow.setOpen(false);
                      }}
                    >
                      <TrashIcon size={12} />
                      <span>Clear Slices</span>
                    </button>
                  )}
                </div>
              )}
            </div>

            <button
              type="button"
              className="rp-tiny-icon-btn is-danger"
              onClick={() => void toggleSelectFile(item.relativePath)}
              title="Remove from selection"
              aria-label={`Remove ${item.name}`}
            >
              <XMarkIcon size={12} />
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
