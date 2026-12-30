import { useState } from 'react';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { usePopover } from '../chrome/usePopover';
import { CheckIcon, ChevronDownIcon, GitBranchIcon, PlusIcon } from '../icons';
import { LaptopIcon } from './agentIcons';
import { useAgentPaneStore } from './agentPaneStore';

export function ExecutionLocationPopover() {
  const { open, setOpen, containerRef } = usePopover(false);
  const vcsStatus = useWorkbenchStore((s) => s.vcsStatus);
  const executionLocation = useAgentPaneStore((s) => s.executionLocation);
  const availableWorktrees = useAgentPaneStore((s) => s.availableWorktrees);
  const setExecutionLocation = useAgentPaneStore((s) => s.setExecutionLocation);
  const createWorktreeOption = useAgentPaneStore((s) => s.createWorktreeOption);

  const [newBranch, setNewBranch] = useState('');
  const [confirmingLocal, setConfirmingLocal] = useState(false);

  const currentBranch = vcsStatus?.branch ?? 'main';
  const isWorktree = executionLocation.mode === 'worktree';

  const handleSelectLocal = () => {
    if (isWorktree && !confirmingLocal) {
      setConfirmingLocal(true);
      return;
    }
    setExecutionLocation({ mode: 'local' });
    setConfirmingLocal(false);
    setOpen(false);
  };

  const handleCreateWorktree = (e: React.FormEvent) => {
    e.preventDefault();
    const trimmed = newBranch.trim();
    if (!trimmed) return;
    createWorktreeOption(trimmed);
    setNewBranch('');
    setConfirmingLocal(false);
    setOpen(false);
  };

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-status-pill is-interactive ${isWorktree ? 'is-active' : ''}`}
        onClick={() => {
          setConfirmingLocal(false);
          setOpen(!open);
        }}
        title={
          isWorktree
            ? `Running in Git worktree ${executionLocation.branch}`
            : `Running in local workspace (${currentBranch})`
        }
        aria-expanded={open}
      >
        {isWorktree ? <GitBranchIcon size={12} /> : <LaptopIcon size={12} />}
        <span className="rp-truncate">
          {isWorktree ? `Worktree · ${executionLocation.label ?? executionLocation.branch}` : 'Local'}
        </span>
        <ChevronDownIcon size={11} />
      </button>

      {open && (
        <div className="rp-popover position-top align-left rp-exec-loc-popover">
          <div className="rp-popover-header">
            <span className="rp-popover-title">Execution Location</span>
            <span className="rp-popover-subtitle rp-mono">{currentBranch}</span>
          </div>

          <div className="rp-popover-body">
            <button
              type="button"
              className={`rp-menu-item ${!isWorktree ? 'is-current' : ''}`}
              onClick={handleSelectLocal}
            >
              <LaptopIcon size={13} />
              <span>Local Workspace</span>
              {!isWorktree && <CheckIcon size={12} className="rp-menu-check" />}
            </button>

            {confirmingLocal && (
              <div className="rp-inline-warn-banner">
                <span>Switch back to Local? Unmerged worktree edits remain on the branch.</span>
                <button
                  type="button"
                  className="rp-btn rp-btn-primary rp-btn-xs"
                  onClick={handleSelectLocal}
                >
                  Confirm
                </button>
              </div>
            )}

            <div className="rp-popover-section">
              <div className="rp-section-caption">
                <span>Git Worktrees</span>
                <span className="rp-pill-badge">{availableWorktrees.length}</span>
              </div>

              {availableWorktrees.length === 0 ? (
                <div className="rp-muted-note">
                  No isolated worktrees attached yet. Create one below to isolate agent edits.
                </div>
              ) : (
                availableWorktrees.map((wt) => {
                  const selected =
                    isWorktree && executionLocation.branch === wt.branch;
                  return (
                    <button
                      key={wt.id}
                      type="button"
                      className={`rp-menu-item ${selected ? 'is-current' : ''}`}
                      onClick={() => {
                        setExecutionLocation({
                          mode: 'worktree',
                          branch: wt.branch,
                          label: wt.label,
                          worktreePath: wt.path,
                        });
                        setConfirmingLocal(false);
                        setOpen(false);
                      }}
                    >
                      <GitBranchIcon size={13} />
                      <span className="rp-truncate">{wt.branch}</span>
                      {selected && <CheckIcon size={12} className="rp-menu-check" />}
                    </button>
                  );
                })
              )}

              <form className="rp-exec-loc-form" onSubmit={handleCreateWorktree}>
                <input
                  type="text"
                  className="rp-input rp-input-xs rp-mono"
                  placeholder="feat/isolated-branch"
                  value={newBranch}
                  onChange={(e) => setNewBranch(e.target.value)}
                />
                <button
                  type="submit"
                  className="rp-btn rp-btn-subtle rp-btn-xs"
                  disabled={!newBranch.trim()}
                >
                  <PlusIcon size={11} />
                  <span>Create</span>
                </button>
              </form>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
