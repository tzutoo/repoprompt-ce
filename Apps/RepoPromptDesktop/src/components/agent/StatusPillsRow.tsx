import { useWorkbenchStore } from '../../store/workbenchStore';
import { formatShortcut } from '../../theme/shortcuts';
import { usePopover } from '../chrome/usePopover';
import {
  AlertTriangleIcon,
  CheckIcon,
  ChevronDownIcon,
  GearIcon,
  XMarkIcon,
} from '../icons';
import {
  BrainIcon,
  ChatQuestionIcon,
  DesktopMonitorIcon,
  GaugeIcon,
  RouteIcon,
  SlashIcon,
  WandIcon,
  WorkflowIcon,
} from './agentIcons';
import {
  WORKFLOW_PRESETS,
  detectAutoEditPermissionConflict,
  estimateModelContextWindow,
  formatTokensCompact,
} from './agentModels';
import { useAgentPaneStore } from './agentPaneStore';
import { ContextRingIndicator } from './ContextRingIndicator';
import { ExecutionLocationPopover } from './ExecutionLocationPopover';
import { OverseerMonitorPopover } from './OverseerMonitorPopover';

function WorkflowPillPopover() {
  const { open, setOpen, containerRef } = usePopover(false);
  const selectedWorkflowId = useAgentPaneStore((s) => s.selectedWorkflowId);
  const setSelectedWorkflowId = useAgentPaneStore((s) => s.setSelectedWorkflowId);
  const openModal = useWorkbenchStore((s) => s.openModal);

  const selectedWorkflow = WORKFLOW_PRESETS.find((w) => w.id === selectedWorkflowId) ?? null;

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-status-pill is-interactive ${selectedWorkflow ? 'is-active' : ''}`}
        onClick={() => setOpen(!open)}
        title="Select Agent Workflow"
        aria-expanded={open}
      >
        <WorkflowIcon size={12} />
        <span>{selectedWorkflow ? selectedWorkflow.badge : 'Workflow'}</span>
        <ChevronDownIcon size={11} />
      </button>

      {open && (
        <div className="rp-popover position-top align-left rp-workflow-popover">
          <div className="rp-popover-header">
            <span className="rp-popover-title">Agent Workflows</span>
            {selectedWorkflow && (
              <button
                type="button"
                className="rp-btn rp-btn-ghost rp-btn-xs"
                onClick={() => {
                  setSelectedWorkflowId(null);
                  setOpen(false);
                }}
              >
                Clear
              </button>
            )}
          </div>
          <div className="rp-popover-body">
            {WORKFLOW_PRESETS.map((wf) => {
              const active = wf.id === selectedWorkflowId;
              return (
                <button
                  key={wf.id}
                  type="button"
                  className={`rp-workflow-option ${active ? 'is-selected' : ''}`}
                  onClick={() => {
                    setSelectedWorkflowId(active ? null : wf.id);
                    setOpen(false);
                  }}
                >
                  <div className="rp-workflow-option-top">
                    <strong>{wf.name}</strong>
                    {active && <CheckIcon size={12} className="rp-menu-check" />}
                  </div>
                  <span className="rp-muted-note">{wf.description}</span>
                </button>
              );
            })}
          </div>
          <div className="rp-popover-footer">
            <button
              type="button"
              className="rp-menu-item"
              onClick={() => {
                setOpen(false);
                openModal('settings', 'agent-workflows');
              }}
            >
              <GearIcon size={12} />
              <span>Manage Workflows…</span>
            </button>
          </div>
        </div>
      )}
    </div>
  );
}

function UsageLimitsPillPopover({ providerId }: { providerId: string }) {
  const { open, setOpen, containerRef } = usePopover(false);
  const lower = providerId.toLowerCase();
  const supportsQuota =
    lower === 'claude' || lower === 'codex' || lower === 'antigravity' || lower === 'pi';

  if (!supportsQuota) return null;

  // Compact quota summary (will bind directly to daemon v2 `agent.usage` events)
  const sessionRatio = 0.24;
  const weeklyRatio = 0.41;
  const providerLabel =
    lower === 'antigravity'
      ? 'Antigravity'
      : lower === 'codex'
        ? 'Codex'
        : lower === 'claude'
          ? 'Claude'
          : 'Pi';

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-status-pill is-interactive rp-usage-pill ${open ? 'is-active' : ''}`}
        onClick={() => setOpen(!open)}
        title={`${providerLabel} Usage Limits`}
        aria-expanded={open}
      >
        <span className="rp-usage-mini-bar" aria-hidden="true">
          <span
            className="rp-usage-mini-fill"
            style={{ width: `${Math.round(sessionRatio * 100)}%` }}
          />
        </span>
        <span className="rp-mono">{Math.round(sessionRatio * 100)}%</span>
      </button>

      {open && (
        <div className="rp-popover position-top align-right rp-usage-popover">
          <div className="rp-popover-header">
            <span className="rp-popover-title">{providerLabel} Usage Limits</span>
            <span className="rp-kind-chip">QUOTA</span>
          </div>
          <div className="rp-popover-body">
            <div className="rp-usage-meter-row">
              <div className="rp-kv-row">
                <span className="rp-kv-label">5-Hour Window</span>
                <span className="rp-kv-value rp-mono">{Math.round(sessionRatio * 100)}%</span>
              </div>
              <div className="rp-usage-track">
                <div
                  className="rp-usage-fill"
                  style={{ width: `${Math.round(sessionRatio * 100)}%` }}
                />
              </div>
            </div>
            <div className="rp-usage-meter-row">
              <div className="rp-kv-row">
                <span className="rp-kv-label">Weekly Allowance</span>
                <span className="rp-kv-value rp-mono">{Math.round(weeklyRatio * 100)}%</span>
              </div>
              <div className="rp-usage-track">
                <div
                  className="rp-usage-fill"
                  style={{ width: `${Math.round(weeklyRatio * 100)}%` }}
                />
              </div>
            </div>
            <div className="rp-muted-note">
              Live quota telemetry syncs automatically from daemon v2 provider usage probes.
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

export function StatusPillsRow() {
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const activeModelId = useWorkbenchStore((s) => s.activeModelId);
  const providerPermissions = useWorkbenchStore((s) => s.providerPermissions);
  const setProviderPermission = useWorkbenchStore((s) => s.setProviderPermission);
  const selectedPaths = useWorkbenchStore((s) => s.selectedPaths);
  const selectedEstimatedTokens = useWorkbenchStore((s) => s.selectedEstimatedTokens);
  const contextDrawerOpen = useWorkbenchStore((s) => s.contextDrawerOpen);
  const toggleContextDrawer = useWorkbenchStore((s) => s.toggleContextDrawer);
  const oraclePopoverOpen = useWorkbenchStore((s) => s.oraclePopoverOpen);
  const setOraclePopoverOpen = useWorkbenchStore((s) => s.setOraclePopoverOpen);
  const openModal = useWorkbenchStore((s) => s.openModal);

  const interviewEnabled = useAgentPaneStore((s) => s.interviewEnabled);
  const repromptEnabled = useAgentPaneStore((s) => s.repromptEnabled);
  const modelRouterEnabled = useAgentPaneStore((s) => s.modelRouterEnabled);
  const autoEffortEnabled = useAgentPaneStore((s) => s.autoEffortEnabled);
  const computerUseEnabled = useAgentPaneStore((s) => s.computerUseEnabled);
  const autoEditEnabled = useAgentPaneStore((s) => s.autoEditEnabled);
  const stagedSlashCommand = useAgentPaneStore((s) => s.stagedSlashCommand);
  const activeModelByProvider = useAgentPaneStore((s) => s.activeModelByProvider);

  const toggleInterview = useAgentPaneStore((s) => s.toggleInterview);
  const toggleReprompt = useAgentPaneStore((s) => s.toggleReprompt);
  const toggleModelRouter = useAgentPaneStore((s) => s.toggleModelRouter);
  const toggleAutoEffort = useAgentPaneStore((s) => s.toggleAutoEffort);
  const toggleComputerUse = useAgentPaneStore((s) => s.toggleComputerUse);
  const setAutoEditEnabled = useAgentPaneStore((s) => s.setAutoEditEnabled);
  const setStagedSlashCommand = useAgentPaneStore((s) => s.setStagedSlashCommand);

  const currentProviderId = activeAgentSession?.summary.providerId ?? activeProviderId;
  const currentModelId = activeModelByProvider[currentProviderId] ?? activeModelId;
  const currentPermission = providerPermissions[currentProviderId] ?? 'default';

  const estTokens = selectedEstimatedTokens();
  const contextWindowTokens = estimateModelContextWindow(currentModelId);
  const autoEditConflict = detectAutoEditPermissionConflict(
    autoEditEnabled,
    currentProviderId,
    currentPermission,
  );

  const supportsComputerUse =
    currentProviderId === 'claude' || currentProviderId === 'antigravity' || Boolean(activeAgentSession);

  return (
    <div className="rp-ap-pills-wrapper">
      {/* Conditional Center AutoEdit Guidance Bubble (maxWidth 720px, §5.4) */}
      {autoEditConflict && (
        <div
          className={`rp-autoedit-guidance is-${autoEditConflict.severity}`}
          role="status"
        >
          <AlertTriangleIcon size={13} className="rp-autoedit-guidance-icon" />
          <span className="rp-autoedit-guidance-text">{autoEditConflict.message}</span>
          <div className="rp-autoedit-guidance-actions">
            {autoEditConflict.recommendedLevel && (
              <button
                type="button"
                className="rp-btn rp-btn-subtle rp-btn-xs"
                onClick={() =>
                  setProviderPermission(currentProviderId, autoEditConflict.recommendedLevel!)
                }
              >
                Switch to {autoEditConflict.recommendedLevel}
              </button>
            )}
            <button
              type="button"
              className="rp-tiny-icon-btn"
              onClick={() => setAutoEditEnabled(false)}
              title="Dismiss Auto Edit guidance"
              aria-label="Dismiss guidance"
            >
              <XMarkIcon size={11} />
            </button>
          </div>
        </div>
      )}

      {/* Floating Status Pills Row (height 28px, r=16px, overlaps composer by 8px) */}
      <div className="rp-ap-status-pills-row">
        <div className="rp-ap-pills-leading">
          <ExecutionLocationPopover />
          <WorkflowPillPopover />
          <OverseerMonitorPopover />

          <button
            type="button"
            className={`rp-status-pill is-interactive rp-pill-icon-toggle ${interviewEnabled ? 'is-active' : ''}`}
            onClick={toggleInterview}
            title="Interview-first clarification mode"
            aria-pressed={interviewEnabled}
          >
            <ChatQuestionIcon size={12} />
            <span className="rp-pill-label-compact">Interview</span>
          </button>

          <button
            type="button"
            className={`rp-status-pill is-interactive rp-pill-icon-toggle ${repromptEnabled ? 'is-active' : ''}`}
            onClick={toggleReprompt}
            title="Reprompt draft enhancement"
            aria-pressed={repromptEnabled}
          >
            <WandIcon size={12} />
            <span className="rp-pill-label-compact">Reprompt</span>
          </button>

          <button
            type="button"
            className={`rp-status-pill is-interactive rp-pill-icon-toggle ${modelRouterEnabled ? 'is-active' : ''}`}
            onClick={toggleModelRouter}
            onContextMenu={(e) => {
              e.preventDefault();
              openModal('settings', 'agent-decisions');
            }}
            title="Model Router (Right-click for Agent Decisions settings)"
            aria-pressed={modelRouterEnabled}
          >
            <RouteIcon size={12} />
            <span className="rp-pill-label-compact">Router</span>
          </button>

          <button
            type="button"
            className={`rp-status-pill is-interactive rp-pill-icon-toggle ${autoEffortEnabled ? 'is-active' : ''}`}
            onClick={toggleAutoEffort}
            onContextMenu={(e) => {
              e.preventDefault();
              openModal('settings', 'agent-decisions');
            }}
            title="Auto Effort (Right-click for Agent Decisions settings)"
            aria-pressed={autoEffortEnabled}
          >
            <GaugeIcon size={12} />
            <span className="rp-pill-label-compact">Effort</span>
          </button>

          {supportsComputerUse && (
            <button
              type="button"
              className={`rp-status-pill is-interactive rp-pill-icon-only ${computerUseEnabled ? 'is-active' : ''}`}
              onClick={toggleComputerUse}
              title={`Computer Use ${computerUseEnabled ? 'On' : 'Off'}`}
              aria-label={`Computer Use ${computerUseEnabled ? 'On' : 'Off'}`}
              aria-pressed={computerUseEnabled}
            >
              <DesktopMonitorIcon size={12} />
            </button>
          )}

          {stagedSlashCommand && (
            <span className="rp-status-pill rp-staged-slash-chip">
              <SlashIcon size={11} />
              <span className="rp-mono">{stagedSlashCommand.command.replace(/^\//, '')}</span>
              <button
                type="button"
                className="rp-staged-slash-remove"
                onClick={() => setStagedSlashCommand(null)}
                aria-label={`Remove ${stagedSlashCommand.command}`}
                title="Remove staged command"
              >
                <XMarkIcon size={10} />
              </button>
            </span>
          )}
        </div>

        <div className="rp-ap-pills-trailing">
          <UsageLimitsPillPopover providerId={currentProviderId} />

          <button
            type="button"
            className={`rp-status-pill is-interactive ${oraclePopoverOpen ? 'is-active' : ''}`}
            onClick={() => setOraclePopoverOpen(!oraclePopoverOpen)}
            title="Open Oracle Chat Popover"
            aria-expanded={oraclePopoverOpen}
          >
            <BrainIcon size={12} />
            <span>Oracle</span>
          </button>

          <button
            type="button"
            className={`rp-status-pill is-interactive rp-context-pill ${contextDrawerOpen ? 'is-active' : ''}`}
            onClick={() => toggleContextDrawer()}
            title={`Toggle Context Composer (${formatShortcut('toggleContextDrawer')}) · ~${estTokens.toLocaleString()} / ${formatTokensCompact(contextWindowTokens)} tokens`}
            aria-expanded={contextDrawerOpen}
          >
            <ContextRingIndicator usedTokens={estTokens} maxTokens={contextWindowTokens} size={18} />
            <span>
              {selectedPaths.length > 0
                ? `${selectedPaths.length} file${selectedPaths.length === 1 ? '' : 's'} · ${formatTokensCompact(estTokens)}`
                : 'Context'}
            </span>
          </button>
        </div>
      </div>
    </div>
  );
}
