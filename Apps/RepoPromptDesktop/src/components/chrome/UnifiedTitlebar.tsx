import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { useEffect, useRef, useState } from 'react';
import { evaluateUpgradeDecision } from '../../protocol/daemonClient';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { formatShortcut, isMacPlatform } from '../../theme/shortcuts';
import {
  ArchiveIcon,
  ArrowRightLeftIcon,
  CopyIcon,
  EllipsisIcon,
  GearIcon,
  MaximizeIcon,
  MinusIcon,
  PinIcon,
  SidebarLeftIcon,
  SquareAndPencilIcon,
  TrashIcon,
  XMarkIcon,
} from '../icons';
import { MCPServerTogglePopover } from './MCPServerTogglePopover';
import { WorkspaceStickerPopover } from './WorkspaceStickerPopover';
import { usePopover } from './usePopover';

const EXPECTED_BUILD_VERSION = '0.1.0';

export function UnifiedTitlebar() {
  const hello = useWorkbenchStore((s) => s.hello);
  const sidebarOpen = useWorkbenchStore((s) => s.sidebarOpen);
  const toggleSidebar = useWorkbenchStore((s) => s.toggleSidebar);
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const pinnedSessionIds = useWorkbenchStore((s) => s.pinnedSessionIds);
  const customSessionTitles = useWorkbenchStore((s) => s.customSessionTitles);
  const titleCopiedNotice = useWorkbenchStore((s) => s.titleCopiedNotice);
  const renameTitleNonce = useWorkbenchStore((s) => s.renameTitleNonce);

  const createAgentSession = useWorkbenchStore((s) => s.createAgentSession);
  const pinSession = useWorkbenchStore((s) => s.pinSession);
  const stashSession = useWorkbenchStore((s) => s.stashSession);
  const renameSession = useWorkbenchStore((s) => s.renameSession);
  const handoffSession = useWorkbenchStore((s) => s.handoffSession);
  const deleteSession = useWorkbenchStore((s) => s.deleteSession);
  const showTitleCopiedNotice = useWorkbenchStore((s) => s.showTitleCopiedNotice);
  const openModal = useWorkbenchStore((s) => s.openModal);

  const isMac = isMacPlatform();
  const optionsMenu = usePopover(false);
  const [isRenaming, setIsRenaming] = useState(false);
  const [renameDraft, setRenameDraft] = useState('');
  const [confirmDelete, setConfirmDelete] = useState(false);
  const renameInputRef = useRef<HTMLInputElement | null>(null);

  const activeId = activeAgentSession?.summary.id ?? null;
  const effectiveTitle = activeAgentSession
    ? (customSessionTitles[activeAgentSession.summary.id] ?? activeAgentSession.summary.title)
    : 'RepoPrompt CE';
  const isPinned = activeId ? pinnedSessionIds.includes(activeId) : false;

  const upgradeDecision = hello
    ? evaluateUpgradeDecision(hello, EXPECTED_BUILD_VERSION)
    : null;
  const deferredUpgradeRuns =
    upgradeDecision?.kind === 'deferUpgradeActiveRuns'
      ? upgradeDecision.activeRunCount
      : null;

  useEffect(() => {
    if (renameTitleNonce > 0 && activeId) {
      setRenameDraft(effectiveTitle);
      setIsRenaming(true);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [renameTitleNonce]);

  useEffect(() => {
    if (isRenaming) {
      renameInputRef.current?.focus();
      renameInputRef.current?.select();
    }
  }, [isRenaming]);

  useEffect(() => {
    setIsRenaming(false);
    setConfirmDelete(false);
  }, [activeId]);

  const commitRename = () => {
    if (activeId && renameDraft.trim()) {
      renameSession(activeId, renameDraft.trim());
    }
    setIsRenaming(false);
  };

  const handleCopySessionId = async () => {
    if (!activeId) return;
    try {
      await writeText(activeId);
    } catch {
      await navigator.clipboard?.writeText(activeId);
    }
    optionsMenu.setOpen(false);
    showTitleCopiedNotice('Copied ID');
  };

  const handleWindowControl = async (action: 'minimize' | 'maximize' | 'close') => {
    try {
      const win = getCurrentWindow();
      if (action === 'minimize') await win.minimize();
      else if (action === 'maximize') await win.toggleMaximize();
      else await win.close();
    } catch {
      // Safe no-op outside Tauri webview (e.g., Vite browser preview / tests)
    }
  };

  return (
    <header
      className={`rp-titlebar ${isMac ? 'is-macos' : 'is-non-macos'}`}
      data-tauri-drag-region=""
    >
      {/* Leading Cluster */}
      <div className="rp-titlebar-leading">
        <button
          type="button"
          className={`rp-icon-btn ${sidebarOpen ? 'is-active' : ''}`}
          onClick={() => toggleSidebar()}
          title={`Toggle Sidebar (${formatShortcut('toggleSidebar')})`}
          aria-label="Toggle Sessions Sidebar"
          aria-pressed={sidebarOpen}
        >
          <SidebarLeftIcon size={15} />
        </button>

        {!sidebarOpen && (
          <>
            <button
              type="button"
              className="rp-icon-btn"
              onClick={() => void createAgentSession(activeProviderId)}
              title={`New Session (${formatShortcut('newSession')})`}
              aria-label="New Agent Session"
            >
              <SquareAndPencilIcon size={15} />
            </button>
            <WorkspaceStickerPopover compact align="left" />
          </>
        )}
      </div>

      {/* Center Cluster: AgentChatTitleClusterView (maxWidth 520px) */}
      <div className="rp-titlebar-center" data-tauri-drag-region="">
        <div className="rp-title-cluster">
          {isRenaming && activeId ? (
            <input
              ref={renameInputRef}
              type="text"
              className="rp-title-rename-input"
              value={renameDraft}
              aria-label="Rename active session"
              onChange={(e) => setRenameDraft(e.target.value)}
              onBlur={commitRename}
              onKeyDown={(e) => {
                if (e.key === 'Enter') {
                  e.preventDefault();
                  commitRename();
                } else if (e.key === 'Escape') {
                  e.preventDefault();
                  setIsRenaming(false);
                }
              }}
            />
          ) : (
            <button
              type="button"
              className={`rp-title-label-btn ${activeId ? 'is-editable' : ''}`}
              onClick={() => {
                if (!activeId) return;
                setRenameDraft(effectiveTitle);
                setIsRenaming(true);
              }}
              title={activeId ? 'Click to rename session' : effectiveTitle}
              disabled={!activeId}
            >
              <span className="rp-title-text">{effectiveTitle}</span>
            </button>
          )}

          {activeId && (
            <div className="rp-popover-anchor" ref={optionsMenu.containerRef}>
              <button
                type="button"
                className={`rp-icon-btn rp-title-options-btn ${optionsMenu.open ? 'is-open' : ''}`}
                onClick={() => {
                  setConfirmDelete(false);
                  optionsMenu.setOpen((v) => !v);
                }}
                aria-label="Chat Options"
                aria-expanded={optionsMenu.open}
                title="Chat Options"
              >
                <EllipsisIcon size={14} />
              </button>

              {optionsMenu.open && (
                <div className="rp-popover rp-menu-popover align-center" role="menu">
                  <button
                    type="button"
                    role="menuitem"
                    className="rp-menu-item"
                    onClick={() => {
                      pinSession(activeId);
                      optionsMenu.setOpen(false);
                    }}
                  >
                    <PinIcon size={13} />
                    <span>{isPinned ? 'Unpin Session' : 'Pin Session'}</span>
                    <kbd className="rp-menu-kbd">{formatShortcut('pinSession')}</kbd>
                  </button>

                  <button
                    type="button"
                    role="menuitem"
                    className="rp-menu-item"
                    onClick={() => {
                      optionsMenu.setOpen(false);
                      setRenameDraft(effectiveTitle);
                      setIsRenaming(true);
                    }}
                  >
                    <SquareAndPencilIcon size={13} />
                    <span>Rename</span>
                    <kbd className="rp-menu-kbd">{formatShortcut('renameSession')}</kbd>
                  </button>

                  <button
                    type="button"
                    role="menuitem"
                    className="rp-menu-item"
                    onClick={() => {
                      stashSession(activeId);
                      optionsMenu.setOpen(false);
                    }}
                  >
                    <ArchiveIcon size={13} />
                    <span>Stash Session</span>
                    <kbd className="rp-menu-kbd">{formatShortcut('closeOrStashSession')}</kbd>
                  </button>

                  <button
                    type="button"
                    role="menuitem"
                    className="rp-menu-item"
                    onClick={() => {
                      optionsMenu.setOpen(false);
                      void handoffSession(activeId);
                    }}
                  >
                    <ArrowRightLeftIcon size={13} />
                    <span>Handoff</span>
                    <kbd className="rp-menu-kbd">{formatShortcut('handoffSession')}</kbd>
                  </button>

                  <button
                    type="button"
                    role="menuitem"
                    className="rp-menu-item"
                    onClick={() => void handleCopySessionId()}
                  >
                    <CopyIcon size={13} />
                    <span>Copy Session ID</span>
                    <kbd className="rp-menu-kbd">{formatShortcut('copySessionId')}</kbd>
                  </button>

                  <div className="rp-menu-divider" />

                  {confirmDelete ? (
                    <div className="rp-menu-confirm-row">
                      <span>Delete session?</span>
                      <button
                        type="button"
                        className="rp-btn rp-btn-danger rp-btn-xs"
                        onClick={() => {
                          deleteSession(activeId);
                          setConfirmDelete(false);
                          optionsMenu.setOpen(false);
                        }}
                      >
                        Confirm
                      </button>
                    </div>
                  ) : (
                    <button
                      type="button"
                      role="menuitem"
                      className="rp-menu-item is-danger"
                      onClick={() => setConfirmDelete(true)}
                    >
                      <TrashIcon size={13} />
                      <span>Delete Session...</span>
                    </button>
                  )}
                </div>
              )}
            </div>
          )}

          {titleCopiedNotice && (
            <span className="rp-title-copied-notice" role="status">
              {titleCopiedNotice}
            </span>
          )}
        </div>
      </div>

      {/* Trailing Cluster */}
      <div className="rp-titlebar-trailing">
        {deferredUpgradeRuns !== null && (
          <span
            className="rp-upgrade-pill"
            title="Daemon upgrade deferred until active agent runs complete"
          >
            Upgrade deferred ({deferredUpgradeRuns} active)
          </span>
        )}

        <MCPServerTogglePopover />

        <button
          type="button"
          className="rp-icon-btn"
          onClick={() => openModal('settings', 'overview')}
          title={`Settings (${formatShortcut('openSettings')})`}
          aria-label="Open Settings"
        >
          <GearIcon size={14} />
        </button>

        {!isMac && (
          <div className="rp-win-controls" aria-label="Window controls">
            <button
              type="button"
              className="rp-win-btn"
              onClick={() => void handleWindowControl('minimize')}
              aria-label="Minimize window"
            >
              <MinusIcon size={12} />
            </button>
            <button
              type="button"
              className="rp-win-btn"
              onClick={() => void handleWindowControl('maximize')}
              aria-label="Toggle maximize window"
            >
              <MaximizeIcon size={11} />
            </button>
            <button
              type="button"
              className="rp-win-btn is-close"
              onClick={() => void handleWindowControl('close')}
              aria-label="Close window"
            >
              <XMarkIcon size={12} />
            </button>
          </div>
        )}
      </div>
    </header>
  );
}
