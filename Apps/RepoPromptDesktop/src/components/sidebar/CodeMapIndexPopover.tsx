import { basenameOfPath, useWorkbenchStore } from '../../store/workbenchStore';
import { PauseIcon, PlayIcon, RefreshIcon } from '../icons';
import { usePopover } from '../chrome/usePopover';

export function CodeMapIndexPopover() {
  const codeMapState = useWorkbenchStore((s) => s.codeMapState);
  const toggleCodeMapPause = useWorkbenchStore((s) => s.toggleCodeMapPause);
  const retryCodeMapIndex = useWorkbenchStore((s) => s.retryCodeMapIndex);
  const getAllRootPaths = useWorkbenchStore((s) => s.getAllRootPaths);

  const { open, setOpen, containerRef } = usePopover(false);
  const rootPaths = getAllRootPaths();

  const pct = Math.round(Math.max(0, Math.min(1, codeMapState.progress)) * 100);
  const radius = 6.5;
  const circumference = 2 * Math.PI * radius;
  const dashOffset = circumference * (1 - pct / 100);

  const statusLabel =
    codeMapState.status === 'ready'
      ? 'Indexed'
      : codeMapState.status === 'indexing'
        ? `Indexing ${pct}%`
        : codeMapState.status === 'paused'
          ? 'Paused'
          : codeMapState.status === 'error'
            ? 'Error'
            : 'Idle';

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-codemap-ring-pill ${open ? 'is-open' : ''} status-${codeMapState.status}`}
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
        aria-haspopup="dialog"
        title={`CodeMap Index: ${statusLabel} (${codeMapState.indexedFiles}/${codeMapState.totalFiles} files)`}
      >
        <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
          <circle
            cx="8"
            cy="8"
            r={radius}
            fill="none"
            stroke="currentColor"
            strokeOpacity="0.22"
            strokeWidth="2"
          />
          <circle
            cx="8"
            cy="8"
            r={radius}
            fill="none"
            stroke="currentColor"
            strokeWidth="2"
            strokeLinecap="round"
            strokeDasharray={circumference}
            strokeDashoffset={dashOffset}
            transform="rotate(-90 8 8)"
          />
        </svg>
        <span className="rp-codemap-pill-text">{codeMapState.indexedFiles}</span>
      </button>

      {open && (
        <div
          className="rp-popover rp-codemap-popover align-right position-top"
          role="dialog"
          aria-label="CodeMap Indexing Status"
        >
          <div className="rp-popover-header">
            <span className="rp-popover-title">CodeMap Indexing</span>
            <span className="rp-popover-subtitle">{statusLabel}</span>
          </div>

          <div className="rp-popover-body">
            <div className="rp-progress-bar">
              <div className="rp-progress-fill" style={{ width: `${pct}%` }} />
            </div>

            <div className="rp-kv-row">
              <span className="rp-kv-label">Files Indexed</span>
              <span className="rp-kv-value rp-mono">
                {codeMapState.indexedFiles} / {codeMapState.totalFiles}
              </span>
            </div>

            {rootPaths.length > 0 && (
              <div className="rp-popover-section">
                <div className="rp-section-caption">
                  <span>Workspace Roots</span>
                </div>
                <ul className="rp-mini-list">
                  {rootPaths.map((root, idx) => (
                    <li key={root} className="rp-mini-list-row">
                      <span className="rp-truncate">{basenameOfPath(root)}</span>
                      <span className="rp-mono rp-muted">
                        {idx === 0 ? `${codeMapState.indexedFiles} files` : 'pending'}
                      </span>
                    </li>
                  ))}
                </ul>
              </div>
            )}
          </div>

          <div className="rp-popover-footer rp-btn-row">
            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-sm"
              onClick={() => toggleCodeMapPause()}
            >
              {codeMapState.status === 'paused' ? (
                <>
                  <PlayIcon size={12} />
                  <span>Resume</span>
                </>
              ) : (
                <>
                  <PauseIcon size={12} />
                  <span>Pause</span>
                </>
              )}
            </button>
            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-sm"
              onClick={() => retryCodeMapIndex()}
            >
              <RefreshIcon size={12} />
              <span>Retry</span>
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
