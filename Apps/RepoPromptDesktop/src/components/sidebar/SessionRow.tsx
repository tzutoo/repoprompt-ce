import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { useEffect, useRef, useState } from 'react';
import { DaemonAgentSessionSummary } from '../../protocol/daemonClient';
import {
  SessionGroup,
  SessionMetaOverlay,
  getProviderBadge,
  useWorkbenchStore,
} from '../../store/workbenchStore';
import {
  ArchiveIcon,
  ArrowRightLeftIcon,
  CheckIcon,
  ChevronDownIcon,
  ChevronRightIcon,
  CopyIcon,
  EyeIcon,
  FolderIcon,
  PinIcon,
  ShieldIcon,
  SquareAndPencilIcon,
  TrashIcon,
} from '../icons';

interface SessionRowProps {
  session: DaemonAgentSessionSummary;
  meta?: SessionMetaOverlay;
  childSessions?: DaemonAgentSessionSummary[];
  isNested?: boolean;
  isStashed?: boolean;
  groups: SessionGroup[];
  oversightRole: 'overseer' | 'supervised' | null;
}

function formatShortTimestamp(iso?: string): string {
  if (!iso) return 'now';
  const diffMs = Date.now() - new Date(iso).getTime();
  if (!Number.isFinite(diffMs) || diffMs < 60_000) return 'now';
  const mins = Math.floor(diffMs / 60_000);
  if (mins < 60) return `${mins}m`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return `${hrs}h`;
  const days = Math.floor(hrs / 24);
  if (days < 30) return `${days}d`;
  return new Date(iso).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
}

function SessionStatusGlyph({
  status,
  unseenCompleted,
  awaitingApproval,
}: {
  status: string;
  unseenCompleted?: boolean;
  awaitingApproval?: boolean;
}) {
  if (awaitingApproval) {
    return (
      <span className="rp-session-glyph is-approval" title="Awaiting approval or input">
        <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
          <circle cx="8" cy="8" r="5.5" fill="none" stroke="currentColor" strokeWidth="2" />
          <circle cx="8" cy="8" r="2" fill="currentColor" />
        </svg>
      </span>
    );
  }

  if (status === 'running') {
    return (
      <span className="rp-session-glyph is-running" title="Agent running">
        <svg width="16" height="16" viewBox="0 0 16 16" className="rp-spin" aria-hidden="true">
          <circle
            cx="8"
            cy="8"
            r="5.5"
            fill="none"
            stroke="currentColor"
            strokeOpacity="0.22"
            strokeWidth="2"
          />
          <path
            d="M8 2.5 A5.5 5.5 0 0 1 13.5 8"
            fill="none"
            stroke="currentColor"
            strokeWidth="2"
            strokeLinecap="round"
          />
        </svg>
      </span>
    );
  }

  if (status === 'failed' || status === 'error') {
    return (
      <span className="rp-session-glyph is-failed" title="Session failed">
        <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
          <circle cx="8" cy="8" r="4.5" fill="currentColor" />
        </svg>
      </span>
    );
  }

  if (unseenCompleted || status === 'completed') {
    return (
      <span
        className={`rp-session-glyph ${unseenCompleted ? 'is-completed-unseen' : 'is-completed'}`}
        title="Completed"
      >
        <CheckIcon size={12} strokeWidth={2.2} />
      </span>
    );
  }

  return (
    <span className="rp-session-glyph is-idle" title={status || 'Idle'}>
      <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
        <circle
          cx="8"
          cy="8"
          r="4.5"
          fill="none"
          stroke="currentColor"
          strokeWidth="1.6"
        />
      </svg>
    </span>
  );
}

export function SessionRow({
  session,
  meta,
  childSessions = [],
  isNested = false,
  isStashed = false,
  groups,
  oversightRole,
}: SessionRowProps) {
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const pinnedSessionIds = useWorkbenchStore((s) => s.pinnedSessionIds);
  const selectedSessionIds = useWorkbenchStore((s) => s.selectedSessionIds);
  const customSessionTitles = useWorkbenchStore((s) => s.customSessionTitles);
  const sessionMetaMap = useWorkbenchStore((s) => s.sessionMeta);
  const overseerLinks = useWorkbenchStore((s) => s.overseerLinks);

  const selectAgentSession = useWorkbenchStore((s) => s.selectAgentSession);
  const toggleSelectSession = useWorkbenchStore((s) => s.toggleSelectSession);
  const pinSession = useWorkbenchStore((s) => s.pinSession);
  const stashSession = useWorkbenchStore((s) => s.stashSession);
  const unstashSession = useWorkbenchStore((s) => s.unstashSession);
  const renameSession = useWorkbenchStore((s) => s.renameSession);
  const handoffSession = useWorkbenchStore((s) => s.handoffSession);
  const deleteSession = useWorkbenchStore((s) => s.deleteSession);
  const moveSessionToGroup = useWorkbenchStore((s) => s.moveSessionToGroup);
  const showTitleCopiedNotice = useWorkbenchStore((s) => s.showTitleCopiedNotice);

  const [childrenExpanded, setChildrenExpanded] = useState(true);
  const [contextMenu, setContextMenu] = useState<{ x: number; y: number } | null>(null);
  const [isRenaming, setIsRenaming] = useState(false);
  const [renameDraft, setRenameDraft] = useState('');
  const menuRef = useRef<HTMLDivElement | null>(null);

  const isActive = activeAgentSession?.summary.id === session.id;
  const isPinned = pinnedSessionIds.includes(session.id);
  const isMultiSelected = selectedSessionIds.includes(session.id);
  const title = customSessionTitles[session.id] ?? session.title;
  const providerBadge = getProviderBadge(session.providerId);

  useEffect(() => {
    if (!contextMenu) return;
    const close = (e: MouseEvent) => {
      if (menuRef.current && !menuRef.current.contains(e.target as Node)) {
        setContextMenu(null);
      }
    };
    const onEsc = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setContextMenu(null);
    };
    document.addEventListener('mousedown', close);
    document.addEventListener('keydown', onEsc);
    return () => {
      document.removeEventListener('mousedown', close);
      document.removeEventListener('keydown', onEsc);
    };
  }, [contextMenu]);

  const handleClick = (e: React.MouseEvent) => {
    if (e.metaKey || e.ctrlKey || e.shiftKey) {
      e.preventDefault();
      toggleSelectSession(session.id, true);
      return;
    }
    if (isStashed) {
      unstashSession(session.id);
    } else {
      void selectAgentSession(session.id);
    }
  };

  const handleContextMenu = (e: React.MouseEvent) => {
    e.preventDefault();
    setContextMenu({ x: e.clientX, y: e.clientY });
  };

  const handleCopyId = async () => {
    try {
      await writeText(session.id);
    } catch {
      await navigator.clipboard?.writeText(session.id);
    }
    setContextMenu(null);
    showTitleCopiedNotice('Copied ID');
  };

  const commitRename = () => {
    if (renameDraft.trim()) {
      renameSession(session.id, renameDraft.trim());
    }
    setIsRenaming(false);
  };

  return (
    <div className={`rp-session-item-wrap ${isNested ? 'is-nested' : ''}`}>
      <div
        className={`rp-session-row ${isActive ? 'is-active' : ''} ${isMultiSelected ? 'is-selected' : ''} ${isStashed ? 'is-stashed' : ''}`}
        role="button"
        tabIndex={0}
        draggable={!isStashed}
        onDragStart={(e) => {
          e.dataTransfer.setData('text/rp-session-id', session.id);
          e.dataTransfer.effectAllowed = 'move';
        }}
        onClick={handleClick}
        onContextMenu={handleContextMenu}
        onKeyDown={(e) => {
          if (e.key === 'Enter' || e.key === ' ') {
            e.preventDefault();
            if (isStashed) unstashSession(session.id);
            else void selectAgentSession(session.id);
          }
        }}
      >
        {childSessions.length > 0 && (
          <button
            type="button"
            className="rp-subagent-chevron"
            onClick={(e) => {
              e.stopPropagation();
              setChildrenExpanded((v) => !v);
            }}
            aria-label={childrenExpanded ? 'Collapse sub-agents' : 'Expand sub-agents'}
          >
            {childrenExpanded ? <ChevronDownIcon size={11} /> : <ChevronRightIcon size={11} />}
          </button>
        )}

        <SessionStatusGlyph
          status={session.status}
          unseenCompleted={meta?.unseenCompleted}
          awaitingApproval={meta?.awaitingApproval}
        />

        <div className="rp-session-row-body">
          <div className="rp-session-row-top">
            {isRenaming ? (
              <input
                type="text"
                className="rp-input rp-input-xs rp-session-rename-input"
                autoFocus
                value={renameDraft}
                onClick={(e) => e.stopPropagation()}
                onChange={(e) => setRenameDraft(e.target.value)}
                onBlur={commitRename}
                onKeyDown={(e) => {
                  e.stopPropagation();
                  if (e.key === 'Enter') commitRename();
                  if (e.key === 'Escape') setIsRenaming(false);
                }}
              />
            ) : (
              <span className="rp-session-title">{title}</span>
            )}
            <span className="rp-session-time">{formatShortTimestamp(meta?.updatedAtISO)}</span>
          </div>

          <div className="rp-session-row-meta">
            <span className={`rp-provider-chip provider-${session.providerId.toLowerCase()}`}>
              {providerBadge}
            </span>

            {isPinned && (
              <span className="rp-meta-icon" title="Pinned">
                <PinIcon size={10} />
              </span>
            )}

            {meta?.worktreeLabel && (
              <span
                className="rp-worktree-dot"
                title={`Worktree: ${meta.worktreeLabel}`}
                aria-label={`Worktree ${meta.worktreeLabel}`}
              />
            )}

            {meta?.mergeAttention && (
              <span
                className={`rp-merge-dot tone-${meta.mergeAttention}`}
                title={`Merge attention: ${meta.mergeAttention}`}
              >
                {meta.mergeAttention === 'conflicted'
                  ? 'Conflict'
                  : meta.mergeAttention === 'awaitingApproval'
                    ? 'Merge'
                    : 'Commit'}
              </span>
            )}

            {oversightRole && (
              <button
                type="button"
                className="rp-oversight-badge"
                title={
                  oversightRole === 'overseer'
                    ? 'Overseer session'
                    : 'Supervised session (click to view creator)'
                }
                onClick={(e) => {
                  e.stopPropagation();
                  if (meta?.creatorSessionId) {
                    void selectAgentSession(meta.creatorSessionId);
                  }
                }}
              >
                {oversightRole === 'overseer' ? (
                  <EyeIcon size={11} />
                ) : (
                  <ShieldIcon size={11} />
                )}
              </button>
            )}

            {session.messageCount > 0 && (
              <span className="rp-msg-count">{session.messageCount}m</span>
            )}
          </div>
        </div>
      </div>

      {/* Nested sub-agent threads */}
      {childSessions.length > 0 && childrenExpanded && (
        <div className="rp-subagent-children">
          {childSessions.map((child) => {
            const childRole = overseerLinks.some(
              (l) => l.active && l.overseerSessionId === child.id,
            )
              ? 'overseer'
              : overseerLinks.some((l) => l.active && l.targetSessionId === child.id)
                ? 'supervised'
                : null;
            return (
              <SessionRow
                key={child.id}
                session={child}
                meta={sessionMetaMap[child.id]}
                isNested
                groups={groups}
                oversightRole={childRole}
              />
            );
          })}
        </div>
      )}

      {/* Right-click context menu */}
      {contextMenu && (
        <div
          ref={menuRef}
          className="rp-popover rp-context-menu"
          style={{ left: contextMenu.x, top: contextMenu.y }}
          role="menu"
        >
          <button
            type="button"
            role="menuitem"
            className="rp-menu-item"
            onClick={() => {
              pinSession(session.id);
              setContextMenu(null);
            }}
          >
            <PinIcon size={13} />
            <span>{isPinned ? 'Unpin' : 'Pin'}</span>
          </button>

          <button
            type="button"
            role="menuitem"
            className="rp-menu-item"
            onClick={() => {
              setRenameDraft(title);
              setIsRenaming(true);
              setContextMenu(null);
            }}
          >
            <SquareAndPencilIcon size={13} />
            <span>Rename</span>
          </button>

          {groups.length > 0 && !isStashed && (
            <>
              <div className="rp-menu-divider" />
              <div className="rp-menu-section-label">Move to Group</div>
              {groups.map((grp) => (
                <button
                  key={grp.id}
                  type="button"
                  role="menuitem"
                  className="rp-menu-item"
                  onClick={() => {
                    moveSessionToGroup(session.id, grp.id);
                    setContextMenu(null);
                  }}
                >
                  <FolderIcon size={12} />
                  <span className="rp-truncate">{grp.name}</span>
                </button>
              ))}
              <button
                type="button"
                role="menuitem"
                className="rp-menu-item"
                onClick={() => {
                  moveSessionToGroup(session.id, null);
                  setContextMenu(null);
                }}
              >
                <span>Remove from Group</span>
              </button>
            </>
          )}

          <div className="rp-menu-divider" />

          <button
            type="button"
            role="menuitem"
            className="rp-menu-item"
            onClick={() => {
              if (isStashed) unstashSession(session.id);
              else stashSession(session.id);
              setContextMenu(null);
            }}
          >
            <ArchiveIcon size={13} />
            <span>{isStashed ? 'Restore Session' : 'Stash Session'}</span>
          </button>

          <button
            type="button"
            role="menuitem"
            className="rp-menu-item"
            onClick={() => {
              setContextMenu(null);
              void handoffSession(session.id);
            }}
          >
            <ArrowRightLeftIcon size={13} />
            <span>Handoff</span>
          </button>

          <button
            type="button"
            role="menuitem"
            className="rp-menu-item"
            onClick={() => void handleCopyId()}
          >
            <CopyIcon size={13} />
            <span>Copy Session ID</span>
          </button>

          <div className="rp-menu-divider" />

          <button
            type="button"
            role="menuitem"
            className="rp-menu-item is-danger"
            onClick={() => {
              deleteSession(session.id);
              setContextMenu(null);
            }}
          >
            <TrashIcon size={13} />
            <span>Delete</span>
          </button>
        </div>
      )}
    </div>
  );
}
