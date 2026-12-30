import { listen } from '@tauri-apps/api/event';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { useEffect, useMemo, useRef, useState } from 'react';
import {
  AppearanceMode,
  SubagentPermissionPolicy,
  isTauriRuntime,
  useWorkbenchStore,
} from '../../store/workbenchStore';
import {
  FONT_SCALE_PRESETS,
  FontScalePreset,
  scaledClamped,
} from '../../theme/layoutSizing';
import { isMacPlatform } from '../../theme/shortcuts';
import { WORKSPACE_COLORS } from '../../theme/workspaceColors';
import {
  BrainIcon,
  ChatQuestionIcon,
  RouteIcon,
  WorkflowIcon,
  WrenchIcon,
} from '../agent/agentIcons';
import { WORKFLOW_PRESETS } from '../agent/agentModels';
import { useAgentPaneStore } from '../agent/agentPaneStore';
import { ORACLE_HTTP_PROVIDERS } from '../agent/OracleChatPopover';
import { useContextDrawerStore } from '../context/contextDrawerStore';
import {
  AlertTriangleIcon,
  CheckIcon,
  ChevronDownIcon,
  ChevronUpIcon,
  CodeIcon,
  CopyIcon,
  CpuIcon,
  FolderIcon,
  GearIcon,
  LayersIcon,
  LockIcon,
  RefreshIcon,
  SearchIcon,
  ServerRackIcon,
  ShieldIcon,
  SlidersIcon,
  SparklesIcon,
  TerminalIcon,
  TrashIcon,
  XMarkIcon,
} from '../icons';
import { MCPStatusModal } from './MCPStatusModal';
import {
  FULL_SHORTCUT_REFERENCE_ROWS,
  SETTINGS_SECTIONS,
  SettingsIconKey,
  SettingsTabId,
  getSettingsTab,
  resolveSettingsTabId,
  resolveWorkflowPresetScope,
  searchSettingsTabs,
} from './settingsRegistry';
import './modals.css';

export interface SettingsModalProps {
  mode?: 'modal' | 'window';
  initialTab?: string;
}

export function parseSettingsWindowParams(search: string): {
  isSettingsWindow: boolean;
  initialTab: string;
} {
  const params = new URLSearchParams(search);
  return {
    isSettingsWindow: params.get('window') === 'settings',
    initialTab: params.get('tab') || 'overview',
  };
}

export function extractSelectTabPayload(payload: unknown): string | null {
  if (typeof payload === 'string') {
    const trimmed = payload.trim();
    return trimmed ? trimmed : null;
  }
  if (payload && typeof payload === 'object' && 'tab' in payload) {
    const tab = (payload as { tab?: unknown }).tab;
    if (typeof tab === 'string' && tab.trim()) {
      return tab.trim();
    }
  }
  return null;
}

export function formatSettingsWindowTitle(tabTitle: string): string {
  return `Settings — ${tabTitle}`;
}

export {
  FULL_SHORTCUT_REFERENCE_ROWS,
  SETTINGS_SECTIONS,
  SETTINGS_TABS,
  getSettingsTab,
  resolveSettingsTabId,
  resolveWorkflowPresetScope,
  searchSettingsTabs,
} from './settingsRegistry';
export type {
  SettingsSectionId,
  SettingsSectionSpec,
  SettingsTabId,
  SettingsTabSpec,
} from './settingsRegistry';

const CLI_PROVIDER_LAUNCH_META: Record<
  string,
  { command: string; transportLabel: string; docsHint: string }
> = {
  pi: {
    command: 'pi --mode rpc',
    transportLabel: 'NDJSON RPC',
    docsHint: 'Default fail-closed: --no-builtin-tools + PiApprovalGate extension.',
  },
  antigravity: {
    command: 'agy acp',
    transportLabel: 'ACP',
    docsHint: 'Isolated ACP profile with compound thought-level models & fail-closed .autoEdit.',
  },
  codex: {
    command: 'codex app-server',
    transportLabel: 'App Server',
    docsHint: 'OpenAI Codex sandboxed execution & reasoning effort controls.',
  },
  claude: {
    command: 'claude --output-format stream-json',
    transportLabel: 'CLI Stream',
    docsHint: 'Anthropic Claude Code CLI with interactive approval cards & effort levels.',
  },
  opencode: {
    command: 'opencode acp',
    transportLabel: 'ACP',
    docsHint: 'OpenCode ACP headless agent integration.',
  },
  devin: {
    command: 'devin acp',
    transportLabel: 'ACP',
    docsHint: 'Devin ACP headless agent integration.',
  },
  'grok-build': {
    command: 'grok acp',
    transportLabel: 'ACP',
    docsHint: 'Grok Build ACP headless agent integration.',
  },
  cursor: {
    command: 'cursor-agent acp',
    transportLabel: 'ACP',
    docsHint: 'Cursor Agent ACP headless integration.',
  },
};

const DEFAULT_MCP_TOOLS: readonly { id: string; group: string; description: string }[] = [
  { id: 'get_file_tree', group: 'Workspace', description: 'Browse workspace directory hierarchy' },
  { id: 'file_search', group: 'Workspace', description: 'Fast regex path & content search' },
  { id: 'read_file', group: 'Workspace', description: 'Read workspace file slices & contents' },
  { id: 'get_code_structure', group: 'CodeMaps', description: 'Extract symbol outlines & codemaps' },
  { id: 'workspace_context', group: 'Context', description: 'Snapshot selection, prompt, and tokens' },
  { id: 'manage_selection', group: 'Context', description: 'Add, slice, or remove selected context files' },
  { id: 'apply_edits', group: 'Mutations', description: 'Apply structured search/replace file edits' },
  { id: 'git', group: 'VCS', description: 'Inspect status, diff, log, and blame' },
  { id: 'agent_run', group: 'Agent Mode', description: 'Start, wait on, or steer Agent Mode runs' },
  { id: 'agent_manage', group: 'Agent Mode', description: 'List agents, sessions, and overseer links' },
  { id: 'chats', group: 'Oracle', description: 'Query configured HTTP Oracle models' },
];

const INITIAL_PROMPT_ORDER = [
  { id: 'instructions', label: 'User Instructions & System Prompt' },
  { id: 'fileTree', label: 'Workspace File Tree' },
  { id: 'codeMaps', label: 'Symbol Code Maps' },
  { id: 'selectedFiles', label: 'Selected Files & Line Slices' },
  { id: 'gitDiff', label: 'Git Diff Context' },
];

function SettingsTabIcon({ icon, size = 14 }: { icon: SettingsIconKey; size?: number }) {
  switch (icon) {
    case 'brain':
      return <BrainIcon size={size} />;
    case 'terminal':
      return <TerminalIcon size={size} />;
    case 'cpu':
      return <CpuIcon size={size} />;
    case 'lock':
      return <LockIcon size={size} />;
    case 'workflow':
      return <WorkflowIcon size={size} />;
    case 'route':
      return <RouteIcon size={size} />;
    case 'sparkles':
      return <SparklesIcon size={size} />;
    case 'sliders':
      return <SlidersIcon size={size} />;
    case 'bell':
      return <AlertTriangleIcon size={size} />;
    case 'refresh':
      return <RefreshIcon size={size} />;
    case 'code':
      return <CodeIcon size={size} />;
    case 'gear':
      return <GearIcon size={size} />;
    case 'shield':
      return <ShieldIcon size={size} />;
    case 'server':
      return <ServerRackIcon size={size} />;
    case 'wrench':
      return <WrenchIcon size={size} />;
    case 'layers':
      return <LayersIcon size={size} />;
    case 'folder':
      return <FolderIcon size={size} />;
    case 'chat':
      return <ChatQuestionIcon size={size} />;
    case 'copy':
      return <CopyIcon size={size} />;
    default:
      return <GearIcon size={size} />;
  }
}

export function SettingsModal({ mode = 'modal', initialTab }: SettingsModalProps = {}) {
  const isWindowMode = mode === 'window';
  const activeModal = useWorkbenchStore((s) => s.activeModal);
  const settingsInitialTab = useWorkbenchStore((s) => s.settingsInitialTab);
  const closeModal = useWorkbenchStore((s) => s.closeModal);
  const connected = useWorkbenchStore((s) => s.connected);
  const hello = useWorkbenchStore((s) => s.hello);
  const connect = useWorkbenchStore((s) => s.connect);
  const settings = useWorkbenchStore((s) => s.settings);
  const updateSettings = useWorkbenchStore((s) => s.updateSettings);
  const credentials = useWorkbenchStore((s) => s.credentials);
  const setCredential = useWorkbenchStore((s) => s.setCredential);
  const deleteCredential = useWorkbenchStore((s) => s.deleteCredential);
  const appearanceMode = useWorkbenchStore((s) => s.appearanceMode);
  const setAppearanceMode = useWorkbenchStore((s) => s.setAppearanceMode);
  const fontScale = useWorkbenchStore((s) => s.fontScale);
  const setFontScale = useWorkbenchStore((s) => s.setFontScale);
  const useNativeTitlebar = useWorkbenchStore((s) => s.useNativeTitlebar);
  const setUseNativeTitlebar = useWorkbenchStore((s) => s.setUseNativeTitlebar);
  const providerPermissions = useWorkbenchStore((s) => s.providerPermissions);
  const setProviderPermission = useWorkbenchStore((s) => s.setProviderPermission);
  const subagentPermissionPolicy = useWorkbenchStore((s) => s.subagentPermissionPolicy);
  const setSubagentPermissionPolicy = useWorkbenchStore((s) => s.setSubagentPermissionPolicy);
  const resetAllPermissions = useWorkbenchStore((s) => s.resetAllPermissions);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const activeModelId = useWorkbenchStore((s) => s.activeModelId);
  const setActiveProvider = useWorkbenchStore((s) => s.setActiveProvider);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);
  const mcpState = useWorkbenchStore((s) => s.mcpState);
  const setMcpRunning = useWorkbenchStore((s) => s.setMcpRunning);
  const openModal = useWorkbenchStore((s) => s.openModal);
  const workspace = useWorkbenchStore((s) => s.workspace);
  const recentWorkspaces = useWorkbenchStore((s) => s.recentWorkspaces);
  const workspaceColorId = useWorkbenchStore((s) => s.workspaceColorId);
  const setWorkspaceColor = useWorkbenchStore((s) => s.setWorkspaceColor);
  const openWorkspace = useWorkbenchStore((s) => s.openWorkspace);
  const removeRecentWorkspace = useWorkbenchStore((s) => s.removeRecentWorkspace);
  const agentSessions = useWorkbenchStore((s) => s.agentSessions);
  const overseerLinks = useWorkbenchStore((s) => s.overseerLinks);
  const createOverseerLink = useWorkbenchStore((s) => s.createOverseerLink);
  const revokeOverseerLink = useWorkbenchStore((s) => s.revokeOverseerLink);

  const selectedWorkflowId = useAgentPaneStore((s) => s.selectedWorkflowId);
  const setSelectedWorkflowId = useAgentPaneStore((s) => s.setSelectedWorkflowId);
  const modelRouterEnabled = useAgentPaneStore((s) => s.modelRouterEnabled);
  const toggleModelRouter = useAgentPaneStore((s) => s.toggleModelRouter);
  const autoEffortEnabled = useAgentPaneStore((s) => s.autoEffortEnabled);
  const toggleAutoEffort = useAgentPaneStore((s) => s.toggleAutoEffort);

  const activePresetId = useContextDrawerStore((s) => s.activePresetId);
  const getAllPresets = useContextDrawerStore((s) => s.getAllPresets);
  const selectCopyPreset = useContextDrawerStore((s) => s.selectCopyPreset);
  const builder = useContextDrawerStore((s) => s.builder);
  const setBuilderProvider = useContextDrawerStore((s) => s.setBuilderProvider);
  const setBuilderAutoFollowUp = useContextDrawerStore((s) => s.setBuilderAutoFollowUp);

  const resolvedSeedTab = isWindowMode ? (initialTab ?? settingsInitialTab) : settingsInitialTab;
  const [selectedTab, setSelectedTab] = useState<SettingsTabId>(() =>
    resolveSettingsTabId(resolvedSeedTab),
  );
  const [workflowScope, setWorkflowScope] = useState<'all' | 'copy' | 'chat'>(() =>
    resolveWorkflowPresetScope(resolvedSeedTab),
  );
  const [searchQuery, setSearchQuery] = useState('');
  const [credDrafts, setCredDrafts] = useState<Record<string, string>>({});
  const [cliPathOverrides, setCliPathOverrides] = useState<Record<string, string>>({});
  const [mcpToolEnabled, setMcpToolEnabled] = useState<Record<string, boolean>>(() =>
    Object.fromEntries(DEFAULT_MCP_TOOLS.map((t) => [t.id, true])),
  );
  const [workspaceApprovals, setWorkspaceApprovals] = useState({
    createWorkspace: 'ask',
    deleteWorkspace: 'ask',
    addFolder: 'ask',
    removeFolder: 'ask',
  });
  const [notificationsCfg, setNotificationsCfg] = useState({
    approvalPrompt: true,
    clarifyingQuestion: true,
    turnCompleted: true,
    soundEnabled: false,
  });
  const [telemetryCfg, setTelemetryCfg] = useState({
    localPerfDiagnostics: false,
    crashReports: false,
  });
  const [remoteCfg, setRemoteCfg] = useState({
    enabled: false,
    readOnlyObserve: true,
  });
  const [customApiCfg, setCustomApiCfg] = useState({
    name: 'Local OpenAI-Compatible',
    baseUrl: 'http://localhost:8080/v1',
    defaultModel: 'local-model',
  });
  const [modelConfigCfg, setModelConfigCfg] = useState({
    temperature: '0.2',
    maxOutputTokens: '8192',
    streamMarkdown: true,
    showCodeCopyButtons: true,
  });
  const [promptOrder, setPromptOrder] = useState(INITIAL_PROMPT_ORDER);
  const [shortcutPlatformPreview, setShortcutPlatformPreview] = useState<'mac' | 'other'>(() =>
    isMacPlatform() ? 'mac' : 'other',
  );
  const [overseerId, setOverseerId] = useState('');
  const [targetId, setTargetId] = useState('');
  const [copiedEndpoint, setCopiedEndpoint] = useState(false);

  const searchInputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    if (!isWindowMode && activeModal === 'settings') {
      setSelectedTab(resolveSettingsTabId(settingsInitialTab));
      setWorkflowScope(resolveWorkflowPresetScope(settingsInitialTab));
      setSearchQuery('');
    }
  }, [isWindowMode, activeModal, settingsInitialTab]);

  useEffect(() => {
    if (isWindowMode && initialTab) {
      setSelectedTab(resolveSettingsTabId(initialTab));
      setWorkflowScope(resolveWorkflowPresetScope(initialTab));
      setSearchQuery('');
    }
  }, [isWindowMode, initialTab]);

  const providers = useMemo(() => getMergedProviders(), [getMergedProviders, hello]);
  const credentialMap = useMemo(
    () => new Map(credentials.map((c) => [c.id.toLowerCase(), c])),
    [credentials],
  );
  const searchResults = useMemo(() => searchSettingsTabs(searchQuery), [searchQuery]);
  const currentTabSpec = getSettingsTab(selectedTab);
  const sidebarWidthPx = Math.round(scaledClamped(220, 280, fontScale, 200));

  // Keep OS window title & document.title synced with active tab in window mode
  useEffect(() => {
    if (!isWindowMode) return;
    const nextTitle = formatSettingsWindowTitle(currentTabSpec.title);
    if (typeof document !== 'undefined') {
      document.title = nextTitle;
    }
    if (isTauriRuntime()) {
      void getCurrentWindow()
        .setTitle(nextTitle)
        .catch(() => {});
    }
  }, [isWindowMode, currentTabSpec.title]);

  // Listen for `settings://select-tab` retargeting events from main window / OS menu
  useEffect(() => {
    if (!isWindowMode || !isTauriRuntime()) return;
    let active = true;
    let unlisten: (() => void) | null = null;
    void listen<unknown>('settings://select-tab', (event) => {
      if (!active) return;
      const requestedTab = extractSelectTabPayload(event.payload);
      if (requestedTab) {
        setSelectedTab(resolveSettingsTabId(requestedTab));
        setWorkflowScope(resolveWorkflowPresetScope(requestedTab));
        setSearchQuery('');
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
  }, [isWindowMode]);

  // Close dedicated Settings window on Cmd+W / Ctrl+W; leave Escape for inputs/search
  // (mirrors SettingsWindowCoordinator.swift:18-21).
  useEffect(() => {
    if (!isWindowMode) return;
    const onKeyDown = (event: KeyboardEvent) => {
      const mac = isMacPlatform();
      const modPressed = mac ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey;
      if (modPressed && !event.altKey && !event.shiftKey && event.key.toLowerCase() === 'w') {
        event.preventDefault();
        if (isTauriRuntime()) {
          void getCurrentWindow()
            .close()
            .catch(() => window.close());
        } else {
          window.close();
        }
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [isWindowMode]);

  if (!isWindowMode && activeModal !== 'settings') return null;

  const handleSaveCredential = async (credId: string) => {
    const val = (credDrafts[credId] ?? '').trim();
    if (!val) return;
    await setCredential(credId, val);
    setCredDrafts((prev) => ({ ...prev, [credId]: '' }));
  };

  const handleCopyEndpoint = async () => {
    const endpoint =
      mcpState.endpoint ??
      (hello ? `repoprompt-mcp (${hello.platform} • PID ${hello.pid})` : 'repoprompt-mcp');
    try {
      await writeText(endpoint);
    } catch {
      await navigator.clipboard?.writeText(endpoint);
    }
    setCopiedEndpoint(true);
    setTimeout(() => setCopiedEndpoint(false), 1400);
  };

  const movePromptOrder = (index: number, delta: -1 | 1) => {
    const target = index + delta;
    if (target < 0 || target >= promptOrder.length) return;
    const next = [...promptOrder];
    [next[index], next[target]] = [next[target], next[index]];
    setPromptOrder(next);
  };

  const renderDetailContent = () => {
    switch (selectedTab) {
      /* ================================================================
       * SECTION 1: AGENT MODE (7 tabs)
       * ================================================================ */
      case 'overview': {
        const availableCount = providers.filter((p) => p.available).length;
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <div className="rp-set-card-head">
                <div>
                  <h4>Agent Mode Status</h4>
                  <p className="rp-muted-note">
                    {availableCount} of {providers.length} agent providers currently detected via
                    daemon. Pi Agent and Google Antigravity default to fail-closed permissions.
                  </p>
                </div>
                <button
                  type="button"
                  className="rp-btn rp-btn-subtle rp-btn-sm"
                  onClick={() => void connect()}
                >
                  <RefreshIcon size={12} />
                  <span>Re-probe Daemon</span>
                </button>
              </div>
              <div className="rp-set-overview-grid">
                {(
                  [
                    ['cliProviders', 'CLI Providers', 'Pi (--mode rpc), Antigravity (agy acp), Codex, Claude'],
                    ['agentModels', 'Agent Models', 'Model catalogs & sub-agent role defaults'],
                    ['agentPermissions', 'Agent Permissions', 'Fail-closed per-provider security matrix'],
                    ['agentWorkflows', 'Agent Workflows', 'Built-in & custom workflow prompts'],
                    ['agentDecisions', 'Agent Decisions', 'Model Router & Auto Effort routing'],
                    ['contextBuilder', 'Context Builder', 'Automated file discovery & token budgets'],
                  ] as const
                ).map(([tabId, label, desc]) => (
                  <button
                    key={tabId}
                    type="button"
                    className="rp-set-quick-card"
                    onClick={() => setSelectedTab(tabId)}
                  >
                    <strong>{label}</strong>
                    <span className="rp-muted-note">{desc}</span>
                  </button>
                ))}
              </div>
            </div>

            <div className="rp-set-card">
              <h4>Cross-Session Overseer Links</h4>
              <p className="rp-muted-note">
                Attach an overseer session to monitor a target agent session for approvals or
                completion.
              </p>
              <div className="rp-set-inline-form">
                <select
                  className="rp-select rp-select-xs"
                  value={overseerId}
                  onChange={(e) => setOverseerId(e.target.value)}
                >
                  <option value="">Select overseer session…</option>
                  {agentSessions.map((s) => (
                    <option key={s.id} value={s.id}>
                      {s.title}
                    </option>
                  ))}
                </select>
                <select
                  className="rp-select rp-select-xs"
                  value={targetId}
                  onChange={(e) => setTargetId(e.target.value)}
                >
                  <option value="">Select target session…</option>
                  {agentSessions.map((s) => (
                    <option key={s.id} value={s.id}>
                      {s.title}
                    </option>
                  ))}
                </select>
                <button
                  type="button"
                  className="rp-btn rp-btn-primary rp-btn-sm"
                  disabled={!overseerId || !targetId || overseerId === targetId}
                  onClick={() => void createOverseerLink(overseerId, targetId)}
                >
                  Create Link
                </button>
              </div>
              {overseerLinks.length === 0 ? (
                <div className="rp-muted-note">No active cross-session overseer links.</div>
              ) : (
                <div className="rp-set-list">
                  {overseerLinks.map((link) => (
                    <div key={link.id} className="rp-set-list-row">
                      <span className="rp-mono">
                        {link.overseerSessionId} → {link.targetSessionId} ({link.active ? 'active' : 'revoked'})
                      </span>
                      {link.active && (
                        <button
                          type="button"
                          className="rp-btn rp-btn-ghost rp-btn-xs"
                          onClick={() => void revokeOverseerLink(link.id)}
                        >
                          Revoke
                        </button>
                      )}
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        );
      }

      case 'cliProviders':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card-head">
              <p className="rp-muted-note">
                Executable detection uses trusted path resolution (`CommandPathResolver` +
                `ExecutableFileIdentity`). World-writable binaries are rejected automatically.
              </p>
              <button
                type="button"
                className="rp-btn rp-btn-subtle rp-btn-sm"
                onClick={() => void connect()}
              >
                <RefreshIcon size={12} />
                <span>Probe All</span>
              </button>
            </div>
            {providers.map((prov) => {
              const meta = CLI_PROVIDER_LAUNCH_META[prov.id];
              return (
                <div key={prov.id} className="rp-set-card">
                  <div className="rp-set-card-head">
                    <div className="rp-set-prov-title">
                      <span
                        className={`rp-status-dot ${prov.available ? 'tone-green' : 'tone-gray'}`}
                      />
                      <strong>{prov.displayName}</strong>
                      <span className="rp-kind-chip">
                        {meta?.transportLabel ?? prov.kind.toUpperCase()}
                      </span>
                    </div>
                    <span className={`rp-set-badge ${prov.available ? 'is-ok' : 'is-muted'}`}>
                      {prov.available ? 'Detected' : 'Not Detected'}
                    </span>
                  </div>
                  <div className="rp-set-kv-line">
                    <span className="rp-kv-label">Launch</span>
                    <code className="rp-mono">{meta?.command ?? prov.id}</code>
                  </div>
                  <p className="rp-muted-note">{meta?.docsHint ?? prov.statusDetail}</p>
                  <div className="rp-set-inline-form">
                    <input
                      type="text"
                      className="rp-input rp-input-sm rp-mono"
                      placeholder={`Custom binary path for ${prov.shortBadge} (optional)`}
                      value={cliPathOverrides[prov.id] ?? ''}
                      onChange={(e) =>
                        setCliPathOverrides((prev) => ({ ...prev, [prov.id]: e.target.value }))
                      }
                    />
                    <button
                      type="button"
                      className="rp-btn rp-btn-subtle rp-btn-sm"
                      onClick={() => void connect()}
                    >
                      Test Probe
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        );

      case 'agentModels':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Default Agent Provider &amp; Model</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Active Provider</strong>
                  <p className="rp-muted-note">Used when creating new Agent Mode sessions.</p>
                </div>
                <select
                  className="rp-select rp-select-xs"
                  value={activeProviderId}
                  onChange={(e) => setActiveProvider(e.target.value)}
                >
                  {providers.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.displayName} ({p.available ? 'Ready' : 'Offline'})
                    </option>
                  ))}
                </select>
              </div>
              <div className="rp-set-row">
                <div>
                  <strong>Active Model</strong>
                  <p className="rp-muted-note">Default model identifier for {activeProviderId}.</p>
                </div>
                <select
                  className="rp-select rp-select-xs"
                  value={activeModelId}
                  onChange={(e) => setActiveProvider(activeProviderId, e.target.value)}
                >
                  {(providers.find((p) => p.id === activeProviderId)?.models ?? []).map((m) => (
                    <option key={m.id} value={m.id}>
                      {m.displayName}
                    </option>
                  ))}
                </select>
              </div>
            </div>

            <div className="rp-set-card">
              <h4>Provider Model Catalogs</h4>
              <div className="rp-set-list">
                {providers.map((prov) => (
                  <div key={prov.id} className="rp-set-catalog-group">
                    <div className="rp-set-catalog-head">
                      <strong>{prov.displayName}</strong>
                      <span className="rp-pill-badge">{prov.models.length}</span>
                    </div>
                    <div className="rp-set-chip-wrap">
                      {prov.models.map((m) => (
                        <button
                          key={m.id}
                          type="button"
                          className={`rp-set-model-chip ${
                            activeProviderId === prov.id && activeModelId === m.id
                              ? 'is-selected'
                              : ''
                          }`}
                          onClick={() => setActiveProvider(prov.id, m.id)}
                        >
                          <span>{m.displayName}</span>
                          {m.thoughtLevel && <span className="rp-kind-chip">{m.thoughtLevel}</span>}
                        </button>
                      ))}
                    </div>
                  </div>
                ))}
              </div>
            </div>
          </div>
        );

      case 'agentPermissions':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <div className="rp-set-card-head">
                <div>
                  <h4>Fail-Closed Provider Security Matrix</h4>
                  <p className="rp-muted-note">
                    Pi defaults to <strong>MCP Only</strong> and Antigravity defaults to{' '}
                    <strong>Auto Edit</strong>. Revoking Antigravity Yolo terminates active runs
                    immediately.
                  </p>
                </div>
                <button
                  type="button"
                  className="rp-btn rp-btn-subtle rp-btn-sm"
                  onClick={() => resetAllPermissions()}
                >
                  Reset Fail-Closed Defaults
                </button>
              </div>

              <div className="rp-set-perm-matrix">
                {providers.map((prov) => {
                  const currentLevel = providerPermissions[prov.id] ?? prov.defaultPermission;
                  const currentOpt = prov.permissionOptions.find((o) => o.id === currentLevel);
                  return (
                    <div key={prov.id} className="rp-set-perm-row">
                      <div className="rp-set-perm-info">
                        <div className="rp-set-prov-title">
                          <strong>{prov.displayName}</strong>
                          {currentOpt?.elevated && (
                            <span className="rp-set-badge is-warn">Elevated</span>
                          )}
                        </div>
                        <span className="rp-muted-note">
                          {currentOpt?.description ?? prov.statusDetail}
                        </span>
                      </div>
                      <select
                        className="rp-select rp-select-xs"
                        aria-label={`${prov.displayName} permission level`}
                        value={currentLevel}
                        onChange={(e) => setProviderPermission(prov.id, e.target.value)}
                      >
                        {prov.permissionOptions.map((opt) => (
                          <option key={opt.id} value={opt.id}>
                            {opt.label}
                            {opt.elevated ? ' (Elevated)' : ''}
                          </option>
                        ))}
                      </select>
                    </div>
                  );
                })}
              </div>
            </div>

            <div className="rp-set-card">
              <div className="rp-set-row">
                <div>
                  <h4>Sub-agent Permission Policy</h4>
                  <p className="rp-muted-note">
                    Restricts spawned sub-agents so delegated workers never escalate beyond parent
                    safety bounds.
                  </p>
                </div>
                <select
                  className="rp-select rp-select-xs"
                  aria-label="Sub-agent permission policy"
                  value={subagentPermissionPolicy}
                  onChange={(e) =>
                    setSubagentPermissionPolicy(e.target.value as SubagentPermissionPolicy)
                  }
                >
                  <option value="mcpOnly">Force MCP Only (Safest)</option>
                  <option value="readOnly">Force Read Only</option>
                  <option value="inherit">Inherit Parent Permission</option>
                </select>
              </div>
            </div>
          </div>
        );

      case 'agentWorkflows':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Featured &amp; Built-in Workflows</h4>
              <p className="rp-muted-note">
                Select a default workflow prompt or toggle workflows from the composer status pill.
              </p>
              <div className="rp-set-list">
                {WORKFLOW_PRESETS.map((wf) => {
                  const isActive = selectedWorkflowId === wf.id;
                  return (
                    <div key={wf.id} className="rp-set-list-row">
                      <div>
                        <div className="rp-set-prov-title">
                          <strong>{wf.name}</strong>
                          <span className="rp-kind-chip">{wf.badge}</span>
                        </div>
                        <p className="rp-muted-note">{wf.description}</p>
                      </div>
                      <button
                        type="button"
                        className={`rp-btn rp-btn-sm ${isActive ? 'rp-btn-primary' : 'rp-btn-subtle'}`}
                        onClick={() => setSelectedWorkflowId(isActive ? null : wf.id)}
                      >
                        {isActive ? 'Active' : 'Activate'}
                      </button>
                    </div>
                  );
                })}
              </div>
            </div>
          </div>
        );

      case 'agentDecisions':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Automated Model &amp; Effort Decisions</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Model Router</strong>
                  <p className="rp-muted-note">
                    Automatically routes each task to the best available provider and model based on
                    complexity.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={modelRouterEnabled}
                    onChange={() => toggleModelRouter()}
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
              <div className="rp-set-row">
                <div>
                  <strong>Auto Effort</strong>
                  <p className="rp-muted-note">
                    Dynamically tunes Pi thinking level, Antigravity thought level, and Codex/Claude
                    reasoning effort.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={autoEffortEnabled}
                    onChange={() => toggleAutoEffort()}
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
            </div>
          </div>
        );

      case 'contextBuilder':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Context Builder Discovery Defaults</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Discovery Provider</strong>
                  <p className="rp-muted-note">
                    Supports Pi headless, Antigravity isolated profile, Codex, Claude, and HTTP
                    providers.
                  </p>
                </div>
                <select
                  className="rp-select rp-select-xs"
                  value={builder.providerId}
                  onChange={(e) => setBuilderProvider(e.target.value)}
                >
                  {providers.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.displayName}
                    </option>
                  ))}
                </select>
              </div>
              <div className="rp-set-row">
                <div>
                  <strong>Auto Follow-up Analysis</strong>
                  <p className="rp-muted-note">
                    Automatically draft an architectural plan after workspace file discovery
                    completes.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={builder.autoFollowUp}
                    onChange={(e) => setBuilderAutoFollowUp(e.target.checked)}
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
            </div>
          </div>
        );

      /* ================================================================
       * SECTION 2: GENERAL (7 tabs)
       * ================================================================ */
      case 'appearance':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Theme</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Appearance Mode</strong>
                  <p className="rp-muted-note">
                    Uses exact native macOS BubbleColors RGB tokens in Light and Dark modes.
                  </p>
                </div>
                <div className="rp-segmented-control" role="group" aria-label="Appearance Mode">
                  {(['system', 'light', 'dark'] as AppearanceMode[]).map((mode) => (
                    <button
                      key={mode}
                      type="button"
                      className={`rp-segmented-btn ${appearanceMode === mode ? 'is-active' : ''}`}
                      onClick={() => setAppearanceMode(mode)}
                    >
                      {mode[0].toUpperCase() + mode.slice(1)}
                    </button>
                  ))}
                </div>
              </div>
            </div>

            <div className="rp-set-card">
              <h4>Typography &amp; Font Scale</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Font Scale Preset</strong>
                  <p className="rp-muted-note">
                    Scales UI chrome, sidebar bounds, monospace code blocks, and row heights
                    proportionally.
                  </p>
                </div>
                <div className="rp-segmented-control" role="group" aria-label="Font Scale Preset">
                  {(Object.keys(FONT_SCALE_PRESETS) as FontScalePreset[]).map((presetId) => {
                    const preset = FONT_SCALE_PRESETS[presetId];
                    return (
                      <button
                        key={presetId}
                        type="button"
                        className={`rp-segmented-btn ${fontScale === presetId ? 'is-active' : ''}`}
                        onClick={() => setFontScale(presetId)}
                      >
                        {preset.basePx}px
                      </button>
                    );
                  })}
                </div>
              </div>
              <div className="rp-set-type-preview">
                <span>
                  UI Rounded ({FONT_SCALE_PRESETS[fontScale].label}) — The quick brown fox jumps
                  over the lazy dog.
                </span>
                <code className="rp-mono">
                  const scaleFactor = {FONT_SCALE_PRESETS[fontScale].scaleFactor.toFixed(3)};
                </code>
              </div>
            </div>

            <div className="rp-set-card">
              <h4>Window Chrome (Linux / Windows)</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Use native OS titlebar</strong>
                  <p className="rp-muted-note">
                    Opt-in native window decorations for Linux tiling window managers or Windows
                    classic titlebars (macOS always uses unified overlay chrome).
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={useNativeTitlebar}
                    onChange={(e) => setUseNativeTitlebar(e.target.checked)}
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
            </div>
          </div>
        );

      case 'notifications':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Desktop Notification Triggers</h4>
              {(
                [
                  ['approvalPrompt', 'Tool & Permission Approvals', 'Alert when Pi or Antigravity pauses for interactive approval'],
                  ['clarifyingQuestion', 'Clarifying Questions', 'Alert when Agent Mode or Context Builder invokes ask_user'],
                  ['turnCompleted', 'Turn Completed', 'Notify when a background agent session finishes a run'],
                  ['soundEnabled', 'Play Notification Sound', 'Play a subtle system chime alongside visual alerts'],
                ] as const
              ).map(([key, label, desc]) => (
                <div key={key} className="rp-set-row">
                  <div>
                    <strong>{label}</strong>
                    <p className="rp-muted-note">{desc}</p>
                  </div>
                  <label className="rp-switch">
                    <input
                      type="checkbox"
                      checked={notificationsCfg[key]}
                      onChange={(e) =>
                        setNotificationsCfg((prev) => ({ ...prev, [key]: e.target.checked }))
                      }
                    />
                    <span className="rp-switch-track" />
                  </label>
                </div>
              ))}
            </div>
          </div>
        );

      case 'updates':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Resident Daemon &amp; Build Provenance</h4>
              <div className="rp-set-kv-grid">
                <div className="rp-set-kv-cell">
                  <span className="rp-kv-label">Daemon Version</span>
                  <span className="rp-kv-value rp-mono">
                    {hello ? `v${hello.daemonBuildVersion}` : 'Offline'}
                  </span>
                </div>
                <div className="rp-set-kv-cell">
                  <span className="rp-kv-label">Protocol</span>
                  <span className="rp-kv-value rp-mono">
                    {hello ? `v${hello.protocolVersion}` : '—'}
                  </span>
                </div>
                <div className="rp-set-kv-cell">
                  <span className="rp-kv-label">Platform</span>
                  <span className="rp-kv-value rp-mono">{hello?.platform ?? 'local'}</span>
                </div>
                <div className="rp-set-kv-cell">
                  <span className="rp-kv-label">Active Runs</span>
                  <span className="rp-kv-value rp-mono">{hello?.activeRunCount ?? 0}</span>
                </div>
              </div>
              <p className="rp-muted-note">
                Upgrade policy: <strong>Defer while active runs &gt; 0</strong>. Daemon restarts
                flush SQLite WAL via `checkpointWAL(truncate: true)` before swapping binaries.
              </p>
            </div>
          </div>
        );

      case 'keyboardShortcuts':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <div className="rp-set-card-head">
                <div>
                  <h4>Cross-OS Keyboard Shortcuts (§5.7 D)</h4>
                  <p className="rp-muted-note">
                    Mod resolves to ⌘ on macOS and Ctrl on Linux/Windows; Alt resolves to ⌥ / Alt.
                  </p>
                </div>
                <div className="rp-segmented-control" role="group" aria-label="Shortcut OS view">
                  <button
                    type="button"
                    className={`rp-segmented-btn ${shortcutPlatformPreview === 'mac' ? 'is-active' : ''}`}
                    onClick={() => setShortcutPlatformPreview('mac')}
                  >
                    macOS
                  </button>
                  <button
                    type="button"
                    className={`rp-segmented-btn ${shortcutPlatformPreview === 'other' ? 'is-active' : ''}`}
                    onClick={() => setShortcutPlatformPreview('other')}
                  >
                    Linux / Win
                  </button>
                </div>
              </div>

              <div className="rp-set-table-wrap">
                <table className="rp-set-table">
                  <thead>
                    <tr>
                      <th>Action</th>
                      <th>Binding</th>
                      <th>Scope</th>
                    </tr>
                  </thead>
                  <tbody>
                    {FULL_SHORTCUT_REFERENCE_ROWS.map((row) => (
                      <tr key={row.action}>
                        <td>{row.action}</td>
                        <td>
                          <kbd className="rp-kbd">
                            {shortcutPlatformPreview === 'mac' ? row.macBinding : row.nonMacBinding}
                          </kbd>
                        </td>
                        <td className="rp-muted">{row.scope}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          </div>
        );

      case 'advanced':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Daemon &amp; Safety Preferences</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Background Daemon Mode</strong>
                  <p className="rp-muted-note">
                    Keep local `repoprompt-mcp` daemon running in the background after closing the
                    desktop window.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={settings.backgroundDaemonMode}
                    onChange={(e) =>
                      void updateSettings({ backgroundDaemonMode: e.target.checked })
                    }
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
              <div className="rp-set-row">
                <div>
                  <strong>Auto-approve Safe Read-only Inspection</strong>
                  <p className="rp-muted-note">
                    Automatically allow non-mutating workspace file reads, searches, and codemap
                    queries.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={settings.autoApproveSafeReads}
                    onChange={(e) =>
                      void updateSettings({ autoApproveSafeReads: e.target.checked })
                    }
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
            </div>
          </div>
        );

      case 'telemetry':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Privacy &amp; Diagnostics</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Local Performance Diagnostics</strong>
                  <p className="rp-muted-note">
                    Capture local frame-timing and IPC latency counters (never leaves your machine).
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={telemetryCfg.localPerfDiagnostics}
                    onChange={(e) =>
                      setTelemetryCfg((p) => ({ ...p, localPerfDiagnostics: e.target.checked }))
                    }
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
              <div className="rp-set-row">
                <div>
                  <strong>Crash Reports</strong>
                  <p className="rp-muted-note">
                    Disabled by default. Opt in only if you wish to share anonymized crash traces.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={telemetryCfg.crashReports}
                    onChange={(e) =>
                      setTelemetryCfg((p) => ({ ...p, crashReports: e.target.checked }))
                    }
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
            </div>
          </div>
        );

      case 'remote':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Remote Observation Gateway</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Enable Local Network Remote Control</strong>
                  <p className="rp-muted-note">
                    Pair mobile or secondary devices over TLS on your local network.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={remoteCfg.enabled}
                    onChange={(e) => setRemoteCfg((p) => ({ ...p, enabled: e.target.checked }))}
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
              <div className="rp-set-row">
                <div>
                  <strong>Read-only Observation Mode</strong>
                  <p className="rp-muted-note">
                    Prevent remote clients from approving mutating shell or file-edit tool calls.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={remoteCfg.readOnlyObserve}
                    onChange={(e) =>
                      setRemoteCfg((p) => ({ ...p, readOnlyObserve: e.target.checked }))
                    }
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
            </div>
          </div>
        );

      /* ================================================================
       * SECTION 3: MCP SERVER (4 tabs)
       * ================================================================ */
      case 'mcpServer':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <div className="rp-set-row">
                <div>
                  <h4>MCP Server Listener</h4>
                  <p className="rp-muted-note">
                    Expose workspace context, codemaps, edits, and Agent Mode orchestration over
                    MCP.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={connected && mcpState.running}
                    disabled={!connected}
                    onChange={(e) => setMcpRunning(e.target.checked)}
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>

              <div className="rp-set-kv-line">
                <span className="rp-kv-label">Endpoint</span>
                <code className="rp-mono">{mcpState.endpoint ?? 'local IPC'}</code>
                <button
                  type="button"
                  className="rp-btn rp-btn-ghost rp-btn-xs"
                  onClick={() => void handleCopyEndpoint()}
                >
                  {copiedEndpoint ? <CheckIcon size={11} /> : <CopyIcon size={11} />}
                  <span>{copiedEndpoint ? 'Copied' : 'Copy'}</span>
                </button>
              </div>

              <div>
                <button
                  type="button"
                  className="rp-btn rp-btn-subtle rp-btn-sm"
                  onClick={() => openModal('mcpStatus')}
                >
                  <ServerRackIcon size={12} />
                  <span>Open 500×500 MCP Dashboard…</span>
                </button>
              </div>
            </div>
          </div>
        );

      case 'mcpTools':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Exposed MCP Tool Surface</h4>
              <p className="rp-muted-note">
                Control which MCP tools are advertised to connected clients and headless agents.
              </p>
              <div className="rp-set-list">
                {DEFAULT_MCP_TOOLS.map((tool) => (
                  <div key={tool.id} className="rp-set-list-row">
                    <div>
                      <div className="rp-set-prov-title">
                        <code className="rp-mono">{tool.id}</code>
                        <span className="rp-kind-chip">{tool.group}</span>
                      </div>
                      <span className="rp-muted-note">{tool.description}</span>
                    </div>
                    <label className="rp-switch">
                      <input
                        type="checkbox"
                        checked={mcpToolEnabled[tool.id] ?? true}
                        onChange={(e) =>
                          setMcpToolEnabled((prev) => ({ ...prev, [tool.id]: e.target.checked }))
                        }
                      />
                      <span className="rp-switch-track" />
                    </label>
                  </div>
                ))}
              </div>
            </div>
          </div>
        );

      case 'workspaceApprovals':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Workspace-Mutating MCP Operations</h4>
              <p className="rp-muted-note">
                Require explicit confirmation when external MCP clients mutate workspaces or roots.
              </p>
              {(
                [
                  ['createWorkspace', 'Create Workspace'],
                  ['deleteWorkspace', 'Delete Workspace'],
                  ['addFolder', 'Add Root Folder'],
                  ['removeFolder', 'Remove Root Folder'],
                ] as const
              ).map(([key, label]) => (
                <div key={key} className="rp-set-row">
                  <strong>{label}</strong>
                  <select
                    className="rp-select rp-select-xs"
                    value={workspaceApprovals[key]}
                    onChange={(e) =>
                      setWorkspaceApprovals((prev) => ({ ...prev, [key]: e.target.value }))
                    }
                  >
                    <option value="ask">Ask Every Time</option>
                    <option value="trusted">Allow Trusted Clients</option>
                    <option value="deny">Deny External Clients</option>
                  </select>
                </div>
              ))}
            </div>
          </div>
        );

      case 'modelPresets':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>MCP &amp; Oracle Model Presets</h4>
              <p className="rp-muted-note">
                Named model profiles exposed to MCP `chats` and Oracle lane pickers.
              </p>
              <div className="rp-set-list">
                {[
                  { name: 'Architect · Opus', provider: 'Anthropic', model: 'claude-opus-4-6' },
                  { name: 'Fast Review · Sonnet', provider: 'Anthropic', model: 'claude-sonnet-4-6' },
                  { name: 'Long Context · Gemini', provider: 'Google Gemini', model: 'gemini-2.5-pro' },
                  { name: 'Local Private · Qwen', provider: 'Ollama', model: 'qwen3-coder:32b' },
                ].map((preset) => (
                  <div key={preset.name} className="rp-set-list-row">
                    <div>
                      <strong>{preset.name}</strong>
                      <div className="rp-muted-note">
                        {preset.provider} · <code className="rp-mono">{preset.model}</code>
                      </div>
                    </div>
                    <span className="rp-set-badge is-ok">Preset</span>
                  </div>
                ))}
              </div>
            </div>
          </div>
        );

      /* ================================================================
       * SECTION 4: MODELS & PROVIDERS (4 tabs)
       * ================================================================ */
      case 'apiProviders':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>HTTP API Providers (All 12 Providers)</h4>
              <p className="rp-muted-note">
                Credentials are stored via the resident daemon secure keyring / session credential
                store and power Oracle and HTTP Context Builder lanes.
              </p>

              <div className="rp-set-list">
                {ORACLE_HTTP_PROVIDERS.map((prov) => {
                  const liveCred = credentialMap.get(prov.credentialId.toLowerCase());
                  const configured = liveCred?.configured ?? false;
                  const sourceLabel = liveCred?.source;
                  const draftVal = credDrafts[prov.credentialId] ?? '';

                  return (
                    <div key={prov.id} className="rp-set-cred-row">
                      <div className="rp-set-cred-meta">
                        <div className="rp-set-prov-title">
                          <strong>{prov.displayName}</strong>
                          <span
                            className={`rp-set-badge ${
                              configured || !prov.requiresApiKey ? 'is-ok' : 'is-muted'
                            }`}
                          >
                            {configured
                              ? `Configured${sourceLabel ? ` (${sourceLabel})` : ''}`
                              : prov.requiresApiKey
                                ? 'Not configured'
                                : 'Local / Optional'}
                          </span>
                        </div>
                        <span className="rp-muted-note rp-mono">{prov.defaultEndpoint}</span>
                      </div>

                      <div className="rp-set-cred-controls">
                        <input
                          type="password"
                          className="rp-input rp-input-sm"
                          placeholder={
                            prov.requiresApiKey ? `Paste ${prov.shortBadge} API key…` : 'Optional token…'
                          }
                          value={draftVal}
                          onChange={(e) =>
                            setCredDrafts((prev) => ({
                              ...prev,
                              [prov.credentialId]: e.target.value,
                            }))
                          }
                        />
                        <button
                          type="button"
                          className="rp-btn rp-btn-primary rp-btn-sm"
                          disabled={!draftVal.trim()}
                          onClick={() => void handleSaveCredential(prov.credentialId)}
                        >
                          Save
                        </button>
                        {configured && (
                          <button
                            type="button"
                            className="rp-btn rp-btn-ghost rp-btn-sm"
                            onClick={() => void deleteCredential(prov.credentialId)}
                          >
                            Clear
                          </button>
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>
          </div>
        );

      case 'openRouter': {
        const orCred = credentialMap.get('openrouter');
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <div className="rp-set-card-head">
                <div>
                  <h4>OpenRouter Marketplace</h4>
                  <p className="rp-muted-note">
                    Access Anthropic, Gemini, DeepSeek, Qwen, Llama, and Mistral models through a
                    single OpenRouter API key.
                  </p>
                </div>
                <span className={`rp-set-badge ${orCred?.configured ? 'is-ok' : 'is-muted'}`}>
                  {orCred?.configured ? 'Key Configured' : 'Key Missing'}
                </span>
              </div>
              <div className="rp-set-inline-form">
                <input
                  type="password"
                  className="rp-input rp-input-sm"
                  placeholder="sk-or-v1-…"
                  value={credDrafts.openrouter ?? ''}
                  onChange={(e) =>
                    setCredDrafts((prev) => ({ ...prev, openrouter: e.target.value }))
                  }
                />
                <button
                  type="button"
                  className="rp-btn rp-btn-primary rp-btn-sm"
                  disabled={!(credDrafts.openrouter ?? '').trim()}
                  onClick={() => void handleSaveCredential('openrouter')}
                >
                  Save OpenRouter Key
                </button>
              </div>
            </div>
          </div>
        );
      }

      case 'customApi':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Custom OpenAI-Compatible Endpoint</h4>
              <div className="rp-set-field">
                <label className="rp-kv-label">Display Name</label>
                <input
                  type="text"
                  className="rp-input rp-input-sm"
                  value={customApiCfg.name}
                  onChange={(e) => setCustomApiCfg((p) => ({ ...p, name: e.target.value }))}
                />
              </div>
              <div className="rp-set-field">
                <label className="rp-kv-label">Base URL</label>
                <input
                  type="text"
                  className="rp-input rp-input-sm rp-mono"
                  value={customApiCfg.baseUrl}
                  onChange={(e) => setCustomApiCfg((p) => ({ ...p, baseUrl: e.target.value }))}
                />
              </div>
              <div className="rp-set-field">
                <label className="rp-kv-label">Default Model ID</label>
                <input
                  type="text"
                  className="rp-input rp-input-sm rp-mono"
                  value={customApiCfg.defaultModel}
                  onChange={(e) => setCustomApiCfg((p) => ({ ...p, defaultModel: e.target.value }))}
                />
              </div>
            </div>
          </div>
        );

      case 'modelConfig':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Model Parameter Overrides</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Default Temperature</strong>
                  <p className="rp-muted-note">Lower values favor deterministic code edits.</p>
                </div>
                <input
                  type="number"
                  min={0}
                  max={2}
                  step={0.1}
                  className="rp-input rp-input-sm rp-set-num-input"
                  value={modelConfigCfg.temperature}
                  onChange={(e) =>
                    setModelConfigCfg((p) => ({ ...p, temperature: e.target.value }))
                  }
                />
              </div>
              <div className="rp-set-row">
                <div>
                  <strong>Max Output Tokens</strong>
                  <p className="rp-muted-note">Upper bound for Oracle HTTP completions.</p>
                </div>
                <input
                  type="number"
                  min={512}
                  max={65536}
                  step={512}
                  className="rp-input rp-input-sm rp-set-num-input"
                  value={modelConfigCfg.maxOutputTokens}
                  onChange={(e) =>
                    setModelConfigCfg((p) => ({ ...p, maxOutputTokens: e.target.value }))
                  }
                />
              </div>
            </div>
          </div>
        );

      /* ================================================================
       * SECTION 5: WORKSPACES (2 tabs)
       * ================================================================ */
      case 'manageWorkspaces':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Active Workspace Color Sticker</h4>
              <p className="rp-muted-note">
                {workspace
                  ? `Choose a WorkspaceColor swatch for "${workspace.name}" (14 native palette swatches).`
                  : 'Open a workspace to assign its WorkspaceColor sticker.'}
              </p>
              <div className="rp-set-swatch-grid">
                <button
                  type="button"
                  className={`rp-set-swatch-btn ${workspaceColorId === null ? 'is-selected' : ''}`}
                  onClick={() => setWorkspaceColor(null)}
                  title="Default (No Color)"
                >
                  <span className="rp-set-swatch-dot is-none" />
                  <span>None</span>
                </button>
                {WORKSPACE_COLORS.map((swatch) => (
                  <button
                    key={swatch.id}
                    type="button"
                    className={`rp-set-swatch-btn ${
                      workspaceColorId === swatch.id ? 'is-selected' : ''
                    }`}
                    onClick={() => setWorkspaceColor(swatch.id)}
                    title={swatch.label}
                  >
                    <span
                      className="rp-set-swatch-dot"
                      style={{ backgroundColor: `var(--rp-ws-color-${swatch.id})` }}
                    />
                    <span>{swatch.label}</span>
                  </button>
                ))}
              </div>
            </div>

            <div className="rp-set-card">
              <h4>Recent Workspaces</h4>
              {recentWorkspaces.length === 0 ? (
                <div className="rp-muted-note">No recent workspaces recorded yet.</div>
              ) : (
                <div className="rp-set-list">
                  {recentWorkspaces.map((ws) => (
                    <div key={ws.id} className="rp-set-list-row">
                      <div className="rp-set-ws-info">
                        <span
                          className="rp-set-swatch-dot"
                          style={{
                            backgroundColor: ws.colorId
                              ? `var(--rp-ws-color-${ws.colorId})`
                              : 'var(--rp-neutral-gray)',
                          }}
                        />
                        <div>
                          <strong>{ws.name}</strong>
                          <div className="rp-muted-note rp-mono">{ws.rootPaths[0] ?? ws.id}</div>
                        </div>
                      </div>
                      <div className="rp-set-row-actions">
                        <button
                          type="button"
                          className="rp-btn rp-btn-subtle rp-btn-xs"
                          onClick={() => {
                            void openWorkspace(ws.rootPaths[0] ?? ws.id);
                            closeModal();
                          }}
                        >
                          Open
                        </button>
                        <button
                          type="button"
                          className="rp-icon-btn rp-icon-btn-sm"
                          onClick={() => removeRecentWorkspace(ws.id)}
                          title="Remove from recent workspaces"
                          aria-label={`Remove ${ws.name}`}
                        >
                          <TrashIcon size={12} />
                        </button>
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        );

      case 'managePresets':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Workspace Presets</h4>
              <p className="rp-muted-note">
                Save reusable multi-root workspace configurations, default ignore rules, and
                preferred Agent Mode providers.
              </p>
              <div className="rp-set-list">
                <div className="rp-set-list-row">
                  <div>
                    <strong>Default Multi-Root Template</strong>
                    <div className="rp-muted-note">
                      Respects `.gitignore`, auto-builds CodeMaps, fail-closed provider permissions.
                    </div>
                  </div>
                  <span className="rp-set-badge is-ok">Default</span>
                </div>
              </div>
            </div>
          </div>
        );

      /* ================================================================
       * SECTION 6: PROMPTING (3 tabs)
       * ================================================================ */
      case 'chatSettings':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Oracle &amp; Built-in Chat Presentation</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Stream Rich GFM Markdown</strong>
                  <p className="rp-muted-note">
                    Render tables, task lists, inline file tags, and Mermaid diagrams in chat
                    bubbles.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={modelConfigCfg.streamMarkdown}
                    onChange={(e) =>
                      setModelConfigCfg((p) => ({ ...p, streamMarkdown: e.target.checked }))
                    }
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
              <div className="rp-set-row">
                <div>
                  <strong>Show Copy Buttons on Code Blocks</strong>
                  <p className="rp-muted-note">
                    Display quick-copy actions in every fenced code block header.
                  </p>
                </div>
                <label className="rp-switch">
                  <input
                    type="checkbox"
                    checked={modelConfigCfg.showCodeCopyButtons}
                    onChange={(e) =>
                      setModelConfigCfg((p) => ({ ...p, showCodeCopyButtons: e.target.checked }))
                    }
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>
            </div>
          </div>
        );

      case 'workflowPresets': {
        const copyPresets = getAllPresets();
        const chatPresets = [
          { id: 'oracle-chat', label: 'Oracle Chat', description: 'Interactive Q&A with selected workspace files' },
          { id: 'oracle-plan', label: 'Oracle Plan', description: 'Step-by-step architecture & plan handoff' },
          { id: 'oracle-review', label: 'Oracle Review', description: 'Critical regression & security audit' },
        ];
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <div className="rp-set-card-head">
                <div>
                  <h4>Unified Copy &amp; Chat Workflow Presets</h4>
                  <p className="rp-muted-note">
                    Consolidates Copy Presets and Chat Presets into one workspace-aware surface.
                  </p>
                </div>
                <div className="rp-segmented-control" role="group" aria-label="Preset scope">
                  {(['all', 'copy', 'chat'] as const).map((sc) => (
                    <button
                      key={sc}
                      type="button"
                      className={`rp-segmented-btn ${workflowScope === sc ? 'is-active' : ''}`}
                      onClick={() => setWorkflowScope(sc)}
                    >
                      {sc[0].toUpperCase() + sc.slice(1)}
                    </button>
                  ))}
                </div>
              </div>

              {(workflowScope === 'all' || workflowScope === 'copy') && (
                <div className="rp-set-list">
                  <div className="rp-set-subcaption">Copy Presets</div>
                  {copyPresets.map((preset) => {
                    const isActive = preset.id === activePresetId;
                    return (
                      <div key={preset.id} className="rp-set-list-row">
                        <div>
                          <div className="rp-set-prov-title">
                            <strong>{preset.label}</strong>
                            <span className="rp-kind-chip">{preset.exportFormat.toUpperCase()}</span>
                          </div>
                          <span className="rp-muted-note">{preset.description}</span>
                        </div>
                        <button
                          type="button"
                          className={`rp-btn rp-btn-sm ${isActive ? 'rp-btn-primary' : 'rp-btn-subtle'}`}
                          onClick={() => selectCopyPreset(preset.id)}
                        >
                          {isActive ? 'Selected' : 'Use'}
                        </button>
                      </div>
                    );
                  })}
                </div>
              )}

              {(workflowScope === 'all' || workflowScope === 'chat') && (
                <div className="rp-set-list">
                  <div className="rp-set-subcaption">Chat / Oracle Presets</div>
                  {chatPresets.map((preset) => (
                    <div key={preset.id} className="rp-set-list-row">
                      <div>
                        <strong>{preset.label}</strong>
                        <div className="rp-muted-note">{preset.description}</div>
                      </div>
                      <span className="rp-set-badge is-ok">Built-in</span>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        );
      }

      case 'copyPromptOrder':
        return (
          <div className="rp-set-stack">
            <div className="rp-set-card">
              <h4>Default Export Format</h4>
              <div className="rp-set-row">
                <div>
                  <strong>Prompt Export Format</strong>
                  <p className="rp-muted-note">
                    Synced live with resident daemon settings (`defaultExportFormat`).
                  </p>
                </div>
                <div className="rp-segmented-control" role="group" aria-label="Default export format">
                  {(['xml', 'markdown'] as const).map((fmt) => (
                    <button
                      key={fmt}
                      type="button"
                      className={`rp-segmented-btn ${
                        settings.defaultExportFormat === fmt ? 'is-active' : ''
                      }`}
                      onClick={() => void updateSettings({ defaultExportFormat: fmt })}
                    >
                      {fmt === 'xml' ? 'XML' : 'Markdown'}
                    </button>
                  ))}
                </div>
              </div>
            </div>

            <div className="rp-set-card">
              <h4>Copy Prompt Section Order</h4>
              <p className="rp-muted-note">
                Arrange the sequence of sections emitted when copying prompts from Context Composer.
              </p>
              <div className="rp-set-list">
                {promptOrder.map((item, idx) => (
                  <div key={item.id} className="rp-set-list-row">
                    <div className="rp-set-prov-title">
                      <span className="rp-pill-badge">{idx + 1}</span>
                      <strong>{item.label}</strong>
                    </div>
                    <div className="rp-set-row-actions">
                      <button
                        type="button"
                        className="rp-icon-btn rp-icon-btn-sm"
                        disabled={idx === 0}
                        onClick={() => movePromptOrder(idx, -1)}
                        aria-label={`Move ${item.label} up`}
                      >
                        <ChevronUpIcon size={12} />
                      </button>
                      <button
                        type="button"
                        className="rp-icon-btn rp-icon-btn-sm"
                        disabled={idx === promptOrder.length - 1}
                        onClick={() => movePromptOrder(idx, 1)}
                        aria-label={`Move ${item.label} down`}
                      >
                        <ChevronDownIcon size={12} />
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            </div>
          </div>
        );

      default:
        return null;
    }
  };

  const settingsBody = (
    <>
      {/* Left Scaled Sidebar (220px base, search across title + searchTags) */}
      <aside className="rp-set-sidebar" style={{ width: `${sidebarWidthPx}px` }}>
        <div className="rp-set-search-wrap">
          <div className="rp-set-search-pill">
            <SearchIcon size={13} className="rp-muted" />
            <input
              ref={searchInputRef}
              type="text"
              className="rp-set-search-input"
              placeholder="Search Settings"
              aria-label="Search settings"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Escape' && searchQuery) {
                  e.stopPropagation();
                  setSearchQuery('');
                }
              }}
            />
            {searchQuery && (
              <button
                type="button"
                className="rp-tiny-icon-btn"
                onClick={() => setSearchQuery('')}
                aria-label="Clear settings search"
              >
                <XMarkIcon size={11} />
              </button>
            )}
          </div>
        </div>

        <nav className="rp-set-nav" aria-label="Settings categories">
          {searchQuery.trim() ? (
            searchResults.length > 0 ? (
              <div className="rp-set-section">
                <div className="rp-set-section-title">Search Results ({searchResults.length})</div>
                {searchResults.map((tab) => (
                  <button
                    key={tab.id}
                    type="button"
                    className={`rp-set-nav-row ${selectedTab === tab.id ? 'is-active' : ''}`}
                    onClick={() => setSelectedTab(tab.id)}
                  >
                    <SettingsTabIcon icon={tab.icon} size={13} />
                    <span className="rp-truncate">{tab.title}</span>
                  </button>
                ))}
              </div>
            ) : (
              <div className="rp-set-no-results">
                <SearchIcon size={18} className="rp-muted" />
                <strong>No settings found</strong>
                <span className="rp-muted-note">Try different search terms</span>
              </div>
            )
          ) : (
            SETTINGS_SECTIONS.map((section) => (
              <div key={section.id} className="rp-set-section">
                <div className="rp-set-section-title">{section.title}</div>
                {section.tabIds.map((tabId) => {
                  const tab = getSettingsTab(tabId);
                  return (
                    <button
                      key={tab.id}
                      type="button"
                      className={`rp-set-nav-row ${selectedTab === tab.id ? 'is-active' : ''}`}
                      onClick={() => setSelectedTab(tab.id)}
                    >
                      <SettingsTabIcon icon={tab.icon} size={13} />
                      <span className="rp-truncate">{tab.title}</span>
                    </button>
                  );
                })}
              </div>
            ))
          )}
        </nav>
      </aside>

      {/* Right Scrollable Detail Viewport */}
      <section className="rp-set-detail">
        <header className="rp-set-detail-header">
          <div className="rp-set-detail-title">
            <SettingsTabIcon icon={currentTabSpec.icon} size={16} />
            <div>
              <h3>{currentTabSpec.title}</h3>
              <p className="rp-muted-note">{currentTabSpec.description}</p>
            </div>
          </div>
          {!isWindowMode && (
            <button
              type="button"
              className="rp-icon-btn rp-icon-btn-sm"
              onClick={closeModal}
              aria-label="Close Settings"
              title="Close Settings (Esc)"
            >
              <XMarkIcon size={14} />
            </button>
          )}
        </header>

        <div className="rp-set-detail-scroll">{renderDetailContent()}</div>
      </section>
    </>
  );

  if (isWindowMode) {
    return (
      <main className="rp-settings-window is-window-mode" aria-label="Settings">
        {settingsBody}
      </main>
    );
  }

  return (
    <div className="rp-modal-scrim" onClick={closeModal} role="presentation">
      <div
        className="rp-modal-dialog rp-settings-window"
        role="dialog"
        aria-modal="true"
        aria-label="Settings"
        onClick={(e) => e.stopPropagation()}
      >
        {settingsBody}
      </div>
    </div>
  );
}

export function SettingsWindowRoot({ initialTab }: { initialTab?: string }) {
  return (
    <>
      <SettingsModal mode="window" initialTab={initialTab} />
      <MCPStatusModal />
    </>
  );
}
