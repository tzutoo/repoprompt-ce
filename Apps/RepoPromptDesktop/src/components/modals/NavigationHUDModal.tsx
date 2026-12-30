import { useEffect, useMemo, useRef, useState } from 'react';
import {
  AppearanceMode,
  getProviderBadge,
  useWorkbenchStore,
} from '../../store/workbenchStore';
import { formatShortcut } from '../../theme/shortcuts';
import {
  WorkspaceColorId,
  resolveWorkspaceColorCssVar,
} from '../../theme/workspaceColors';
import { BrainIcon, CheckCircleIcon, ClockIcon, XCircleIcon } from '../agent/agentIcons';
import {
  AlertTriangleIcon,
  ArchiveIcon,
  ExitIcon,
  FolderIcon,
  GearIcon,
  LayersIcon,
  SearchIcon,
  ServerRackIcon,
  SidebarLeftIcon,
  SparklesIcon,
  SquareAndPencilIcon,
  XMarkIcon,
} from '../icons';

export type HudItemCategory = 'attention' | 'session' | 'stashed' | 'workspace' | 'action';

export interface NavigationHudItem {
  id: string;
  category: HudItemCategory;
  title: string;
  subtitle?: string;
  providerId?: string;
  status?: string;
  workspaceName?: string;
  workspaceColorId?: WorkspaceColorId | null;
  shortcut?: string;
  attentionReason?: string;
  keywords?: string[];
  actionKey?: string;
  sessionId?: string;
  workspacePath?: string;
}

const CATEGORY_BASE_PRIORITY: Record<HudItemCategory, number> = {
  attention: 500,
  session: 400,
  stashed: 300,
  workspace: 200,
  action: 100,
};

const CATEGORY_LABELS: Record<HudItemCategory, string> = {
  attention: 'Needs Attention',
  session: 'Open Sessions',
  stashed: 'Stashed Sessions',
  workspace: 'Recent Workspaces',
  action: 'Quick Actions',
};

function fuzzySubsequenceScore(haystack: string, needle: string): number | null {
  if (!needle) return 1;
  let ni = 0;
  let score = 120;
  let lastIdx = -1;
  for (let hi = 0; hi < haystack.length && ni < needle.length; hi += 1) {
    if (haystack[hi] === needle[ni]) {
      if (lastIdx >= 0 && hi === lastIdx + 1) score += 14;
      if (hi === 0 || /[\s/_.-]/.test(haystack[hi - 1])) score += 10;
      lastIdx = hi;
      ni += 1;
    }
  }
  if (ni < needle.length) return null;
  return Math.max(1, score - Math.min(80, haystack.length));
}

export function scoreHudFuzzyMatch(item: NavigationHudItem, query: string): number | null {
  const q = query.trim().toLowerCase();
  if (!q) {
    return CATEGORY_BASE_PRIORITY[item.category];
  }

  const titleLower = item.title.toLowerCase();
  const subtitleLower = (item.subtitle ?? '').toLowerCase();
  const wsLower = (item.workspaceName ?? '').toLowerCase();
  const provLower = (item.providerId ?? '').toLowerCase();
  const kwLower = (item.keywords ?? []).join(' ').toLowerCase();

  let matchScore: number | null = null;

  if (titleLower === q) {
    matchScore = 1000;
  } else if (titleLower.startsWith(q)) {
    matchScore = 850 - Math.min(100, titleLower.length - q.length);
  } else {
    const titleSubIdx = titleLower.indexOf(q);
    if (titleSubIdx >= 0) {
      matchScore = 700 - titleSubIdx * 3;
    } else if (wsLower.includes(q) || provLower.includes(q)) {
      matchScore = 540;
    } else if (subtitleLower.includes(q) || kwLower.includes(q)) {
      matchScore = 460;
    } else {
      const combined = `${titleLower} ${wsLower} ${provLower} ${subtitleLower} ${kwLower}`;
      const subseq = fuzzySubsequenceScore(combined, q);
      if (subseq !== null) {
        matchScore = 200 + subseq;
      }
    }
  }

  if (matchScore === null) return null;

  // Give attention-needed items a subtle boost so urgent approvals surface cleanly
  const attentionBonus = item.category === 'attention' ? 60 : 0;
  return matchScore + attentionBonus;
}

export function rankNavigationHudItems(
  items: readonly NavigationHudItem[],
  query: string,
): NavigationHudItem[] {
  const scored: Array<{ item: NavigationHudItem; score: number; index: number }> = [];
  items.forEach((item, index) => {
    const score = scoreHudFuzzyMatch(item, query);
    if (score !== null) {
      scored.push({ item, score, index });
    }
  });

  scored.sort((a, b) => {
    if (b.score !== a.score) return b.score - a.score;
    return a.index - b.index;
  });

  return scored.map((entry) => entry.item);
}

function SessionStatusIndicator({
  status,
  attention,
}: {
  status?: NavigationHudItem['status'];
  attention?: boolean;
}) {
  if (attention) {
    return <AlertTriangleIcon size={13} className="rp-hud-status-icon is-attention" />;
  }
  switch (status) {
    case 'running':
      return <span className="rp-hud-status-spinner" aria-hidden="true" />;
    case 'completed':
      return <CheckCircleIcon size={13} className="rp-hud-status-icon is-success" />;
    case 'failed':
      return <XCircleIcon size={13} className="rp-hud-status-icon is-error" />;
    default:
      return <ClockIcon size={13} className="rp-hud-status-icon is-idle" />;
  }
}

function QuickActionIcon({ actionKey }: { actionKey?: string }) {
  switch (actionKey) {
    case 'new-session':
      return <SquareAndPencilIcon size={14} />;
    case 'toggle-context':
      return <LayersIcon size={14} />;
    case 'toggle-sidebar':
      return <SidebarLeftIcon size={14} />;
    case 'open-oracle':
      return <BrainIcon size={14} />;
    case 'open-mcp':
      return <ServerRackIcon size={14} />;
    case 'open-settings':
      return <GearIcon size={14} />;
    case 'switch-theme':
      return <SparklesIcon size={14} />;
    case 'exit-workspace':
      return <ExitIcon size={14} />;
    default:
      return <SparklesIcon size={14} />;
  }
}

export function NavigationHUDModal() {
  const activeModal = useWorkbenchStore((s) => s.activeModal);
  const closeModal = useWorkbenchStore((s) => s.closeModal);
  const navigationHudScope = useWorkbenchStore((s) => s.navigationHudScope);
  const setNavigationHudScope = useWorkbenchStore((s) => s.setNavigationHudScope);
  const workspace = useWorkbenchStore((s) => s.workspace);
  const workspaceColorId = useWorkbenchStore((s) => s.workspaceColorId);
  const recentWorkspaces = useWorkbenchStore((s) => s.recentWorkspaces);
  const agentSessions = useWorkbenchStore((s) => s.agentSessions);
  const customSessionTitles = useWorkbenchStore((s) => s.customSessionTitles);
  const stashedSessionIds = useWorkbenchStore((s) => s.stashedSessionIds);
  const deletedSessionIds = useWorkbenchStore((s) => s.deletedSessionIds);
  const sessionMeta = useWorkbenchStore((s) => s.sessionMeta);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const appearanceMode = useWorkbenchStore((s) => s.appearanceMode);

  const selectAgentSession = useWorkbenchStore((s) => s.selectAgentSession);
  const unstashSession = useWorkbenchStore((s) => s.unstashSession);
  const createAgentSession = useWorkbenchStore((s) => s.createAgentSession);
  const openWorkspace = useWorkbenchStore((s) => s.openWorkspace);
  const toggleContextDrawer = useWorkbenchStore((s) => s.toggleContextDrawer);
  const toggleSidebar = useWorkbenchStore((s) => s.toggleSidebar);
  const setOraclePopoverOpen = useWorkbenchStore((s) => s.setOraclePopoverOpen);
  const openModal = useWorkbenchStore((s) => s.openModal);
  const setAppearanceMode = useWorkbenchStore((s) => s.setAppearanceMode);
  const exitWorkspace = useWorkbenchStore((s) => s.exitWorkspace);

  const [query, setQuery] = useState('');
  const [activeIndex, setActiveIndex] = useState(0);
  const inputRef = useRef<HTMLInputElement | null>(null);
  const listRef = useRef<HTMLDivElement | null>(null);

  const allItems = useMemo<NavigationHudItem[]>(() => {
    const items: NavigationHudItem[] = [];
    const deletedSet = new Set(deletedSessionIds);
    const stashedSet = new Set(stashedSessionIds);
    const currentWorkspaceName = workspace?.name ?? 'Current Window';

    // 1. Attention-needed, Open, and Stashed sessions
    for (const sess of agentSessions) {
      if (deletedSet.has(sess.id)) continue;
      const meta = sessionMeta[sess.id];
      const title = customSessionTitles[sess.id] ?? sess.title;
      const isStashed = stashedSet.has(sess.id);

      let attentionReason: string | undefined;
      if (meta?.awaitingApproval) {
        attentionReason = 'Awaiting approval';
      } else if (meta?.mergeAttention === 'conflicted') {
        attentionReason = 'Merge conflict';
      } else if (meta?.mergeAttention === 'awaitingApproval') {
        attentionReason = 'Merge review';
      } else if (meta?.mergeAttention === 'awaitingCommit') {
        attentionReason = 'Awaiting commit';
      } else if (sess.status === 'failed') {
        attentionReason = 'Run failed';
      }

      if (attentionReason && !isStashed) {
        items.push({
          id: `att-${sess.id}`,
          category: 'attention',
          title,
          subtitle: attentionReason,
          attentionReason,
          providerId: sess.providerId,
          status: sess.status,
          workspaceName: currentWorkspaceName,
          workspaceColorId,
          sessionId: sess.id,
          keywords: ['attention', 'approval', 'merge', sess.providerId],
        });
      } else if (isStashed) {
        items.push({
          id: `stash-${sess.id}`,
          category: 'stashed',
          title,
          subtitle: 'Stashed session · click to restore',
          providerId: sess.providerId,
          status: sess.status,
          workspaceName: currentWorkspaceName,
          workspaceColorId,
          sessionId: sess.id,
          keywords: ['stashed', 'archived', 'reopen', sess.providerId],
        });
      } else {
        items.push({
          id: `sess-${sess.id}`,
          category: 'session',
          title,
          subtitle: `${sess.messageCount} message${sess.messageCount === 1 ? '' : 's'}`,
          providerId: sess.providerId,
          status: sess.status,
          workspaceName: currentWorkspaceName,
          workspaceColorId,
          sessionId: sess.id,
          keywords: ['session', 'agent', sess.providerId],
        });
      }
    }

    // 2. Recent Workspaces (always shown in 'all' scope, or when searching / present)
    const visibleWorkspaces =
      navigationHudScope === 'all' ? recentWorkspaces : recentWorkspaces.slice(0, 6);
    for (const ws of visibleWorkspaces) {
      items.push({
        id: `ws-${ws.id}`,
        category: 'workspace',
        title: ws.name,
        subtitle: ws.rootPaths[0] ?? ws.id,
        workspaceName: ws.name,
        workspaceColorId: ws.colorId,
        workspacePath: ws.rootPaths[0] ?? ws.id,
        keywords: ['workspace', 'project', 'folder', ...ws.rootPaths],
      });
    }

    // 3. Quick Actions
    const nextThemeLabel: Record<AppearanceMode, string> = {
      system: 'Light',
      light: 'Dark',
      dark: 'System',
    };

    const quickActions: NavigationHudItem[] = [
      {
        id: 'act-new-session',
        category: 'action',
        title: 'New Agent Session',
        subtitle: `Start a new ${getProviderBadge(activeProviderId)} session`,
        shortcut: formatShortcut('newSession'),
        actionKey: 'new-session',
        keywords: ['create', 'chat', 'agent', 'start'],
      },
      {
        id: 'act-toggle-context',
        category: 'action',
        title: 'Toggle Context Composer',
        subtitle: 'Open or hide right Selections / Prompt / Context Builder drawer',
        shortcut: formatShortcut('toggleContextDrawer'),
        actionKey: 'toggle-context',
        keywords: ['context', 'files', 'prompt', 'drawer', 'inspector'],
      },
      {
        id: 'act-toggle-sidebar',
        category: 'action',
        title: 'Toggle Sidebar',
        subtitle: 'Show or hide left Sessions & Workspace Roots sidebar',
        shortcut: formatShortcut('toggleSidebar'),
        actionKey: 'toggle-sidebar',
        keywords: ['sidebar', 'sessions', 'panel'],
      },
      {
        id: 'act-open-oracle',
        category: 'action',
        title: 'Open Oracle Chat',
        subtitle: 'Launch 800px multi-lane HTTP Oracle planning & review popover',
        actionKey: 'open-oracle',
        keywords: ['oracle', 'plan', 'review', 'http', 'anthropic', 'openai', 'gemini'],
      },
      {
        id: 'act-open-mcp',
        category: 'action',
        title: 'MCP Server Dashboard',
        subtitle: 'Inspect transport endpoint, connected clients, and live events',
        actionKey: 'open-mcp',
        keywords: ['mcp', 'server', 'clients', 'endpoint', 'tools'],
      },
      {
        id: 'act-open-settings',
        category: 'action',
        title: 'Open Settings',
        subtitle: 'Configure Agent Mode, CLI Providers, Permissions, API keys, Appearance',
        shortcut: formatShortcut('openSettings'),
        actionKey: 'open-settings',
        keywords: ['settings', 'preferences', 'pi', 'antigravity', 'permissions', 'keys'],
      },
      {
        id: 'act-switch-theme',
        category: 'action',
        title: `Switch Theme (${nextThemeLabel[appearanceMode]})`,
        subtitle: `Currently ${appearanceMode} — cycle System / Light / Dark`,
        actionKey: 'switch-theme',
        keywords: ['theme', 'dark', 'light', 'appearance', 'color'],
      },
      {
        id: 'act-exit-workspace',
        category: 'action',
        title: 'Exit Workspace',
        subtitle: 'Return to Workspace Landing & Onboarding screen',
        actionKey: 'exit-workspace',
        keywords: ['exit', 'close', 'landing', 'home', 'switch'],
      },
    ];

    items.push(...quickActions);
    return items;
  }, [
    agentSessions,
    deletedSessionIds,
    stashedSessionIds,
    sessionMeta,
    customSessionTitles,
    workspace,
    workspaceColorId,
    recentWorkspaces,
    navigationHudScope,
    activeProviderId,
    appearanceMode,
  ]);

  const rankedItems = useMemo(() => rankNavigationHudItems(allItems, query), [allItems, query]);

  // Reset query & highlight whenever modal opens
  useEffect(() => {
    if (activeModal === 'navigationHUD') {
      setQuery('');
      setActiveIndex(0);
      requestAnimationFrame(() => inputRef.current?.focus());
    }
  }, [activeModal]);

  useEffect(() => {
    setActiveIndex(0);
  }, [query, navigationHudScope]);

  // Keep active row scrolled into view
  useEffect(() => {
    const activeEl = listRef.current?.querySelector<HTMLElement>('[data-hud-active="true"]');
    activeEl?.scrollIntoView({ block: 'nearest' });
  }, [activeIndex]);

  if (activeModal !== 'navigationHUD') return null;

  const executeItem = (item: NavigationHudItem) => {
    closeModal();
    if (item.category === 'stashed' && item.sessionId) {
      unstashSession(item.sessionId);
      return;
    }
    if ((item.category === 'attention' || item.category === 'session') && item.sessionId) {
      void selectAgentSession(item.sessionId);
      return;
    }
    if (item.category === 'workspace' && item.workspacePath) {
      void openWorkspace(item.workspacePath);
      return;
    }
    switch (item.actionKey) {
      case 'new-session':
        void createAgentSession(activeProviderId);
        break;
      case 'toggle-context':
        toggleContextDrawer();
        break;
      case 'toggle-sidebar':
        toggleSidebar();
        break;
      case 'open-oracle':
        setOraclePopoverOpen(true);
        break;
      case 'open-mcp':
        openModal('mcpStatus');
        break;
      case 'open-settings':
        openModal('settings', 'overview');
        break;
      case 'switch-theme': {
        const order: AppearanceMode[] = ['system', 'light', 'dark'];
        const next = order[(order.indexOf(appearanceMode) + 1) % order.length];
        setAppearanceMode(next);
        break;
      }
      case 'exit-workspace':
        exitWorkspace();
        break;
      default:
        break;
    }
  };

  const handleKeyDown = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.key === 'Escape') {
      e.preventDefault();
      closeModal();
      return;
    }
    if (e.key === 'ArrowDown') {
      e.preventDefault();
      if (rankedItems.length > 0) {
        setActiveIndex((prev) => (prev + 1) % rankedItems.length);
      }
      return;
    }
    if (e.key === 'ArrowUp') {
      e.preventDefault();
      if (rankedItems.length > 0) {
        setActiveIndex((prev) => (prev - 1 + rankedItems.length) % rankedItems.length);
      }
      return;
    }
    if (e.key === 'Enter') {
      e.preventDefault();
      const target = rankedItems[activeIndex];
      if (target) executeItem(target);
    }
  };

  // Group headers shown when query is empty; flat ranked list when searching
  const showCategoryHeaders = query.trim().length === 0;
  let lastCategory: HudItemCategory | null = null;

  return (
    <div className="rp-modal-scrim" onClick={closeModal} role="presentation">
      <div
        className="rp-modal-dialog rp-hud-dialog"
        role="dialog"
        aria-modal="true"
        aria-label="Navigation HUD"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="rp-hud-search-row">
          <SearchIcon size={15} className="rp-muted" />
          <input
            ref={inputRef}
            type="text"
            className="rp-hud-input"
            placeholder="Jump to session, workspace, or action…"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            onKeyDown={handleKeyDown}
            aria-label="Search sessions, workspaces, and actions"
          />
          <div className="rp-segmented-control rp-hud-scope-toggle" role="group" aria-label="Search scope">
            <button
              type="button"
              className={`rp-segmented-btn ${navigationHudScope === 'window' ? 'is-active' : ''}`}
              onClick={() => setNavigationHudScope('window')}
              title={`Current Window (${formatShortcut('navigationHudWindow')})`}
            >
              Window
            </button>
            <button
              type="button"
              className={`rp-segmented-btn ${navigationHudScope === 'all' ? 'is-active' : ''}`}
              onClick={() => setNavigationHudScope('all')}
              title={`All Workspaces (${formatShortcut('navigationHudAll')})`}
            >
              All
            </button>
          </div>
          <button
            type="button"
            className="rp-icon-btn rp-icon-btn-sm"
            onClick={closeModal}
            aria-label="Close Navigation HUD"
          >
            <XMarkIcon size={13} />
          </button>
        </div>

        <div className="rp-hud-results" ref={listRef} role="listbox" aria-label="Navigation results">
          {rankedItems.map((item, idx) => {
            const isActive = idx === activeIndex;
            const showHeader = showCategoryHeaders && item.category !== lastCategory;
            lastCategory = item.category;
            const wsColorVar = resolveWorkspaceColorCssVar(item.workspaceColorId);

            return (
              <div key={item.id}>
                {showHeader && (
                  <div className="rp-hud-section-label">{CATEGORY_LABELS[item.category]}</div>
                )}
                <button
                  type="button"
                  role="option"
                  aria-selected={isActive}
                  data-hud-active={isActive ? 'true' : undefined}
                  className={`rp-hud-item ${isActive ? 'is-active' : ''} ${
                    item.category === 'attention' ? 'is-attention' : ''
                  }`}
                  onMouseEnter={() => setActiveIndex(idx)}
                  onClick={() => executeItem(item)}
                >
                  <span className="rp-hud-item-leading">
                    {item.category === 'action' ? (
                      <QuickActionIcon actionKey={item.actionKey} />
                    ) : item.category === 'workspace' ? (
                      <span className="rp-hud-ws-icon-wrap">
                        <FolderIcon size={14} />
                        {wsColorVar && (
                          <span
                            className="rp-hud-ws-dot"
                            style={{ backgroundColor: wsColorVar }}
                          />
                        )}
                      </span>
                    ) : item.category === 'stashed' ? (
                      <ArchiveIcon size={14} className="rp-muted" />
                    ) : (
                      <SessionStatusIndicator
                        status={item.status}
                        attention={item.category === 'attention'}
                      />
                    )}
                  </span>

                  <span className="rp-hud-item-main">
                    <span className="rp-hud-item-title rp-truncate">{item.title}</span>
                    {item.subtitle && (
                      <span className="rp-hud-item-subtitle rp-truncate">{item.subtitle}</span>
                    )}
                  </span>

                  <span className="rp-hud-item-trailing">
                    {item.attentionReason && (
                      <span className="rp-hud-attention-pill">{item.attentionReason}</span>
                    )}
                    {item.workspaceName && item.category !== 'workspace' && (
                      <span className="rp-hud-ws-pill">{item.workspaceName}</span>
                    )}
                    {item.providerId && (
                      <span className="rp-provider-chip">{getProviderBadge(item.providerId)}</span>
                    )}
                    {item.shortcut && <kbd className="rp-kbd">{item.shortcut}</kbd>}
                  </span>
                </button>
              </div>
            );
          })}

          {rankedItems.length === 0 && (
            <div className="rp-hud-empty">
              <SearchIcon size={18} className="rp-muted" />
              <span>No matching sessions, workspaces, or actions for “{query}”.</span>
            </div>
          )}
        </div>

        <div className="rp-hud-footer">
          <span className="rp-hud-footer-hint">
            <kbd className="rp-kbd">↑↓</kbd> Navigate
          </span>
          <span className="rp-hud-footer-hint">
            <kbd className="rp-kbd">↩</kbd> Open / Run
          </span>
          <span className="rp-hud-footer-hint">
            <kbd className="rp-kbd">Esc</kbd> Dismiss
          </span>
        </div>
      </div>
    </div>
  );
}
