import { useState } from 'react';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { AlertTriangleIcon, CheckIcon, GitBranchIcon } from '../icons';
import { usePopover } from '../chrome/usePopover';

interface BranchSwitchPopoverProps {
  rootName: string;
  currentBranch: string;
  isDirty: boolean;
  dirtyCount: number;
}

export function BranchSwitchPopover({
  rootName,
  currentBranch,
  isDirty,
  dirtyCount,
}: BranchSwitchPopoverProps) {
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const { open, setOpen, containerRef } = usePopover(false);
  const [selectedBranch, setSelectedBranch] = useState(currentBranch);
  const [switchNotice, setSwitchNotice] = useState<string | null>(null);

  const isRunning = activeAgentSession?.summary.status === 'running';
  const branchCandidates = Array.from(
    new Set([currentBranch, 'main', 'develop'].filter(Boolean)),
  );

  const handleSelectBranch = (branch: string) => {
    setSelectedBranch(branch);
    if (branch === currentBranch) {
      setSwitchNotice(null);
      setOpen(false);
      return;
    }
    setSwitchNotice(
      `Branch checkout to "${branch}" requires daemon v2 vcs.switch_branch RPC.`,
    );
  };

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-branch-capsule ${open ? 'is-open' : ''}`}
        onClick={(e) => {
          e.stopPropagation();
          setSwitchNotice(null);
          setOpen((v) => !v);
        }}
        aria-expanded={open}
        aria-haspopup="dialog"
        title={`Git branch for ${rootName}: ${currentBranch}${isDirty ? ` (${dirtyCount} modified)` : ''}`}
      >
        <GitBranchIcon size={11} />
        <span className="rp-branch-name">{currentBranch}</span>
        {isDirty && <span className="rp-branch-dirty-dot" aria-label="Dirty working tree" />}
      </button>

      {open && (
        <div
          className="rp-popover rp-branch-popover align-left position-top"
          role="dialog"
          aria-label={`Switch Git branch for ${rootName}`}
          onClick={(e) => e.stopPropagation()}
        >
          <div className="rp-popover-header">
            <span className="rp-popover-title">Switch Branch</span>
            <span className="rp-popover-subtitle rp-truncate">{rootName}</span>
          </div>

          <div className="rp-popover-body">
            {isDirty && (
              <div className="rp-inline-warn-banner">
                <AlertTriangleIcon size={13} />
                <span>
                  Working tree has {dirtyCount} uncommitted change{dirtyCount === 1 ? '' : 's'}.
                  Preflight check recommended before switching.
                </span>
              </div>
            )}

            {isRunning && (
              <div className="rp-inline-warn-banner">
                <AlertTriangleIcon size={13} />
                <span>An agent run is currently active in this workspace.</span>
              </div>
            )}

            <div className="rp-branch-list" role="listbox" aria-label="Branches">
              {branchCandidates.map((branch) => {
                const isCurrent = branch === currentBranch;
                return (
                  <button
                    key={branch}
                    type="button"
                    role="option"
                    aria-selected={branch === selectedBranch}
                    className={`rp-menu-item ${isCurrent ? 'is-current' : ''}`}
                    onClick={() => handleSelectBranch(branch)}
                  >
                    <GitBranchIcon size={12} />
                    <span className="rp-truncate">{branch}</span>
                    {isCurrent && <CheckIcon size={12} className="rp-menu-check" />}
                  </button>
                );
              })}
            </div>

            {switchNotice && <div className="rp-muted-note">{switchNotice}</div>}
          </div>
        </div>
      )}
    </div>
  );
}
