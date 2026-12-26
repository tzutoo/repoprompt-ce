import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { useState } from 'react';
import { useWorkbenchStore } from '../../store/workbenchStore';
import {
  CheckIcon,
  CopyIcon,
  PauseIcon,
  PlayIcon,
  RefreshIcon,
  ServerRackIcon,
  ShieldIcon,
  SlidersIcon,
  XMarkIcon,
} from '../icons';

function formatEventTime(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '';
  return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' });
}

export function MCPStatusModal() {
  const activeModal = useWorkbenchStore((s) => s.activeModal);
  const closeModal = useWorkbenchStore((s) => s.closeModal);
  const connected = useWorkbenchStore((s) => s.connected);
  const hello = useWorkbenchStore((s) => s.hello);
  const mcpState = useWorkbenchStore((s) => s.mcpState);
  const mcpEvents = useWorkbenchStore((s) => s.mcpEvents);
  const setMcpRunning = useWorkbenchStore((s) => s.setMcpRunning);
  const connect = useWorkbenchStore((s) => s.connect);
  const openModal = useWorkbenchStore((s) => s.openModal);

  const [copiedEndpoint, setCopiedEndpoint] = useState(false);

  if (activeModal !== 'mcpStatus') return null;

  const isRunning = connected && mcpState.running;
  const statusTone = !connected ? 'amber' : isRunning ? 'green' : 'gray';
  const statusLabel = !connected ? 'Connecting' : isRunning ? 'Running' : 'Paused';
  const endpointText =
    mcpState.endpoint ??
    (hello ? `repoprompt-mcp (${hello.platform} • PID ${hello.pid})` : 'repoprompt-mcp (local IPC)');

  const handleCopyEndpoint = async () => {
    try {
      await writeText(endpointText);
    } catch {
      await navigator.clipboard?.writeText(endpointText);
    }
    setCopiedEndpoint(true);
    setTimeout(() => setCopiedEndpoint(false), 1400);
  };

  return (
    <div className="rp-modal-scrim" onClick={closeModal} role="presentation">
      <div
        className="rp-modal-dialog rp-mcp-dashboard"
        role="dialog"
        aria-modal="true"
        aria-label="MCP Server Dashboard"
        onClick={(e) => e.stopPropagation()}
      >
        {/* Header */}
        <div className="rp-modal-header rp-mcp-dash-header">
          <div className="rp-mcp-dash-title-group">
            <ServerRackIcon size={16} />
            <div>
              <h3>MCP Server Dashboard</h3>
              <div className="rp-mcp-dash-subtitle">
                <span className={`rp-status-dot tone-${statusTone}`} />
                <span>{statusLabel}</span>
                {hello && (
                  <>
                    <span>·</span>
                    <span className="rp-mono">
                      v{hello.daemonBuildVersion} · PID {hello.pid}
                    </span>
                  </>
                )}
              </div>
            </div>
          </div>

          <div className="rp-mcp-dash-header-actions">
            <button
              type="button"
              className={`rp-btn rp-btn-sm ${isRunning ? 'rp-btn-subtle' : 'rp-btn-primary'}`}
              disabled={!connected}
              onClick={() => setMcpRunning(!mcpState.running)}
              title={isRunning ? 'Pause MCP Server' : 'Start MCP Server'}
            >
              {isRunning ? <PauseIcon size={11} /> : <PlayIcon size={11} />}
              <span>{isRunning ? 'Stop' : 'Start'}</span>
            </button>
            <button
              type="button"
              className="rp-icon-btn rp-icon-btn-sm"
              onClick={() => void connect()}
              title="Refresh daemon status"
              aria-label="Refresh daemon status"
            >
              <RefreshIcon size={13} />
            </button>
            <button
              type="button"
              className="rp-icon-btn rp-icon-btn-sm"
              onClick={closeModal}
              aria-label="Close MCP Dashboard"
            >
              <XMarkIcon size={14} />
            </button>
          </div>
        </div>

        {/* Scrollable Body */}
        <div className="rp-mcp-dash-body">
          {/* Transport Endpoint & Daemon Details */}
          <div className="rp-mcp-card">
            <div className="rp-mcp-card-row">
              <span className="rp-mcp-card-label">Transport Endpoint</span>
              <button
                type="button"
                className="rp-btn rp-btn-ghost rp-btn-xs"
                onClick={() => void handleCopyEndpoint()}
              >
                {copiedEndpoint ? <CheckIcon size={11} /> : <CopyIcon size={11} />}
                <span>{copiedEndpoint ? 'Copied' : 'Copy'}</span>
              </button>
            </div>
            <div className="rp-mcp-endpoint-box rp-mono">{endpointText}</div>
            <div className="rp-mcp-meta-grid">
              <div className="rp-mcp-meta-cell">
                <span className="rp-kv-label">Daemon PID</span>
                <span className="rp-kv-value rp-mono">{hello ? hello.pid : '—'}</span>
              </div>
              <div className="rp-mcp-meta-cell">
                <span className="rp-kv-label">Build</span>
                <span className="rp-kv-value rp-mono">
                  {hello ? `v${hello.daemonBuildVersion}` : '—'}
                </span>
              </div>
              <div className="rp-mcp-meta-cell">
                <span className="rp-kv-label">Protocol</span>
                <span className="rp-kv-value rp-mono">
                  {hello ? `v${hello.protocolVersion}` : '—'}
                </span>
              </div>
              <div className="rp-mcp-meta-cell">
                <span className="rp-kv-label">Platform</span>
                <span className="rp-kv-value rp-mono">{hello?.platform ?? 'local'}</span>
              </div>
            </div>
          </div>

          {/* Connected External Clients Table */}
          <div className="rp-mcp-section">
            <div className="rp-mcp-section-header">
              <span>Connected External Clients</span>
              <span className="rp-pill-badge">{mcpState.clients.length}</span>
            </div>

            {mcpState.clients.length === 0 ? (
              <div className="rp-mcp-empty-box">
                No external MCP clients connected right now. Built-in Agent Mode providers (Pi,
                Antigravity, Codex, Claude) connect via the local headless MCP bridge automatically.
              </div>
            ) : (
              <div className="rp-mcp-table-wrap">
                <table className="rp-mcp-table">
                  <thead>
                    <tr>
                      <th>Client</th>
                      <th>PID</th>
                      <th>Workspace</th>
                      <th>Last Seen</th>
                    </tr>
                  </thead>
                  <tbody>
                    {mcpState.clients.map((client) => (
                      <tr key={client.id}>
                        <td>{client.name}</td>
                        <td className="rp-mono">{client.pid}</td>
                        <td className="rp-truncate">{client.workspace ?? 'Active'}</td>
                        <td className="rp-mono">{formatEventTime(client.lastSeenISO)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>

          {/* Live Event Feed */}
          <div className="rp-mcp-section">
            <div className="rp-mcp-section-header">
              <span>Live Event Feed</span>
              <span className="rp-pill-badge">{mcpEvents.length}</span>
            </div>
            <div className="rp-mcp-event-feed">
              {mcpEvents.length === 0 ? (
                <div className="rp-muted-note">
                  Waiting for MCP server or external client events…
                </div>
              ) : (
                mcpEvents.slice(0, 12).map((evt) => (
                  <div key={evt.id} className="rp-mcp-event-row">
                    <span className="rp-mcp-event-time rp-mono">
                      {formatEventTime(evt.timestampISO)}
                    </span>
                    <span className={`rp-mcp-event-kind is-${evt.kind}`}>{evt.kind}</span>
                    <span className="rp-mcp-event-msg">{evt.message}</span>
                  </div>
                ))
              )}
            </div>
          </div>
        </div>

        {/* Footer Quick Jumps */}
        <div className="rp-mcp-dash-footer">
          <button
            type="button"
            className="rp-btn rp-btn-subtle rp-btn-sm"
            onClick={() => openModal('settings', 'mcpTools')}
          >
            <SlidersIcon size={13} />
            <span>MCP Tools Settings</span>
          </button>
          <button
            type="button"
            className="rp-btn rp-btn-subtle rp-btn-sm"
            onClick={() => openModal('settings', 'workspaceApprovals')}
          >
            <ShieldIcon size={13} />
            <span>Workspace Approvals</span>
          </button>
        </div>
      </div>
    </div>
  );
}
