import { listen } from '@tauri-apps/api/event';
import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { useEffect, useMemo, useRef, useState } from 'react';
import { AgentChatDetailView } from './components/agent/AgentChatDetailView';
import { UnifiedTitlebar } from './components/chrome/UnifiedTitlebar';
import { ContextComposerDrawer } from './components/context/ContextComposerDrawer';
import { WorkspaceEntryRootView } from './components/entry/WorkspaceEntryRootView';
import { ModalHostSlot } from './components/modals/ModalHostSlot';
import {
  SettingsWindowRoot,
  parseSettingsWindowParams,
} from './components/modals/SettingsModal';
import { SessionsSidebar } from './components/sidebar/SessionsSidebar';
import { attachDaemonStreamListeners } from './protocol/daemonStream';
import {
  type UiSyncMessage,
  isTauriRuntime,
  useWorkbenchStore,
} from './store/workbenchStore';
import {
  clampWidth,
  computeContextDrawerBounds,
  computeSidebarBounds,
} from './theme/layoutSizing';
import { useGlobalShortcuts } from './theme/shortcuts';

function useSharedWindowBootstrap() {
  const appearanceMode = useWorkbenchStore((s) => s.appearanceMode);
  const fontScale = useWorkbenchStore((s) => s.fontScale);
  const connect = useWorkbenchStore((s) => s.connect);

  // Initial daemon handshake & persistent duplex v2 stream subscription
  useEffect(() => {
    const detachStreams = attachDaemonStreamListeners();
    void connect();
    return () => {
      detachStreams();
    };
  }, [connect]);

  // Apply theme & font scale attributes to root element
  useEffect(() => {
    const root = document.documentElement;
    if (appearanceMode === 'system') {
      root.removeAttribute('data-theme');
    } else {
      root.setAttribute('data-theme', appearanceMode);
    }
    root.setAttribute('data-font-scale', fontScale);
  }, [appearanceMode, fontScale]);

  // Live cross-window UI & settings sync (main <-> dedicated Settings window)
  useEffect(() => {
    if (!isTauriRuntime()) return;
    let active = true;
    let unlisten: (() => void) | null = null;
    void listen<UiSyncMessage>('rpce://ui-sync', (event) => {
      if (!active) return;
      useWorkbenchStore.getState().applyUiSyncPatch(event.payload);
    })
      .then((fn) => {
        if (active) {
          unlisten = fn;
        } else {
          fn();
        }
      })
      .catch(() => {});

    return () => {
      active = false;
      unlisten?.();
    };
  }, []);
}

function SettingsWindowApp({ initialTab }: { initialTab: string }) {
  useSharedWindowBootstrap();
  return <SettingsWindowRoot initialTab={initialTab} />;
}

function MainWorkbenchApp() {
  useSharedWindowBootstrap();

  const rootRoute = useWorkbenchStore((s) => s.rootRoute);
  const fontScale = useWorkbenchStore((s) => s.fontScale);
  const error = useWorkbenchStore((s) => s.error);
  const clearError = useWorkbenchStore((s) => s.clearError);

  const sidebarOpen = useWorkbenchStore((s) => s.sidebarOpen);
  const sidebarWidth = useWorkbenchStore((s) => s.sidebarWidth);
  const setSidebarWidth = useWorkbenchStore((s) => s.setSidebarWidth);
  const contextDrawerOpen = useWorkbenchStore((s) => s.contextDrawerOpen);
  const contextDrawerWidth = useWorkbenchStore((s) => s.contextDrawerWidth);
  const setContextDrawerWidth = useWorkbenchStore((s) => s.setContextDrawerWidth);

  const shellBodyRef = useRef<HTMLDivElement | null>(null);
  const [containerWidth, setContainerWidth] = useState<number>(() =>
    typeof window !== 'undefined' ? window.innerWidth : 1360,
  );
  const [draggingDivider, setDraggingDivider] = useState<'sidebar' | 'drawer' | null>(null);

  // Native File -> New Session menu action
  useEffect(() => {
    if (!isTauriRuntime()) return;
    let active = true;
    let unlisten: (() => void) | null = null;
    void listen('rpce://menu-new-session', () => {
      if (!active) return;
      const s = useWorkbenchStore.getState();
      if (s.rootRoute === 'main') {
        void s.createAgentSession(s.activeProviderId);
      }
    })
      .then((fn) => {
        if (active) {
          unlisten = fn;
        } else {
          fn();
        }
      })
      .catch(() => {});

    return () => {
      active = false;
      unlisten?.();
    };
  }, []);

  // Track container width for exact AgentSidebarSizing & AgentContextInspectorColumnSizing
  useEffect(() => {
    const el = shellBodyRef.current;
    if (!el || typeof ResizeObserver === 'undefined') {
      const onResize = () => setContainerWidth(window.innerWidth);
      window.addEventListener('resize', onResize);
      return () => window.removeEventListener('resize', onResize);
    }
    const observer = new ResizeObserver((entries) => {
      const entry = entries[0];
      if (entry) {
        setContainerWidth(Math.round(entry.contentRect.width));
      }
    });
    observer.observe(el);
    return () => observer.disconnect();
  }, [rootRoute]);

  const sidebarBounds = useMemo(
    () => computeSidebarBounds(containerWidth, fontScale),
    [containerWidth, fontScale],
  );
  const effectiveSidebarWidth = sidebarOpen
    ? clampWidth(sidebarWidth, sidebarBounds)
    : 0;
  const detailWidth = Math.max(360, containerWidth - effectiveSidebarWidth);
  const drawerBounds = useMemo(
    () => computeContextDrawerBounds(detailWidth),
    [detailWidth],
  );
  const effectiveDrawerWidth = contextDrawerOpen
    ? clampWidth(contextDrawerWidth, drawerBounds)
    : 0;

  // Global cross-OS keyboard shortcuts (§5.7 D)
  const shortcutHandlers = useMemo(
    () => ({
      toggleContextDrawer: () => {
        const s = useWorkbenchStore.getState();
        if (s.rootRoute === 'main') s.toggleContextDrawer();
      },
      toggleSidebar: () => {
        const s = useWorkbenchStore.getState();
        if (s.rootRoute === 'main') s.toggleSidebar();
      },
      newSession: () => {
        const s = useWorkbenchStore.getState();
        if (s.rootRoute === 'main') {
          void s.createAgentSession(s.activeProviderId);
        }
      },
      closeOrStashSession: () => {
        const s = useWorkbenchStore.getState();
        const activeId = s.activeAgentSession?.summary.id;
        if (s.rootRoute === 'main' && activeId) {
          s.stashSession(activeId);
        }
      },
      reopenStashedSession: () => {
        const s = useWorkbenchStore.getState();
        if (s.rootRoute === 'main') s.reopenLastStashed();
      },
      navigationHudWindow: () => {
        const s = useWorkbenchStore.getState();
        s.setNavigationHudScope('window');
        s.openModal('navigationHUD');
      },
      navigationHudAll: () => {
        const s = useWorkbenchStore.getState();
        s.setNavigationHudScope('all');
        s.openModal('navigationHUD');
      },
      nextAttentionSession: () => {
        const s = useWorkbenchStore.getState();
        const attention = s.agentSessions.find(
          (sess) =>
            !s.deletedSessionIds.includes(sess.id) &&
            !s.stashedSessionIds.includes(sess.id) &&
            (s.sessionMeta[sess.id]?.awaitingApproval ||
              s.sessionMeta[sess.id]?.mergeAttention ||
              sess.status === 'failed'),
        );
        if (attention) {
          void s.selectAgentSession(attention.id);
        }
      },
      prevRootSession: () => {
        const s = useWorkbenchStore.getState();
        const list = s.agentSessions.filter(
          (sess) =>
            !s.deletedSessionIds.includes(sess.id) &&
            !s.stashedSessionIds.includes(sess.id) &&
            !s.sessionMeta[sess.id]?.parentSessionId,
        );
        if (list.length === 0) return;
        const idx = list.findIndex((sess) => sess.id === s.activeAgentSession?.summary.id);
        const prevIdx = idx <= 0 ? list.length - 1 : idx - 1;
        void s.selectAgentSession(list[prevIdx].id);
      },
      nextRootSession: () => {
        const s = useWorkbenchStore.getState();
        const list = s.agentSessions.filter(
          (sess) =>
            !s.deletedSessionIds.includes(sess.id) &&
            !s.stashedSessionIds.includes(sess.id) &&
            !s.sessionMeta[sess.id]?.parentSessionId,
        );
        if (list.length === 0) return;
        const idx = list.findIndex((sess) => sess.id === s.activeAgentSession?.summary.id);
        const nextIdx = idx < 0 || idx >= list.length - 1 ? 0 : idx + 1;
        void s.selectAgentSession(list[nextIdx].id);
      },
      switchSessionIndex: (index: number) => {
        const s = useWorkbenchStore.getState();
        if (s.rootRoute !== 'main') return;
        const list = s.agentSessions.filter(
          (sess) =>
            !s.deletedSessionIds.includes(sess.id) &&
            !s.stashedSessionIds.includes(sess.id),
        );
        const target = list[index];
        if (target) {
          void s.selectAgentSession(target.id);
        }
      },
      focusComposer: () => {
        const s = useWorkbenchStore.getState();
        if (s.rootRoute === 'main') s.focusComposer();
      },
      stopActiveRun: () => {
        const s = useWorkbenchStore.getState();
        if (s.rootRoute === 'main') void s.stopActiveAgentSession();
      },
      pinSession: () => {
        const s = useWorkbenchStore.getState();
        const id = s.activeAgentSession?.summary.id;
        if (id) s.pinSession(id);
      },
      renameSession: () => {
        const s = useWorkbenchStore.getState();
        if (s.activeAgentSession) s.triggerRenameTitle();
      },
      handoffSession: () => {
        const s = useWorkbenchStore.getState();
        const id = s.activeAgentSession?.summary.id;
        if (id) void s.handoffSession(id);
      },
      copySessionId: () => {
        const s = useWorkbenchStore.getState();
        const id = s.activeAgentSession?.summary.id;
        if (!id) return;
        void (async () => {
          try {
            await writeText(id);
          } catch {
            await navigator.clipboard?.writeText(id);
          }
          s.showTitleCopiedNotice('Copied ID');
        })();
      },
      openSettings: () => {
        useWorkbenchStore.getState().openModal('settings', 'overview');
      },
      escape: () => {
        const s = useWorkbenchStore.getState();
        if (s.activeModal) {
          s.closeModal();
        } else if (s.oraclePopoverOpen) {
          s.setOraclePopoverOpen(false);
        }
      },
    }),
    [],
  );

  useGlobalShortcuts(shortcutHandlers);

  // Smooth pointer-drag resize handlers
  const startSidebarResize = (e: React.PointerEvent<HTMLDivElement>) => {
    e.preventDefault();
    const startX = e.clientX;
    const startWidth = effectiveSidebarWidth;
    setDraggingDivider('sidebar');

    const onMove = (moveEvent: PointerEvent) => {
      const next = clampWidth(startWidth + (moveEvent.clientX - startX), sidebarBounds);
      setSidebarWidth(next);
    };
    const onUp = () => {
      setDraggingDivider(null);
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
    };

    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  };

  const startDrawerResize = (e: React.PointerEvent<HTMLDivElement>) => {
    e.preventDefault();
    const startX = e.clientX;
    const startWidth = effectiveDrawerWidth;
    setDraggingDivider('drawer');

    const onMove = (moveEvent: PointerEvent) => {
      const delta = startX - moveEvent.clientX;
      const next = clampWidth(startWidth + delta, drawerBounds);
      setContextDrawerWidth(next);
    };
    const onUp = () => {
      setDraggingDivider(null);
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
    };

    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  };

  return (
    <>
      {rootRoute === 'workspaceEntry' ? (
        <WorkspaceEntryRootView />
      ) : (
        <div className={`rp-app-shell ${draggingDivider ? 'is-resizing' : ''}`}>
          <UnifiedTitlebar />

          {error && (
            <div className="rp-banner rp-banner-error" role="alert">
              <span>{error}</span>
              <button
                type="button"
                className="rp-btn rp-btn-ghost rp-btn-xs"
                onClick={clearError}
              >
                Dismiss
              </button>
            </div>
          )}

          <div className="rp-three-col-shell" ref={shellBodyRef}>
            {sidebarOpen && (
              <>
                <div
                  className="rp-col-sidebar"
                  style={{ width: `${effectiveSidebarWidth}px` }}
                >
                  <SessionsSidebar />
                </div>
                <div
                  className={`rp-resize-handle ${draggingDivider === 'sidebar' ? 'is-dragging' : ''}`}
                  role="separator"
                  aria-orientation="vertical"
                  aria-label="Resize sessions sidebar"
                  onPointerDown={startSidebarResize}
                  onDoubleClick={() => setSidebarWidth(sidebarBounds.ideal)}
                />
              </>
            )}

            <div className="rp-col-center">
              <AgentChatDetailView />
            </div>

            {contextDrawerOpen && (
              <>
                <div
                  className={`rp-resize-handle ${draggingDivider === 'drawer' ? 'is-dragging' : ''}`}
                  role="separator"
                  aria-orientation="vertical"
                  aria-label="Resize context inspector"
                  onPointerDown={startDrawerResize}
                  onDoubleClick={() => setContextDrawerWidth(drawerBounds.ideal)}
                />
                <div
                  className="rp-col-drawer"
                  style={{ width: `${effectiveDrawerWidth}px` }}
                >
                  <ContextComposerDrawer />
                </div>
              </>
            )}
          </div>
        </div>
      )}

      <ModalHostSlot />
    </>
  );
}

export function App() {
  const { isSettingsWindow, initialTab } = useMemo(
    () =>
      parseSettingsWindowParams(
        typeof window !== 'undefined' ? window.location.search : '',
      ),
    [],
  );

  if (isSettingsWindow) {
    return <SettingsWindowApp initialTab={initialTab} />;
  }

  return <MainWorkbenchApp />;
}
