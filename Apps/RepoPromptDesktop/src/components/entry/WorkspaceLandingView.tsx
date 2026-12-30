import { open as openDialog } from '@tauri-apps/plugin-dialog';
import { useState } from 'react';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { resolveWorkspaceColorCssVar } from '../../theme/workspaceColors';
import {
  FolderIcon,
  FolderPlusIcon,
  GearIcon,
  SparklesIcon,
  XMarkIcon,
} from '../icons';

function formatRelativeTime(iso: string): string {
  const diffMs = Date.now() - new Date(iso).getTime();
  if (!Number.isFinite(diffMs) || diffMs < 60_000) return 'Just now';
  const mins = Math.floor(diffMs / 60_000);
  if (mins < 60) return `${mins}m ago`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return `${hrs}h ago`;
  const days = Math.floor(hrs / 24);
  if (days < 30) return `${days}d ago`;
  return new Date(iso).toLocaleDateString();
}

export function WorkspaceLandingView() {
  const connected = useWorkbenchStore((s) => s.connected);
  const hello = useWorkbenchStore((s) => s.hello);
  const workspace = useWorkbenchStore((s) => s.workspace);
  const recentWorkspaces = useWorkbenchStore((s) => s.recentWorkspaces);
  const openWorkspace = useWorkbenchStore((s) => s.openWorkspace);
  const removeRecentWorkspace = useWorkbenchStore((s) => s.removeRecentWorkspace);
  const setRootRoute = useWorkbenchStore((s) => s.setRootRoute);
  const setEntrySubTab = useWorkbenchStore((s) => s.setEntrySubTab);
  const openModal = useWorkbenchStore((s) => s.openModal);

  const [pathInput, setPathInput] = useState('');
  const [openingPath, setOpeningPath] = useState<string | null>(null);

  const handleOpenPath = async (targetPath: string) => {
    const trimmed = targetPath.trim();
    if (!trimmed) return;
    setOpeningPath(trimmed);
    try {
      await openWorkspace(trimmed);
    } finally {
      setOpeningPath(null);
    }
  };

  const handleBrowseFolder = async () => {
    try {
      const selected = await openDialog({ directory: true, multiple: false });
      if (typeof selected === 'string' && selected) {
        setPathInput(selected);
        await handleOpenPath(selected);
      }
    } catch {
      // Safe fallback when running in browser preview without Tauri dialog plugin
    }
  };

  const availableProviders = hello?.providers.filter((p) => p.available).length ?? 0;

  return (
    <div className="rp-entry-content">
      <div className="rp-entry-hero">
        <div className="rp-entry-mark">
          <SparklesIcon size={22} />
        </div>
        <h1 className="rp-entry-title">RepoPrompt CE</h1>
        <p className="rp-entry-subtitle">
          Agent-first multi-root workspace orchestration with fail-closed permissions, Pi Agent,
          Google Antigravity, Codex, and Claude Code.
        </p>

        <div className="rp-entry-status-row">
          <span className={`rp-badge-pill ${connected ? 'tone-green' : 'tone-amber'}`}>
            <span className={`rp-status-dot ${connected ? 'tone-green' : 'tone-amber'}`} />
            {connected && hello
              ? `Daemon Ready · ${hello.platform} · ${availableProviders} active provider${availableProviders === 1 ? '' : 's'}`
              : 'Connecting to local daemon...'}
          </span>
          {workspace && (
            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-sm"
              onClick={() => setRootRoute('main')}
            >
              Return to {workspace.name}
            </button>
          )}
        </div>
      </div>

      {/* Open Folder / Path Card */}
      <section className="rp-entry-card">
        <div className="rp-entry-open-row">
          <button
            type="button"
            className="rp-btn rp-btn-primary"
            onClick={() => void handleBrowseFolder()}
          >
            <FolderPlusIcon size={15} />
            <span>Open Folder...</span>
          </button>

          <div className="rp-entry-path-form">
            <input
              type="text"
              className="rp-input"
              placeholder="Or enter a repository path (e.g. /Users/you/project)..."
              value={pathInput}
              onChange={(e) => setPathInput(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Enter' && pathInput.trim()) {
                  void handleOpenPath(pathInput);
                }
              }}
            />
            <button
              type="button"
              className="rp-btn rp-btn-subtle"
              disabled={!pathInput.trim() || openingPath !== null}
              onClick={() => void handleOpenPath(pathInput)}
            >
              {openingPath ? 'Opening...' : 'Open'}
            </button>
          </div>
        </div>
      </section>

      {/* Recent Workspaces Grid */}
      <section className="rp-entry-section">
        <div className="rp-entry-section-header">
          <h2>Recent Workspaces</h2>
          <div className="rp-entry-section-actions">
            <button
              type="button"
              className="rp-btn rp-btn-ghost rp-btn-sm"
              onClick={() => setEntrySubTab('onboarding')}
            >
              Configure Providers
            </button>
            <button
              type="button"
              className="rp-btn rp-btn-ghost rp-btn-sm"
              onClick={() => openModal('settings', 'overview')}
            >
              <GearIcon size={13} />
              <span>Settings</span>
            </button>
          </div>
        </div>

        {recentWorkspaces.length === 0 ? (
          <div className="rp-entry-empty-card">
            <FolderIcon size={24} className="rp-muted" />
            <div className="rp-entry-empty-title">No recent workspaces yet</div>
            <p className="rp-entry-empty-desc">
              Open a local repository folder above to launch the 3-column Agent Mode workspace.
            </p>
          </div>
        ) : (
          <div className="rp-recent-grid">
            {recentWorkspaces.map((entry) => {
              const dotColor = resolveWorkspaceColorCssVar(entry.colorId);
              const primaryPath = entry.rootPaths[0] ?? entry.id;
              return (
                <div key={entry.id} className="rp-recent-card">
                  <button
                    type="button"
                    className="rp-recent-card-main"
                    onClick={() => void handleOpenPath(primaryPath)}
                    disabled={openingPath !== null}
                  >
                    <div className="rp-recent-card-top">
                      <span
                        className={`rp-ws-dot ${dotColor ? '' : 'is-none'}`}
                        style={dotColor ? { backgroundColor: dotColor } : undefined}
                      />
                      <span className="rp-recent-card-name">{entry.name}</span>
                      <span className="rp-recent-card-time">
                        {formatRelativeTime(entry.lastOpenedISO)}
                      </span>
                    </div>
                    <div className="rp-recent-card-path rp-mono" title={primaryPath}>
                      {primaryPath}
                    </div>
                    <div className="rp-recent-card-meta">
                      <span>
                        {entry.rootPaths.length} root{entry.rootPaths.length === 1 ? '' : 's'}
                      </span>
                    </div>
                  </button>
                  <button
                    type="button"
                    className="rp-recent-remove-btn"
                    onClick={(e) => {
                      e.stopPropagation();
                      removeRecentWorkspace(entry.id);
                    }}
                    title="Remove from recents"
                    aria-label={`Remove ${entry.name} from recent workspaces`}
                  >
                    <XMarkIcon size={12} />
                  </button>
                </div>
              );
            })}
          </div>
        )}
      </section>
    </div>
  );
}
