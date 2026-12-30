import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { useMemo, useState } from 'react';
import {
  DEFAULT_ORACLE_MODEL_PRESETS,
  useWorkbenchStore,
} from '../../store/workbenchStore';
import { ORACLE_HTTP_PROVIDERS } from '../agent/OracleChatPopover';
import { useContextDrawerStore } from '../context/contextDrawerStore';
import {
  AlertTriangleIcon,
  CheckIcon,
  ChevronRightIcon,
  CopyIcon,
  ServerRackIcon,
  ShieldIcon,
  SlidersIcon,
} from '../icons';
import { usePopover } from './usePopover';

export type MCPToolbarVisualKind = 'active' | 'attention' | 'inactive';

export interface MCPToolbarVisualState {
  kind: MCPToolbarVisualKind;
  tone: 'green' | 'amber' | 'gray';
  statusLabel: string;
  helpText: string;
}

export function resolveMcpToolbarVisualState(params: {
  connected: boolean;
  running: boolean;
  errorMessage?: string | null;
}): MCPToolbarVisualState {
  const trimmedError = params.errorMessage?.trim() || null;
  if (trimmedError) {
    return {
      kind: 'attention',
      tone: 'amber',
      statusLabel: 'Attention',
      helpText: trimmedError,
    };
  }
  if (!params.connected) {
    return {
      kind: 'attention',
      tone: 'amber',
      statusLabel: 'Connecting…',
      helpText: 'Connecting to local MCP daemon…',
    };
  }
  if (params.running) {
    return {
      kind: 'active',
      tone: 'green',
      statusLabel: 'Active',
      helpText: 'MCP tools enabled for this window',
    };
  }
  return {
    kind: 'inactive',
    tone: 'gray',
    statusLabel: 'Inactive',
    helpText: 'Enable MCP tools for this window',
  };
}

export function MCPServerTogglePopover() {
  const connected = useWorkbenchStore((s) => s.connected);
  const error = useWorkbenchStore((s) => s.error);
  const hello = useWorkbenchStore((s) => s.hello);
  const mcpState = useWorkbenchStore((s) => s.mcpState);
  const mcpAutoStart = useWorkbenchStore((s) => s.mcpAutoStart);
  const mcpUseModelPresets = useWorkbenchStore((s) => s.mcpUseModelPresets);
  const mcpOraclePresetId = useWorkbenchStore((s) => s.mcpOraclePresetId);
  const mcpFallbackOracleModel = useWorkbenchStore((s) => s.mcpFallbackOracleModel);
  const mcpEnabledToolsCount = useWorkbenchStore((s) => s.mcpEnabledToolsCount);
  const toggleMcpRunning = useWorkbenchStore((s) => s.toggleMcpRunning);
  const setMcpAutoStart = useWorkbenchStore((s) => s.setMcpAutoStart);
  const setMcpUseModelPresets = useWorkbenchStore((s) => s.setMcpUseModelPresets);
  const setMcpOraclePresetId = useWorkbenchStore((s) => s.setMcpOraclePresetId);
  const setMcpFallbackOracleModel = useWorkbenchStore((s) => s.setMcpFallbackOracleModel);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);
  const openModal = useWorkbenchStore((s) => s.openModal);

  const builder = useContextDrawerStore((s) => s.builder);
  const setBuilderProvider = useContextDrawerStore((s) => s.setBuilderProvider);

  const { open, setOpen, containerRef } = usePopover(false);
  const [copied, setCopied] = useState(false);

  const visualState = resolveMcpToolbarVisualState({
    connected,
    running: mcpState.running,
    errorMessage: error,
  });

  const isActive = connected && mcpState.running;
  const endpointText =
    mcpState.endpoint ??
    (hello ? `repoprompt-mcp (${hello.platform} • PID ${hello.pid})` : 'repoprompt-mcp (local IPC)');

  const mergedProviders = useMemo(() => getMergedProviders(), [getMergedProviders, hello]);

  const builderSelectValue = `${builder.providerId}::${builder.modelId}`;
  const hasKnownBuilderOption = useMemo(() => {
    for (const provider of mergedProviders) {
      if (provider.models.some((m) => `${provider.id}::${m.id}` === builderSelectValue)) {
        return true;
      }
    }
    for (const httpProv of ORACLE_HTTP_PROVIDERS) {
      if (httpProv.models.some((m) => `${httpProv.id}::${m.id}` === builderSelectValue)) {
        return true;
      }
    }
    return false;
  }, [mergedProviders, builderSelectValue]);

  const enabledToolsDetail = !connected
    ? 'Waiting for daemon listener…'
    : mcpState.running
      ? `${mcpEnabledToolsCount} tools enabled`
      : 'Tools disabled for this window';

  const handleCopyEndpoint = async () => {
    try {
      await writeText(endpointText);
    } catch {
      await navigator.clipboard?.writeText(endpointText);
    }
    setCopied(true);
    setTimeout(() => setCopied(false), 1400);
  };

  const openDashboard = () => {
    setOpen(false);
    openModal('mcpStatus');
  };

  const openSettingsTab = (tab: string) => {
    setOpen(false);
    openModal('settings', tab);
  };

  const handleContextBuilderChange = (rawValue: string) => {
    const sep = rawValue.indexOf('::');
    if (sep === -1) {
      setBuilderProvider(rawValue);
      return;
    }
    const providerId = rawValue.slice(0, sep);
    const modelId = rawValue.slice(sep + 2);
    setBuilderProvider(providerId, modelId);
  };

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-icon-btn rp-mcp-btn is-mcp-${visualState.kind} ${open ? 'is-open' : ''}`}
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
        aria-haspopup="dialog"
        aria-label={`MCP Server (${visualState.statusLabel})`}
        title={`MCP Server — ${visualState.helpText}`}
      >
        <ServerRackIcon size={15} className={`rp-mcp-icon tone-${visualState.tone}`} />
        {mcpState.clients.length > 0 && (
          <span className="rp-micro-count">{mcpState.clients.length}</span>
        )}
      </button>

      {open && (
        <div
          className="rp-popover rp-mcp-popover align-right"
          role="dialog"
          aria-label="MCP Server Quick Settings"
        >
          {/* Section 1: Header */}
          <div className="rp-mcp-section rp-mcp-header-section">
            <div className="rp-mcp-row-between">
              <h3 className="rp-mcp-title">MCP Server</h3>
              <span className="rp-mcp-window-badge">Window 1</span>
            </div>
            <p className="rp-mcp-description">
              Model-Context-Protocol server enables external tools to interact with your codebase.
            </p>
            {error && (
              <div className="rp-inline-warn-banner" role="status">
                <AlertTriangleIcon size={13} />
                <span>{error}</span>
              </div>
            )}
          </div>

          <div className="rp-mcp-divider" />

          {/* Section 2: Server Control */}
          <div className="rp-mcp-section">
            <div className="rp-mcp-row-between rp-mcp-status-row">
              <div className="rp-mcp-status-indicator">
                <span className={`rp-status-dot rp-mcp-status-dot tone-${visualState.tone}`} />
                <div className="rp-mcp-status-text">
                  <span className={`rp-mcp-status-label ${isActive ? 'is-active' : ''}`}>
                    {visualState.statusLabel}
                  </span>
                  <span className="rp-mcp-caption">{enabledToolsDetail}</span>
                </div>
              </div>

              <label
                className="rp-switch"
                title={isActive ? 'Pause MCP tools for this window' : 'Enable MCP tools for this window'}
              >
                <input
                  type="checkbox"
                  checked={isActive}
                  disabled={!connected}
                  aria-label="Enable MCP Server"
                  onChange={() => toggleMcpRunning()}
                />
                <span className="rp-switch-track" />
              </label>
            </div>

            <div className="rp-mcp-row-between">
              <label
                className="rp-mcp-inline-toggle"
                title="Automatically start the MCP server when RepoPrompt launches"
              >
                <span className="rp-switch">
                  <input
                    type="checkbox"
                    checked={mcpAutoStart}
                    onChange={(e) => setMcpAutoStart(e.target.checked)}
                  />
                  <span className="rp-switch-track" />
                </span>
                <span className="rp-mcp-control-label">Auto-Start</span>
              </label>

              <button
                type="button"
                className="rp-mcp-connections-btn"
                onClick={openDashboard}
                title="Inspect connected MCP clients and live events"
              >
                <span>Connections ({mcpState.clients.length})</span>
                <ChevronRightIcon size={11} />
              </button>
            </div>
          </div>

          <div className="rp-mcp-divider" />

          {/* Section 3: Oracle Model Presets */}
          <div className="rp-mcp-section">
            <div className="rp-mcp-row-between">
              <h4 className="rp-mcp-subheading">Oracle Model Presets</h4>
              <button
                type="button"
                className="rp-btn rp-btn-subtle rp-btn-xs"
                onClick={() => openSettingsTab('modelPresets')}
                title="Manage Oracle Model Presets in Settings"
              >
                <SlidersIcon size={11} />
                <span>Manage</span>
              </button>
            </div>

            <label
              className="rp-mcp-row-between rp-mcp-toggle-row"
              title="When enabled, list_models returns user-defined presets. When disabled, returns only the current oracle model."
            >
              <span className="rp-mcp-control-label">Use Oracle Model Presets for MCP</span>
              <span className="rp-switch">
                <input
                  type="checkbox"
                  checked={mcpUseModelPresets}
                  onChange={(e) => setMcpUseModelPresets(e.target.checked)}
                />
                <span className="rp-switch-track" />
              </span>
            </label>

            {mcpUseModelPresets ? (
              <div className="rp-mcp-field">
                <select
                  className="rp-select rp-select-sm rp-mcp-select"
                  aria-label="Active Oracle Model Preset"
                  value={mcpOraclePresetId}
                  onChange={(e) => setMcpOraclePresetId(e.target.value)}
                >
                  <optgroup label="Oracle Model Presets">
                    {DEFAULT_ORACLE_MODEL_PRESETS.map((preset) => (
                      <option key={preset.id} value={preset.id}>
                        {preset.name} ({preset.provider})
                      </option>
                    ))}
                  </optgroup>
                  <optgroup label="HTTP Planning Models">
                    {ORACLE_HTTP_PROVIDERS.flatMap((provider) =>
                      provider.models.map((model) => (
                        <option
                          key={`${provider.id}::${model.id}`}
                          value={`http::${provider.id}::${model.id}`}
                        >
                          {provider.shortBadge} · {model.label}
                        </option>
                      )),
                    )}
                  </optgroup>
                </select>
                <span className="rp-mcp-caption">
                  {DEFAULT_ORACLE_MODEL_PRESETS.length} presets available · Used by{' '}
                  <code className="rp-mono">list_models</code>,{' '}
                  <code className="rp-mono">oracle_send</code>, and{' '}
                  <code className="rp-mono">ask_oracle</code>.
                </span>
              </div>
            ) : (
              <div className="rp-mcp-field">
                <select
                  className="rp-select rp-select-sm rp-mcp-select"
                  aria-label="Fallback Oracle Planning Model"
                  value={mcpFallbackOracleModel}
                  onChange={(e) => setMcpFallbackOracleModel(e.target.value)}
                >
                  {ORACLE_HTTP_PROVIDERS.map((provider) => (
                    <optgroup key={provider.id} label={provider.displayName}>
                      {provider.models.map((model) => (
                        <option key={model.id} value={`${provider.id}::${model.id}`}>
                          {provider.shortBadge} · {model.label}
                        </option>
                      ))}
                    </optgroup>
                  ))}
                </select>
                <span className="rp-mcp-caption">
                  MCP tools will use the selected current oracle model only.
                </span>
              </div>
            )}
          </div>

          <div className="rp-mcp-divider" />

          {/* Section 4: Context Builder Agent */}
          <div className="rp-mcp-section">
            <div className="rp-mcp-row-between">
              <h4 className="rp-mcp-subheading">Context Builder Agent</h4>
              <button
                type="button"
                className="rp-mcp-inline-link"
                onClick={() => openSettingsTab('contextBuilder')}
                title="Open Context Builder Settings"
              >
                <span>Settings…</span>
              </button>
            </div>

            <div className="rp-mcp-field">
              <select
                className="rp-select rp-select-sm rp-mcp-select"
                aria-label="Context Builder Agent and Model"
                value={builderSelectValue}
                onChange={(e) => handleContextBuilderChange(e.target.value)}
              >
                {!hasKnownBuilderOption && (
                  <option value={builderSelectValue}>
                    {builder.providerId} · {builder.modelId}
                  </option>
                )}
                {mergedProviders.map((provider) => (
                  <optgroup
                    key={provider.id}
                    label={`${provider.displayName}${provider.available ? '' : ' (Not detected)'}`}
                  >
                    {provider.models.map((model) => (
                      <option key={`${provider.id}::${model.id}`} value={`${provider.id}::${model.id}`}>
                        {provider.shortBadge} · {model.displayName}
                      </option>
                    ))}
                  </optgroup>
                ))}
                {ORACLE_HTTP_PROVIDERS.map((httpProvider) => (
                  <optgroup key={`http-${httpProvider.id}`} label={`${httpProvider.displayName} (HTTP)`}>
                    {httpProvider.models.map((model) => (
                      <option
                        key={`${httpProvider.id}::${model.id}`}
                        value={`${httpProvider.id}::${model.id}`}
                      >
                        {httpProvider.shortBadge} · {model.label}
                      </option>
                    ))}
                  </optgroup>
                ))}
              </select>
              <span className="rp-mcp-caption">
                Used by <code className="rp-mono">context_builder</code> MCP tool.
              </span>
            </div>
          </div>

          <div className="rp-mcp-divider" />

          {/* Section 5: Quick Actions */}
          <div className="rp-mcp-section">
            <h4 className="rp-mcp-subheading">Quick Actions</h4>

            <div className="rp-mcp-endpoint-row">
              <span className="rp-mcp-endpoint-value rp-mono rp-truncate" title={endpointText}>
                {endpointText}
              </span>
              <button
                type="button"
                className="rp-btn rp-btn-subtle rp-btn-xs"
                onClick={() => void handleCopyEndpoint()}
                title="Copy MCP transport endpoint"
              >
                {copied ? <CheckIcon size={11} /> : <CopyIcon size={11} />}
                <span>{copied ? 'Copied' : 'Copy'}</span>
              </button>
            </div>

            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-sm rp-btn-full"
              onClick={openDashboard}
            >
              <ServerRackIcon size={12} />
              <span>MCP Connections Dashboard…</span>
            </button>
          </div>

          <div className="rp-mcp-divider" />

          {/* Section 6: Settings Links Footer */}
          <div className="rp-mcp-footer-links" aria-label="MCP Settings Shortcuts">
            <button
              type="button"
              className="rp-mcp-footer-link"
              onClick={() => openSettingsTab('mcpServer')}
            >
              <ServerRackIcon size={12} />
              <span>MCP Server Settings…</span>
              <ChevronRightIcon size={11} className="rp-mcp-footer-chevron" />
            </button>
            <button
              type="button"
              className="rp-mcp-footer-link"
              onClick={() => openSettingsTab('mcpTools')}
            >
              <SlidersIcon size={12} />
              <span>MCP Tools…</span>
              <ChevronRightIcon size={11} className="rp-mcp-footer-chevron" />
            </button>
            <button
              type="button"
              className="rp-mcp-footer-link"
              onClick={() => openSettingsTab('workspaceApprovals')}
            >
              <ShieldIcon size={12} />
              <span>Workspace Approvals…</span>
              <ChevronRightIcon size={11} className="rp-mcp-footer-chevron" />
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
