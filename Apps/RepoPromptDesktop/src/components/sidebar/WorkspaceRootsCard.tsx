import { open as openDialog } from '@tauri-apps/plugin-dialog';
import { useState } from 'react';
import { basenameOfPath, useWorkbenchStore } from '../../store/workbenchStore';
import { formatShortcut } from '../../theme/shortcuts';
import { resolveWorkspaceColorCssVar } from '../../theme/workspaceColors';
import { usePopover } from '../chrome/usePopover';
import {
  CheckIcon,
  ChevronDownIcon,
  ChevronUpIcon,
  ExitIcon,
  FolderIcon,
  GearIcon,
  GitMergeIcon,
  PlusIcon,
  XMarkIcon,
} from '../icons';
import { BranchSwitchPopover } from './BranchSwitchPopover';
import { CodeMapIndexPopover } from './CodeMapIndexPopover';
import { ModelsQuickPopover } from './ModelsQuickPopover';
import { PermissionsQuickPopover } from './PermissionsQuickPopover';

export function WorkspaceRootsCard() {
  const workspace = useWorkbenchStore((s) => s.workspace);
  const workspaceColorId = useWorkbenchStore((s) => s.workspaceColorId);
  const recentWorkspaces = useWorkbenchStore((s) => s.recentWorkspaces);
  const vcsStatus = useWorkbenchStore((s) => s.vcsStatus);
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const sessionMeta = useWorkbenchStore((s) => s.sessionMeta);

  const openWorkspace = useWorkbenchStore((s) => s.openWorkspace);
  const exitWorkspace = useWorkbenchStore((s) => s.exitWorkspace);
  const addExtraRootPath = useWorkbenchStore((s) => s.addExtraRootPath);
  const removeExtraRootPath = useWorkbenchStore((s) => s.removeExtraRootPath);
  const moveRootPath = useWorkbenchStore((s) => s.moveRootPath);
  const openModal = useWorkbenchStore((s) => s.openModal);
  const getAllRootPaths = useWorkbenchStore((s) => s.getAllRootPaths);

  const pickerPopover = usePopover(false);
  const [addingInlinePath, setAddingInlinePath] = useState(false);
  const [inlineRootDraft, setInlineRootDraft] = useState('');

  const rootPaths = getAllRootPaths();
  const wsDotColor = resolveWorkspaceColorCssVar(workspaceColorId);
  const activeMeta = activeAgentSession
    ? sessionMeta[activeAgentSession.summary.id]
    : undefined;

  const handleAddFolder = async () => {
    try {
      const selected = await openDialog({ directory: true, multiple: false });
      if (typeof selected === 'string' && selected) {
        addExtraRootPath(selected);
        return;
      }
    } catch {
      // Fallback for non-Tauri browser preview
      setAddingInlinePath(true);
    }
  };

  const commitInlineRoot = () => {
    if (inlineRootDraft.trim()) {
      addExtraRootPath(inlineRootDraft.trim());
    }
    setInlineRootDraft('');
    setAddingInlinePath(false);
  };

  return (
    <section className="rp-roots-card" aria-label="Workspace Roots">
      {/* Card Header: Workspace picker, CodeMap ring, Exit */}
      <div className="rp-roots-card-header">
        <div className="rp-popover-anchor rp-roots-picker-anchor" ref={pickerPopover.containerRef}>
          <button
            type="button"
            className={`rp-roots-picker-btn ${pickerPopover.open ? 'is-open' : ''}`}
            onClick={() => pickerPopover.setOpen((v) => !v)}
            aria-expanded={pickerPopover.open}
            aria-haspopup="menu"
            title="Switch workspace"
          >
            <span
              className={`rp-ws-dot ${wsDotColor ? '' : 'is-none'}`}
              style={wsDotColor ? { backgroundColor: wsDotColor } : undefined}
            />
            <span className="rp-roots-ws-name">{workspace?.name ?? 'Workspace'}</span>
            <ChevronDownIcon size={12} className="rp-muted" />
          </button>

          {pickerPopover.open && (
            <div
              className="rp-popover rp-menu-popover align-left position-top"
              role="menu"
              aria-label="Switch Workspace"
            >
              <div className="rp-menu-section-label">Workspaces</div>
              {recentWorkspaces.map((entry) => {
                const isCurrent = workspace?.rootPaths[0] === entry.rootPaths[0];
                const dot = resolveWorkspaceColorCssVar(entry.colorId);
                return (
                  <button
                    key={entry.id}
                    type="button"
                    role="menuitem"
                    className={`rp-menu-item ${isCurrent ? 'is-current' : ''}`}
                    onClick={() => {
                      pickerPopover.setOpen(false);
                      if (!isCurrent && entry.rootPaths[0]) {
                        void openWorkspace(entry.rootPaths[0]);
                      }
                    }}
                  >
                    <span
                      className={`rp-ws-dot ${dot ? '' : 'is-none'}`}
                      style={dot ? { backgroundColor: dot } : undefined}
                    />
                    <span className="rp-truncate">{entry.name}</span>
                    {isCurrent && <CheckIcon size={12} className="rp-menu-check" />}
                  </button>
                );
              })}

              <div className="rp-menu-divider" />
              <button
                type="button"
                role="menuitem"
                className="rp-menu-item"
                onClick={() => {
                  pickerPopover.setOpen(false);
                  openModal('settings', 'manageWorkspaces');
                }}
              >
                <span>Manage Workspaces...</span>
              </button>
            </div>
          )}
        </div>

        <div className="rp-roots-header-actions">
          <CodeMapIndexPopover />
          <button
            type="button"
            className="rp-icon-btn rp-icon-btn-sm"
            onClick={() => exitWorkspace()}
            title="Exit Workspace to Launcher"
            aria-label="Exit Workspace"
          >
            <ExitIcon size={13} />
          </button>
        </div>
      </div>

      {/* Scrollable Multi-Root List */}
      <div className="rp-roots-list" role="list">
        {rootPaths.map((rootPath, index) => {
          const isPrimary = index === 0;
          const folderName = basenameOfPath(rootPath);
          const showGit = isPrimary && vcsStatus?.isGitRepo;
          const branchName = vcsStatus?.branch ?? 'detached';
          const isDirty = Boolean(vcsStatus && !vcsStatus.clean);
          const dirtyCount = vcsStatus?.entries.length ?? 0;

          return (
            <div key={rootPath} className="rp-root-row" role="listitem" title={rootPath}>
              <div className="rp-root-row-top">
                <FolderIcon size={13} className="rp-root-folder-icon" />
                <span className="rp-root-name">{folderName}</span>
                {isPrimary && <span className="rp-primary-badge">PRIMARY</span>}

                {!isPrimary && (
                  <div className="rp-root-hover-actions">
                    <button
                      type="button"
                      className="rp-tiny-icon-btn"
                      onClick={() => moveRootPath(rootPath, 'up')}
                      disabled={index <= 1}
                      title="Move root up"
                      aria-label={`Move ${folderName} up`}
                    >
                      <ChevronUpIcon size={10} />
                    </button>
                    <button
                      type="button"
                      className="rp-tiny-icon-btn"
                      onClick={() => moveRootPath(rootPath, 'down')}
                      disabled={index === rootPaths.length - 1}
                      title="Move root down"
                      aria-label={`Move ${folderName} down`}
                    >
                      <ChevronDownIcon size={10} />
                    </button>
                    <button
                      type="button"
                      className="rp-tiny-icon-btn is-danger"
                      onClick={() => removeExtraRootPath(rootPath)}
                      title="Remove root folder"
                      aria-label={`Remove ${folderName}`}
                    >
                      <XMarkIcon size={10} />
                    </button>
                  </div>
                )}
              </div>

              {(showGit || (isPrimary && (activeMeta?.worktreeLabel || activeMeta?.mergeAttention))) && (
                <div className="rp-root-capsules">
                  {showGit && (
                    <BranchSwitchPopover
                      rootName={folderName}
                      currentBranch={branchName}
                      isDirty={isDirty}
                      dirtyCount={dirtyCount}
                    />
                  )}
                  {isPrimary && activeMeta?.worktreeLabel && (
                    <span className="rp-wt-capsule" title={`Worktree: ${activeMeta.worktreeLabel}`}>
                      WT {activeMeta.worktreeLabel}
                    </span>
                  )}
                  {isPrimary && activeMeta?.mergeAttention && (
                    <span
                      className={`rp-merge-capsule tone-${activeMeta.mergeAttention}`}
                      title="Worktree merge requires attention"
                    >
                      <GitMergeIcon size={10} />
                      <span>MERGE → {activeMeta.mergeTargetBranch ?? branchName}</span>
                    </span>
                  )}
                </div>
              )}
            </div>
          );
        })}

        {addingInlinePath ? (
          <div className="rp-inline-add-root">
            <input
              type="text"
              className="rp-input rp-input-xs"
              placeholder="Folder path..."
              autoFocus
              value={inlineRootDraft}
              onChange={(e) => setInlineRootDraft(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Enter') commitInlineRoot();
                if (e.key === 'Escape') {
                  setInlineRootDraft('');
                  setAddingInlinePath(false);
                }
              }}
              onBlur={commitInlineRoot}
            />
          </div>
        ) : (
          <button
            type="button"
            className="rp-add-folder-btn"
            onClick={() => void handleAddFolder()}
          >
            <PlusIcon size={12} />
            <span>Add Folder</span>
          </button>
        )}
      </div>

      {/* Bottom Action Strip: Models | Permissions | Settings */}
      <div className="rp-roots-bottom-bar">
        <div className="rp-roots-bottom-left">
          <ModelsQuickPopover />
          <PermissionsQuickPopover />
        </div>
        <button
          type="button"
          className="rp-icon-btn rp-icon-btn-sm"
          onClick={() => openModal('settings', 'overview')}
          title={`Settings (${formatShortcut('openSettings')})`}
          aria-label="Open Settings"
        >
          <GearIcon size={13} />
        </button>
      </div>
    </section>
  );
}
