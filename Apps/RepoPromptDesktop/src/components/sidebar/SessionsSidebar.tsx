import { useMemo, useState } from 'react';
import { DaemonAgentSessionSummary } from '../../protocol/daemonClient';
import {
  SidebarTab,
  getProviderBadge,
  useWorkbenchStore,
} from '../../store/workbenchStore';
import { formatShortcut } from '../../theme/shortcuts';
import { WorkspaceStickerPopover } from '../chrome/WorkspaceStickerPopover';
import {
  ArchiveIcon,
  ChevronDownIcon,
  ChevronRightIcon,
  CollapseAllIcon,
  FolderPlusIcon,
  PinIcon,
  SearchIcon,
  SquareAndPencilIcon,
  TrashIcon,
  XMarkIcon,
} from '../icons';
import { SessionRow } from './SessionRow';
import { WorkspaceRootsCard } from './WorkspaceRootsCard';

type DateBucketKey =
  | 'bucket:today'
  | 'bucket:yesterday'
  | 'bucket:previous7Days'
  | 'bucket:previous30Days'
  | 'bucket:older';

const DATE_BUCKETS: { key: DateBucketKey; label: string }[] = [
  { key: 'bucket:today', label: 'Today' },
  { key: 'bucket:yesterday', label: 'Yesterday' },
  { key: 'bucket:previous7Days', label: 'Previous 7 Days' },
  { key: 'bucket:previous30Days', label: 'Previous 30 Days' },
  { key: 'bucket:older', label: 'Older' },
];

const SIDEBAR_TABS: { id: SidebarTab; label: string; searchPlaceholder: string }[] = [
  { id: 'all', label: 'All', searchPlaceholder: 'Search sessions...' },
  { id: 'active', label: 'Active', searchPlaceholder: 'Search active sessions...' },
  { id: 'pinned', label: 'Pinned', searchPlaceholder: 'Search pinned sessions...' },
  { id: 'overseers', label: 'Overseers', searchPlaceholder: 'Search overseer sessions...' },
];

function classifyDateBucket(iso?: string): DateBucketKey {
  if (!iso) return 'bucket:today';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return 'bucket:today';

  const now = new Date();
  const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const t = date.getTime();
  const dayMs = 86_400_000;

  if (t >= startOfToday) return 'bucket:today';
  if (t >= startOfToday - dayMs) return 'bucket:yesterday';
  if (t >= startOfToday - 7 * dayMs) return 'bucket:previous7Days';
  if (t >= startOfToday - 30 * dayMs) return 'bucket:previous30Days';
  return 'bucket:older';
}

function fuzzyMatch(haystack: string, query: string): boolean {
  const q = query.trim().toLowerCase();
  if (!q) return true;
  const h = haystack.toLowerCase();
  if (h.includes(q)) return true;
  let qi = 0;
  for (let i = 0; i < h.length && qi < q.length; i += 1) {
    if (h[i] === q[qi]) qi += 1;
  }
  return qi === q.length;
}

export function SessionsSidebar() {
  const agentSessions = useWorkbenchStore((s) => s.agentSessions);
  const deletedSessionIds = useWorkbenchStore((s) => s.deletedSessionIds);
  const pinnedSessionIds = useWorkbenchStore((s) => s.pinnedSessionIds);
  const stashedSessionIds = useWorkbenchStore((s) => s.stashedSessionIds);
  const stashedSectionExpanded = useWorkbenchStore((s) => s.stashedSectionExpanded);
  const sessionGroups = useWorkbenchStore((s) => s.sessionGroups);
  const collapsedGroupIds = useWorkbenchStore((s) => s.collapsedGroupIds);
  const customSessionTitles = useWorkbenchStore((s) => s.customSessionTitles);
  const sessionMeta = useWorkbenchStore((s) => s.sessionMeta);
  const selectedSessionIds = useWorkbenchStore((s) => s.selectedSessionIds);
  const overseerLinks = useWorkbenchStore((s) => s.overseerLinks);
  const sidebarTab = useWorkbenchStore((s) => s.sidebarTab);
  const sidebarSearch = useWorkbenchStore((s) => s.sidebarSearch);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);

  const setSidebarTab = useWorkbenchStore((s) => s.setSidebarTab);
  const setSidebarSearch = useWorkbenchStore((s) => s.setSidebarSearch);
  const createAgentSession = useWorkbenchStore((s) => s.createAgentSession);
  const collapseAllGroups = useWorkbenchStore((s) => s.collapseAllGroups);
  const expandAllGroups = useWorkbenchStore((s) => s.expandAllGroups);
  const toggleGroupCollapsed = useWorkbenchStore((s) => s.toggleGroupCollapsed);
  const createGroup = useWorkbenchStore((s) => s.createGroup);
  const deleteGroup = useWorkbenchStore((s) => s.deleteGroup);
  const moveSessionToGroup = useWorkbenchStore((s) => s.moveSessionToGroup);
  const toggleStashedSection = useWorkbenchStore((s) => s.toggleStashedSection);
  const reopenLastStashed = useWorkbenchStore((s) => s.reopenLastStashed);
  const pinSession = useWorkbenchStore((s) => s.pinSession);
  const stashSession = useWorkbenchStore((s) => s.stashSession);
  const deleteSessions = useWorkbenchStore((s) => s.deleteSessions);
  const clearSelectedSessions = useWorkbenchStore((s) => s.clearSelectedSessions);

  const [creatingGroup, setCreatingGroup] = useState(false);
  const [newGroupName, setNewGroupName] = useState('');
  const [dragOverGroupId, setDragOverGroupId] = useState<string | null>(null);

  const deletedSet = useMemo(() => new Set(deletedSessionIds), [deletedSessionIds]);
  const stashedSet = useMemo(() => new Set(stashedSessionIds), [stashedSessionIds]);
  const pinnedSet = useMemo(() => new Set(pinnedSessionIds), [pinnedSessionIds]);

  const oversightRoleMap = useMemo(() => {
    const map = new Map<string, 'overseer' | 'supervised'>();
    for (const link of overseerLinks) {
      if (!link.active) continue;
      map.set(link.overseerSessionId, 'overseer');
      if (!map.has(link.targetSessionId)) {
        map.set(link.targetSessionId, 'supervised');
      }
    }
    return map;
  }, [overseerLinks]);

  const visibleNonDeleted = useMemo(
    () => agentSessions.filter((s) => !deletedSet.has(s.id)),
    [agentSessions, deletedSet],
  );

  // Nested sub-agents map by parentSessionId
  const childrenByParent = useMemo(() => {
    const map = new Map<string, DaemonAgentSessionSummary[]>();
    for (const s of visibleNonDeleted) {
      const parentId = sessionMeta[s.id]?.parentSessionId;
      if (parentId) {
        const list = map.get(parentId) ?? [];
        list.push(s);
        map.set(parentId, list);
      }
    }
    return map;
  }, [visibleNonDeleted, sessionMeta]);

  const activePool = useMemo(() => {
    return visibleNonDeleted.filter((s) => {
      if (stashedSet.has(s.id)) return false;
      if (sessionMeta[s.id]?.parentSessionId) return false;

      if (sidebarTab === 'active') {
        if (s.status !== 'running' && !sessionMeta[s.id]?.awaitingApproval) return false;
      } else if (sidebarTab === 'pinned') {
        if (!pinnedSet.has(s.id)) return false;
      } else if (sidebarTab === 'overseers') {
        if (!oversightRoleMap.has(s.id)) return false;
      }

      if (sidebarSearch.trim()) {
        const title = customSessionTitles[s.id] ?? s.title;
        const badge = getProviderBadge(s.providerId);
        const groupName =
          sessionGroups.find((g) => g.sessionIds.includes(s.id))?.name ?? '';
        const haystack = `${title} ${s.providerId} ${badge} ${groupName}`;
        return fuzzyMatch(haystack, sidebarSearch);
      }
      return true;
    });
  }, [
    visibleNonDeleted,
    stashedSet,
    sessionMeta,
    sidebarTab,
    pinnedSet,
    oversightRoleMap,
    sidebarSearch,
    customSessionTitles,
    sessionGroups,
  ]);

  const stashedSessions = useMemo(
    () => visibleNonDeleted.filter((s) => stashedSet.has(s.id)),
    [visibleNonDeleted, stashedSet],
  );

  const groupedSessionIdSet = useMemo(() => {
    const set = new Set<string>();
    for (const g of sessionGroups) {
      for (const sid of g.sessionIds) set.add(sid);
    }
    return set;
  }, [sessionGroups]);

  const ungroupedByBucket = useMemo(() => {
    const buckets = new Map<DateBucketKey, DaemonAgentSessionSummary[]>();
    for (const s of activePool) {
      if (groupedSessionIdSet.has(s.id)) continue;
      const bucket = classifyDateBucket(sessionMeta[s.id]?.updatedAtISO);
      const list = buckets.get(bucket) ?? [];
      list.push(s);
      buckets.set(bucket, list);
    }
    return buckets;
  }, [activePool, groupedSessionIdSet, sessionMeta]);

  const allCollapsed = collapsedGroupIds.length > 0;
  const activeTabSpec = SIDEBAR_TABS.find((t) => t.id === sidebarTab) ?? SIDEBAR_TABS[0];

  const handleCreateGroup = () => {
    if (newGroupName.trim()) {
      createGroup(newGroupName.trim());
    }
    setNewGroupName('');
    setCreatingGroup(false);
  };

  return (
    <aside className="rp-sidebar" aria-label="Agent Sessions Sidebar">
      {/* Sidebar Header Toolbar */}
      <div className="rp-sidebar-top-row">
        <WorkspaceStickerPopover align="left" />

        <div className="rp-sidebar-top-actions">
          <button
            type="button"
            className="rp-icon-btn rp-icon-btn-sm"
            onClick={() => setCreatingGroup((v) => !v)}
            title="New Session Group"
            aria-label="Create Session Group"
          >
            <FolderPlusIcon size={14} />
          </button>
          <button
            type="button"
            className="rp-icon-btn rp-icon-btn-sm"
            onClick={() => (allCollapsed ? expandAllGroups() : collapseAllGroups())}
            title={allCollapsed ? 'Expand All Groups' : 'Collapse All Groups'}
            aria-label={allCollapsed ? 'Expand All Groups' : 'Collapse All Groups'}
          >
            <CollapseAllIcon size={14} />
          </button>
          <button
            type="button"
            className="rp-icon-btn rp-icon-btn-sm"
            onClick={() => void createAgentSession(activeProviderId)}
            title={`New Session (${formatShortcut('newSession')})`}
            aria-label="New Agent Session"
          >
            <SquareAndPencilIcon size={14} />
          </button>
        </div>
      </div>

      {/* Segmented Tab Strip + Search Field */}
      <div className="rp-sidebar-controls">
        <div className="rp-segmented rp-sidebar-tabs" role="tablist" aria-label="Filter Sessions">
          {SIDEBAR_TABS.map((tab) => (
            <button
              key={tab.id}
              type="button"
              role="tab"
              aria-selected={sidebarTab === tab.id}
              className={`rp-segmented-btn ${sidebarTab === tab.id ? 'is-active' : ''}`}
              onClick={() => setSidebarTab(tab.id)}
            >
              {tab.label}
            </button>
          ))}
        </div>

        <div className="rp-search-field">
          <SearchIcon size={13} className="rp-search-icon" />
          <input
            type="text"
            className="rp-search-input"
            placeholder={activeTabSpec.searchPlaceholder}
            value={sidebarSearch}
            onChange={(e) => setSidebarSearch(e.target.value)}
            aria-label="Search sessions"
          />
          {sidebarSearch && (
            <button
              type="button"
              className="rp-search-clear-btn"
              onClick={() => setSidebarSearch('')}
              aria-label="Clear search"
            >
              <XMarkIcon size={11} />
            </button>
          )}
        </div>

        {creatingGroup && (
          <div className="rp-new-group-form">
            <input
              type="text"
              className="rp-input rp-input-xs"
              placeholder="Group name..."
              autoFocus
              value={newGroupName}
              onChange={(e) => setNewGroupName(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Enter') handleCreateGroup();
                if (e.key === 'Escape') {
                  setNewGroupName('');
                  setCreatingGroup(false);
                }
              }}
            />
            <button type="button" className="rp-btn rp-btn-primary rp-btn-xs" onClick={handleCreateGroup}>
              Add
            </button>
          </div>
        )}
      </div>

      {/* Multi-select Bulk Bar */}
      {selectedSessionIds.length > 0 && (
        <div className="rp-bulk-bar" role="toolbar" aria-label="Selected sessions actions">
          <span className="rp-bulk-count">{selectedSessionIds.length} selected</span>
          <div className="rp-bulk-actions">
            <button
              type="button"
              className="rp-tiny-icon-btn"
              title="Pin selected"
              onClick={() => {
                selectedSessionIds.forEach((id) => pinSession(id, true));
                clearSelectedSessions();
              }}
            >
              <PinIcon size={12} />
            </button>
            <button
              type="button"
              className="rp-tiny-icon-btn"
              title="Group selected"
              onClick={() => {
                createGroup(`Group ${sessionGroups.length + 1}`, selectedSessionIds);
                clearSelectedSessions();
              }}
            >
              <FolderPlusIcon size={12} />
            </button>
            <button
              type="button"
              className="rp-tiny-icon-btn"
              title="Stash selected"
              onClick={() => {
                selectedSessionIds.forEach((id) => stashSession(id));
                clearSelectedSessions();
              }}
            >
              <ArchiveIcon size={12} />
            </button>
            <button
              type="button"
              className="rp-tiny-icon-btn is-danger"
              title="Delete selected"
              onClick={() => deleteSessions(selectedSessionIds)}
            >
              <TrashIcon size={12} />
            </button>
            <button
              type="button"
              className="rp-tiny-icon-btn"
              title="Clear selection"
              onClick={clearSelectedSessions}
            >
              <XMarkIcon size={12} />
            </button>
          </div>
        </div>
      )}

      {/* Scrollable Sessions List */}
      <div className="rp-sessions-scroll">
        {/* Custom Groups */}
        {sessionGroups.map((group) => {
          const items = activePool.filter((s) => group.sessionIds.includes(s.id));
          const isCollapsed = collapsedGroupIds.includes(group.id) || group.collapsed;
          return (
            <div
              key={group.id}
              className={`rp-session-group ${dragOverGroupId === group.id ? 'is-drag-over' : ''}`}
              onDragOver={(e) => {
                e.preventDefault();
                setDragOverGroupId(group.id);
              }}
              onDragLeave={() => setDragOverGroupId(null)}
              onDrop={(e) => {
                e.preventDefault();
                setDragOverGroupId(null);
                const sid = e.dataTransfer.getData('text/rp-session-id');
                if (sid) moveSessionToGroup(sid, group.id);
              }}
            >
              <div className="rp-group-header">
                <button
                  type="button"
                  className="rp-group-toggle"
                  onClick={() => toggleGroupCollapsed(group.id)}
                >
                  {isCollapsed ? <ChevronRightIcon size={11} /> : <ChevronDownIcon size={11} />}
                  <span className="rp-group-name">{group.name}</span>
                  <span className="rp-group-count">{items.length}</span>
                </button>
                <button
                  type="button"
                  className="rp-tiny-icon-btn rp-group-delete-btn"
                  onClick={() => deleteGroup(group.id)}
                  title={`Delete group "${group.name}"`}
                  aria-label={`Delete group ${group.name}`}
                >
                  <XMarkIcon size={10} />
                </button>
              </div>
              {!isCollapsed && (
                <div className="rp-group-items">
                  {items.length === 0 ? (
                    <div className="rp-group-empty">Drop sessions here</div>
                  ) : (
                    items.map((session) => (
                      <SessionRow
                        key={session.id}
                        session={session}
                        meta={sessionMeta[session.id]}
                        childSessions={childrenByParent.get(session.id)}
                        groups={sessionGroups}
                        oversightRole={oversightRoleMap.get(session.id) ?? null}
                      />
                    ))
                  )}
                </div>
              )}
            </div>
          );
        })}

        {/* Date Buckets */}
        {DATE_BUCKETS.map((bucket) => {
          const items = ungroupedByBucket.get(bucket.key) ?? [];
          if (items.length === 0) return null;
          const isCollapsed = collapsedGroupIds.includes(bucket.key);
          return (
            <div key={bucket.key} className="rp-session-group">
              <div className="rp-group-header">
                <button
                  type="button"
                  className="rp-group-toggle"
                  onClick={() => toggleGroupCollapsed(bucket.key)}
                >
                  {isCollapsed ? <ChevronRightIcon size={11} /> : <ChevronDownIcon size={11} />}
                  <span className="rp-group-name">{bucket.label}</span>
                  <span className="rp-group-count">{items.length}</span>
                </button>
              </div>
              {!isCollapsed && (
                <div className="rp-group-items">
                  {items.map((session) => (
                    <SessionRow
                      key={session.id}
                      session={session}
                      meta={sessionMeta[session.id]}
                      childSessions={childrenByParent.get(session.id)}
                      groups={sessionGroups}
                      oversightRole={oversightRoleMap.get(session.id) ?? null}
                    />
                  ))}
                </div>
              )}
            </div>
          );
        })}

        {/* Empty state */}
        {activePool.length === 0 && (
          <div className="rp-sidebar-empty">
            <p className="rp-sidebar-empty-title">
              {sidebarSearch.trim()
                ? 'No matching sessions'
                : sidebarTab === 'pinned'
                  ? 'No pinned sessions'
                  : sidebarTab === 'active'
                    ? 'No active runs'
                    : sidebarTab === 'overseers'
                      ? 'No overseer links'
                      : 'No sessions yet'}
            </p>
            {!sidebarSearch.trim() && sidebarTab === 'all' && (
              <button
                type="button"
                className="rp-btn rp-btn-subtle rp-btn-sm"
                onClick={() => void createAgentSession(activeProviderId)}
              >
                <SquareAndPencilIcon size={13} />
                <span>Start New Session</span>
              </button>
            )}
          </div>
        )}

        {/* Collapsible Stashed Footer Section */}
        {stashedSessions.length > 0 && (
          <div className="rp-stashed-section">
            <div className="rp-group-header">
              <button
                type="button"
                className="rp-group-toggle"
                onClick={() => toggleStashedSection()}
              >
                {stashedSectionExpanded ? (
                  <ChevronDownIcon size={11} />
                ) : (
                  <ChevronRightIcon size={11} />
                )}
                <ArchiveIcon size={11} />
                <span className="rp-group-name">Stashed</span>
                <span className="rp-group-count">{stashedSessions.length}</span>
              </button>
              <button
                type="button"
                className="rp-btn rp-btn-ghost rp-btn-xs"
                onClick={() => reopenLastStashed()}
                title={`Reopen last stashed (${formatShortcut('reopenStashedSession')})`}
              >
                Reopen
              </button>
            </div>
            {stashedSectionExpanded && (
              <div className="rp-group-items">
                {stashedSessions.map((session) => (
                  <SessionRow
                    key={session.id}
                    session={session}
                    meta={sessionMeta[session.id]}
                    isStashed
                    groups={sessionGroups}
                    oversightRole={oversightRoleMap.get(session.id) ?? null}
                  />
                ))}
              </div>
            )}
          </div>
        )}
      </div>

      {/* Floating Bottom Workspace Roots Card */}
      <WorkspaceRootsCard />
    </aside>
  );
}
