import { invoke } from '@tauri-apps/api/core';
import { create } from 'zustand';
import type {
  AgentInteractionDecision,
  AgentInteractionRequest,
} from '../components/agent/agentModels';
import { useAgentPaneStore } from '../components/agent/agentPaneStore';
import {
  DaemonAgentSendMessageOptions,
  DaemonAgentSessionDetail,
  DaemonAgentSessionSummary,
  DaemonClient,
  DaemonCredentialStatus,
  DaemonHelloResponse,
  DaemonOverseerLink,
  DaemonPromptExportResponse,
  DaemonProviderDescriptor,
  DaemonSearchMatch,
  DaemonSettingsSnapshot,
  DaemonTreeEntry,
  DaemonVCSStatusResponse,
  DaemonWorkspaceSummary,
} from '../protocol/daemonClient';
import {
  buildDaemonInteractionDecisionPayload,
  daemonDeltaCoalescer,
  fromDaemonPermissionLevel,
  mapCodeMapRootsToState,
  mapDaemonMcpStatusToState,
  mapDaemonWorktreesToOptions,
  normalizeDaemonPermissionsMap,
  toDaemonPermissionLevel,
} from '../protocol/daemonStream';
import { FontScalePreset } from '../theme/layoutSizing';
import { WorkspaceColorId, normalizeWorkspaceColorId } from '../theme/workspaceColors';

export type RootRoute = 'workspaceEntry' | 'main';
export type EntrySubTab = 'landing' | 'onboarding';
export type AppearanceMode = 'system' | 'light' | 'dark';
export type ContextDrawerTab = 'selections' | 'prompt' | 'builder';
export type SidebarTab = 'all' | 'active' | 'pinned' | 'overseers';
export type ActiveModal = null | 'navigationHUD' | 'mcpStatus' | 'settings';
export type SubagentPermissionPolicy = 'inherit' | 'mcpOnly' | 'readOnly';

export interface RecentWorkspaceEntry {
  id: string;
  name: string;
  rootPaths: string[];
  colorId: WorkspaceColorId | null;
  lastOpenedISO: string;
}

export interface SessionGroup {
  id: string;
  name: string;
  collapsed: boolean;
  sessionIds: string[];
}

export interface SessionMetaOverlay {
  createdAtISO?: string;
  updatedAtISO?: string;
  parentSessionId?: string | null;
  worktreeLabel?: string | null;
  mergeAttention?: 'conflicted' | 'awaitingApproval' | 'awaitingCommit' | null;
  mergeTargetBranch?: string | null;
  unseenCompleted?: boolean;
  awaitingApproval?: boolean;
  creatorSessionId?: string | null;
}

export interface ProviderPermissionOption {
  id: string;
  label: string;
  description: string;
  elevated?: boolean;
}

export interface ProviderModelOption {
  id: string;
  displayName: string;
  thoughtLevel?: string;
  description?: string | null;
  isDefault?: boolean;
  thinkingLevels?: string[];
  contextWindow?: number | null;
}

export interface ProviderCatalogEntry {
  id: string;
  displayName: string;
  shortBadge: string;
  kind: 'rpc' | 'acp' | 'cli' | 'http';
  available: boolean;
  executablePath?: string | null;
  permissionLevel?: string | null;
  statusDetail: string;
  defaultPermission: string;
  permissionOptions: ProviderPermissionOption[];
  models: ProviderModelOption[];
  supportsThinkingLevel?: boolean;
  supportsSteer?: boolean;
  supportsCompact?: boolean;
}

export interface CodeMapIndexState {
  status: 'idle' | 'indexing' | 'paused' | 'ready' | 'error';
  progress: number;
  indexedFiles: number;
  totalFiles: number;
  errorMessage: string | null;
}

export interface MCPConnectedClient {
  id: string;
  name: string;
  pid: number;
  workspace: string | null;
  lastSeenISO: string;
}

export interface MCPLiveEvent {
  id: string;
  timestampISO: string;
  kind: 'server' | 'client' | 'tool' | 'approval';
  source: string;
  message: string;
}

export interface MCPStatusState {
  running: boolean;
  endpoint: string | null;
  clients: MCPConnectedClient[];
}

export interface OracleModelPreset {
  id: string;
  name: string;
  provider: string;
  model: string;
}

export const DEFAULT_ORACLE_MODEL_PRESETS: readonly OracleModelPreset[] = [
  { id: 'architect-opus', name: 'Architect · Opus', provider: 'Anthropic', model: 'claude-opus-4-6' },
  { id: 'fast-review-sonnet', name: 'Fast Review · Sonnet', provider: 'Anthropic', model: 'claude-sonnet-4-6' },
  { id: 'long-context-gemini', name: 'Long Context · Gemini', provider: 'Google Gemini', model: 'gemini-2.5-pro' },
  { id: 'local-private-qwen', name: 'Local Private · Qwen', provider: 'Ollama', model: 'qwen3-coder:32b' },
];

export const DEFAULT_MCP_ENABLED_TOOLS_COUNT = 11;

export type NavigationHudScope = 'window' | 'all';

export const PROVIDER_DEFAULT_PERMISSIONS: Record<string, string> = {
  pi: 'mcpOnly',
  antigravity: 'autoEdit',
  codex: 'onRequest',
  claude: 'default',
  opencode: 'default',
  devin: 'default',
  'grok-build': 'default',
  cursor: 'default',
  muse: 'onRequest',
};

export const CANONICAL_AGENT_PROVIDERS: readonly ProviderCatalogEntry[] = [
  {
    id: 'pi',
    displayName: 'Pi Agent',
    shortBadge: 'Pi',
    kind: 'rpc',
    available: false,
    statusDetail: 'Requires pi binary (--mode rpc) in daemon v2',
    defaultPermission: 'mcpOnly',
    supportsThinkingLevel: true,
    supportsSteer: true,
    supportsCompact: true,
    permissionOptions: [
      { id: 'mcpOnly', label: 'MCP Only', description: 'Fail-closed default (--no-builtin-tools + PiApprovalGate)' },
      { id: 'readOnly', label: 'Read Only', description: 'Read workspace tools with PiApprovalGate on mutations' },
      { id: 'fullAccess', label: 'Full Access', description: 'Unrestricted built-in bash/edit/write tools', elevated: true },
    ],
    models: [
      { id: 'pi/auto', displayName: 'Pi Default (Discovered)' },
      { id: 'anthropic/claude-sonnet-4-5', displayName: 'Claude Sonnet 4.5 (via Pi)' },
      { id: 'openai/gpt-5', displayName: 'GPT-5 (via Pi)' },
    ],
  },
  {
    id: 'antigravity',
    displayName: 'Google Antigravity',
    shortBadge: 'Antigravity',
    kind: 'acp',
    available: false,
    statusDetail: 'Requires agy acp binary & sign-in in daemon v2',
    defaultPermission: 'autoEdit',
    supportsThinkingLevel: true,
    supportsSteer: true,
    permissionOptions: [
      { id: 'default', label: 'Default', description: 'Strict one-time ACP approval for edits and shell commands' },
      { id: 'autoEdit', label: 'Auto Edit', description: 'Fail-closed default: auto-accept edits, approve commands' },
      { id: 'yolo', label: 'Yolo', description: 'Full access (--dangerously-skip-permissions); revoking stops session', elevated: true },
    ],
    models: [
      { id: 'gemini-2.5-pro-high', displayName: 'Gemini 2.5 Pro · High', thoughtLevel: 'high' },
      { id: 'gemini-2.5-pro-medium', displayName: 'Gemini 2.5 Pro · Medium', thoughtLevel: 'medium' },
      { id: 'claude-sonnet-4-5-thinking', displayName: 'Claude Sonnet 4.5 · Thinking', thoughtLevel: 'high' },
    ],
  },
  {
    id: 'codex',
    displayName: 'Codex',
    shortBadge: 'Codex',
    kind: 'cli',
    available: false,
    statusDetail: 'Checking codex CLI via daemon',
    defaultPermission: 'onRequest',
    supportsThinkingLevel: true,
    permissionOptions: [
      { id: 'readOnly', label: 'Read Only', description: 'Read-only sandbox, approval required for edits' },
      { id: 'onRequest', label: 'On Request', description: 'Workspace-write sandbox with approval prompts' },
      { id: 'fullAccess', label: 'Full Access', description: 'Danger full-access sandbox without prompts', elevated: true },
    ],
    models: [
      { id: 'gpt-5.3-codex', displayName: 'GPT-5.3 Codex' },
      { id: 'gpt-5.2-codex', displayName: 'GPT-5.2 Codex' },
    ],
  },
  {
    id: 'claude',
    displayName: 'Claude Code',
    shortBadge: 'Claude',
    kind: 'cli',
    available: false,
    statusDetail: 'Checking claude CLI via daemon',
    defaultPermission: 'default',
    supportsThinkingLevel: true,
    permissionOptions: [
      { id: 'default', label: 'Default', description: 'Approve edits and bash commands interactively' },
      { id: 'acceptEdits', label: 'Accept Edits', description: 'Auto-approve file edits, prompt for commands' },
      { id: 'bypassPermissions', label: 'Bypass', description: 'Skip interactive permission checks', elevated: true },
    ],
    models: [
      { id: 'claude-opus-4-6', displayName: 'Claude Opus 4.6' },
      { id: 'claude-sonnet-4-6', displayName: 'Claude Sonnet 4.6' },
    ],
  },
  {
    id: 'opencode',
    displayName: 'OpenCode',
    shortBadge: 'OpenCode',
    kind: 'acp',
    available: false,
    statusDetail: 'Checking opencode ACP binary',
    defaultPermission: 'default',
    permissionOptions: [
      { id: 'default', label: 'Default', description: 'Prompt before mutations' },
      { id: 'autoEdit', label: 'Auto Edit', description: 'Auto-approve file edits' },
    ],
    models: [{ id: 'opencode/default', displayName: 'OpenCode Default' }],
  },
  {
    id: 'devin',
    displayName: 'Devin',
    shortBadge: 'Devin',
    kind: 'acp',
    available: false,
    statusDetail: 'Checking devin ACP binary',
    defaultPermission: 'default',
    permissionOptions: [
      { id: 'default', label: 'Default', description: 'Standard ACP permission gating' },
      { id: 'autoEdit', label: 'Auto Edit', description: 'Auto-approve file edits' },
    ],
    models: [{ id: 'devin/default', displayName: 'Devin Default' }],
  },
  {
    id: 'grok-build',
    displayName: 'Grok Build',
    shortBadge: 'Grok',
    kind: 'acp',
    available: false,
    statusDetail: 'Checking grok ACP binary',
    defaultPermission: 'default',
    permissionOptions: [
      { id: 'default', label: 'Default', description: 'Standard ACP permission gating' },
      { id: 'autoEdit', label: 'Auto Edit', description: 'Auto-approve file edits' },
    ],
    models: [{ id: 'grok-code-fast-1', displayName: 'Grok Code Fast' }],
  },
  {
    id: 'cursor',
    displayName: 'Cursor Agent',
    shortBadge: 'Cursor',
    kind: 'acp',
    available: false,
    statusDetail: 'Checking cursor-agent ACP binary',
    defaultPermission: 'default',
    permissionOptions: [
      { id: 'default', label: 'Default', description: 'Prompt before shell/edit operations' },
      { id: 'autoEdit', label: 'Auto Edit', description: 'Auto-approve workspace edits' },
    ],
    models: [{ id: 'cursor/auto', displayName: 'Cursor Auto' }],
  },
  {
    id: 'muse',
    displayName: 'Muse Code',
    shortBadge: 'Muse',
    kind: 'acp',
    available: false,
    statusDetail: 'Checking muse ACP binary',
    defaultPermission: 'onRequest',
    permissionOptions: [
      { id: 'onRequest', label: 'Ask on Request', description: 'Muse asks for approval only when an action requires it.' },
      { id: 'promptUnmatched', label: 'Ask Before Unmatched', description: 'Muse asks before any action its permission rules do not cover.' },
      { id: 'allowAll', label: 'Allow All', description: 'Muse runs every action without asking for approval.', elevated: true },
    ],
    models: [{ id: 'muse/default', displayName: 'Muse Default' }],
  },
];

const STORAGE_KEYS = {
  recentWorkspaces: 'rpce.desktop.recentWorkspaces.v1',
  workspaceColors: 'rpce.desktop.workspaceColors.v1',
  appearanceMode: 'rpce.desktop.appearanceMode.v1',
  fontScale: 'rpce.desktop.fontScale.v1',
  sidebarTab: 'rpce.desktop.sidebarTab.v1',
  providerPermissions: 'rpce.desktop.providerPermissions.v1',
  subagentPermissionPolicy: 'rpce.desktop.subagentPermissionPolicy.v1',
  useNativeTitlebar: 'rpce.desktop.useNativeTitlebar.v1',
  mcpAutoStart: 'rpce.desktop.mcpAutoStart.v1',
  mcpUseModelPresets: 'rpce.desktop.mcpUseModelPresets.v1',
  mcpOraclePresetId: 'rpce.desktop.mcpOraclePresetId.v1',
  mcpFallbackOracleModel: 'rpce.desktop.mcpFallbackOracleModel.v1',
} as const;

export interface UiSyncPatch {
  appearanceMode?: AppearanceMode;
  fontScale?: FontScalePreset;
  useNativeTitlebar?: boolean;
  providerPermissions?: Record<string, string>;
  subagentPermissionPolicy?: SubagentPermissionPolicy;
  workspaceColorId?: WorkspaceColorId | null;
  workspaceColorsByPath?: Record<string, WorkspaceColorId>;
  recentWorkspaces?: RecentWorkspaceEntry[];
  settings?: DaemonSettingsSnapshot;
  credentials?: DaemonCredentialStatus[];
  activeProviderId?: string;
  activeModelId?: string;
  mcpRunning?: boolean;
  mcpAutoStart?: boolean;
  mcpUseModelPresets?: boolean;
  mcpOraclePresetId?: string;
  mcpFallbackOracleModel?: string;
}

export interface UiSyncMessage {
  senderId: string;
  patch: UiSyncPatch;
}

export const UI_SYNC_SENDER_ID = `win-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;

export function isTauriRuntime(): boolean {
  return typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;
}

function broadcastUiSync(patch: UiSyncPatch): void {
  if (!isTauriRuntime()) return;
  const payload: UiSyncMessage = {
    senderId: UI_SYNC_SENDER_ID,
    patch,
  };
  void invoke('broadcast_ui_sync', { payload }).catch(() => {
    // Ignore sync broadcast failures when running outside Tauri or during window teardown.
  });
}

function readStorageJSON<T>(key: string, fallback: T): T {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return fallback;
    const raw = window.localStorage.getItem(key);
    if (!raw) return fallback;
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

function writeStorageJSON<T>(key: string, value: T): void {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return;
    window.localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // Ignore storage quota or SSR/test restrictions.
  }
}

function readStorageString<T extends string>(key: string, allowed: readonly T[], fallback: T): T {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return fallback;
    const raw = window.localStorage.getItem(key);
    if (raw && (allowed as readonly string[]).includes(raw)) {
      return raw as T;
    }
    return fallback;
  } catch {
    return fallback;
  }
}

function writeStorageString(key: string, value: string): void {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return;
    window.localStorage.setItem(key, value);
  } catch {
    // Ignore storage quota or SSR/test restrictions.
  }
}

export function basenameOfPath(path: string): string {
  const cleaned = path.replace(/[\\/]+$/, '');
  const idx = Math.max(cleaned.lastIndexOf('/'), cleaned.lastIndexOf('\\'));
  return idx >= 0 ? cleaned.slice(idx + 1) || cleaned : cleaned || 'Workspace';
}

export function getProviderBadge(providerId: string): string {
  const normalized = providerId.toLowerCase();
  const known = CANONICAL_AGENT_PROVIDERS.find((p) => p.id === normalized);
  if (known) return known.shortBadge;
  return providerId.slice(0, 12);
}

export interface WorkbenchState {
  // ---- Existing v1 state (preserved 100% for compatibility) ----
  client: DaemonClient;
  connected: boolean;
  error: string | null;
  hello: DaemonHelloResponse | null;
  workspace: DaemonWorkspaceSummary | null;
  tree: DaemonTreeEntry[];
  searchQuery: string;
  searchMode: 'path' | 'content' | 'both';
  searchMatches: DaemonSearchMatch[];
  activeFilePath: string | null;
  activeFileContent: string;
  selectedPaths: string[];
  promptText: string;
  exportFormat: 'xml' | 'markdown';
  lastExport: DaemonPromptExportResponse | null;
  vcsStatus: DaemonVCSStatusResponse | null;
  agentSessions: DaemonAgentSessionSummary[];
  activeAgentSession: DaemonAgentSessionDetail | null;
  overseerLinks: DaemonOverseerLink[];
  settings: DaemonSettingsSnapshot;
  credentials: DaemonCredentialStatus[];

  // ---- UI-1..UI-4 Parity State ----
  rootRoute: RootRoute;
  entrySubTab: EntrySubTab;
  recentWorkspaces: RecentWorkspaceEntry[];
  appearanceMode: AppearanceMode;
  fontScale: FontScalePreset;
  sidebarOpen: boolean;
  sidebarWidth: number;
  contextDrawerOpen: boolean;
  contextDrawerWidth: number;
  contextDrawerTab: ContextDrawerTab;
  workspaceColorId: WorkspaceColorId | null;
  workspaceColorsByPath: Record<string, WorkspaceColorId>;
  extraRootPaths: string[];
  sidebarTab: SidebarTab;
  sidebarSearch: string;
  pinnedSessionIds: string[];
  stashedSessionIds: string[];
  stashedSectionExpanded: boolean;
  sessionGroups: SessionGroup[];
  customSessionTitles: Record<string, string>;
  sessionMeta: Record<string, SessionMetaOverlay>;
  deletedSessionIds: string[];
  selectedSessionIds: string[];
  collapsedGroupIds: string[];
  activeProviderId: string;
  activeModelId: string;
  providerPermissions: Record<string, string>;
  subagentPermissionPolicy: SubagentPermissionPolicy;
  codeMapState: CodeMapIndexState;
  mcpState: MCPStatusState;
  mcpEvents: MCPLiveEvent[];
  mcpAutoStart: boolean;
  mcpUseModelPresets: boolean;
  mcpOraclePresetId: string;
  mcpFallbackOracleModel: string;
  mcpEnabledToolsCount: number;
  activeModal: ActiveModal;
  navigationHudScope: NavigationHudScope;
  settingsInitialTab: string;
  useNativeTitlebar: boolean;
  oraclePopoverOpen: boolean;
  monitorPopoverOpen: boolean;
  composerFocusNonce: number;
  renameTitleNonce: number;
  titleCopiedNotice: string | null;

  // ---- Existing v1 actions ----
  setClient: (client: DaemonClient) => void;
  connect: () => Promise<void>;
  openWorkspace: (path: string) => Promise<void>;
  runSearch: (query: string, mode?: 'path' | 'content' | 'both') => Promise<void>;
  openFile: (relativePath: string) => Promise<void>;
  toggleSelectFile: (relativePath: string) => Promise<void>;
  updatePrompt: (text: string) => Promise<void>;
  setExportFormat: (format: 'xml' | 'markdown') => Promise<void>;
  refreshExport: () => Promise<DaemonPromptExportResponse | null>;
  selectedEstimatedTokens: () => number;
  refreshAgentAndSettings: () => Promise<void>;
  createAgentSession: (providerId: string, title?: string) => Promise<void>;
  selectAgentSession: (sessionId: string) => Promise<void>;
  sendAgentMessage: (text: string, options?: DaemonAgentSendMessageOptions) => Promise<void>;
  compactActiveAgentSession: (instructions?: string) => Promise<void>;
  stopActiveAgentSession: () => Promise<void>;
  respondToAgentInteraction: (
    sessionId: string,
    request: AgentInteractionRequest,
    decision: AgentInteractionDecision,
  ) => Promise<void>;
  refreshProviders: () => Promise<void>;
  applyLiveProvidersSnapshot: (providers: DaemonProviderDescriptor[]) => void;
  applyDaemonPermissions: (rawPermissions: Record<string, string>) => void;
  rehydrateFromDaemonSnapshot: () => Promise<void>;
  createOverseerLink: (overseerSessionId: string, targetSessionId: string) => Promise<void>;
  revokeOverseerLink: (linkId: string) => Promise<void>;
  updateSettings: (patch: Partial<DaemonSettingsSnapshot>) => Promise<void>;
  setCredential: (id: string, value: string) => Promise<void>;
  deleteCredential: (id: string) => Promise<void>;

  // ---- UI-1..UI-4 Parity Actions ----
  setRootRoute: (route: RootRoute) => void;
  setEntrySubTab: (tab: EntrySubTab) => void;
  exitWorkspace: () => void;
  removeRecentWorkspace: (id: string) => void;
  setAppearanceMode: (mode: AppearanceMode) => void;
  setFontScale: (scale: FontScalePreset) => void;
  toggleSidebar: () => void;
  setSidebarOpen: (open: boolean) => void;
  setSidebarWidth: (width: number) => void;
  toggleContextDrawer: () => void;
  setContextDrawerOpen: (open: boolean) => void;
  setContextDrawerWidth: (width: number) => void;
  setContextDrawerTab: (tab: ContextDrawerTab) => void;
  setWorkspaceColor: (colorId: WorkspaceColorId | null) => void;
  addExtraRootPath: (path: string) => void;
  removeExtraRootPath: (path: string) => void;
  moveRootPath: (path: string, direction: 'up' | 'down') => void;
  setSidebarTab: (tab: SidebarTab) => void;
  setSidebarSearch: (query: string) => void;
  pinSession: (sessionId: string, pinned?: boolean) => void;
  stashSession: (sessionId: string) => void;
  unstashSession: (sessionId: string) => void;
  reopenLastStashed: () => void;
  renameSession: (sessionId: string, title: string) => void;
  deleteSession: (sessionId: string) => void;
  deleteSessions: (sessionIds: string[]) => void;
  handoffSession: (sessionId: string) => Promise<void>;
  createGroup: (name: string, initialSessionIds?: string[]) => string;
  renameGroup: (groupId: string, name: string) => void;
  deleteGroup: (groupId: string) => void;
  toggleGroupCollapsed: (groupId: string) => void;
  collapseAllGroups: () => void;
  expandAllGroups: () => void;
  moveSessionToGroup: (sessionId: string, groupId: string | null) => void;
  toggleStashedSection: () => void;
  toggleSelectSession: (sessionId: string, multi?: boolean) => void;
  clearSelectedSessions: () => void;
  setActiveProvider: (providerId: string, modelId?: string) => void;
  setProviderPermission: (providerId: string, level: string) => void;
  setSubagentPermissionPolicy: (policy: SubagentPermissionPolicy) => void;
  resetAllPermissions: () => void;
  toggleCodeMapPause: () => void;
  retryCodeMapIndex: () => void;
  toggleMcpRunning: () => void;
  setMcpRunning: (running: boolean) => void;
  setMcpAutoStart: (enabled: boolean) => void;
  setMcpUseModelPresets: (enabled: boolean) => void;
  setMcpOraclePresetId: (presetId: string) => void;
  setMcpFallbackOracleModel: (modelKey: string) => void;
  appendMcpEvent: (event: Omit<MCPLiveEvent, 'id' | 'timestampISO'>) => void;
  openModal: (modal: Exclude<ActiveModal, null>, settingsTab?: string) => void;
  closeModal: () => void;
  applyUiSyncPatch: (message: UiSyncMessage) => void;
  setNavigationHudScope: (scope: NavigationHudScope) => void;
  setUseNativeTitlebar: (enabled: boolean) => void;
  setOraclePopoverOpen: (open: boolean) => void;
  setMonitorPopoverOpen: (open: boolean) => void;
  focusComposer: () => void;
  triggerRenameTitle: () => void;
  showTitleCopiedNotice: (notice: string | null) => void;
  clearError: () => void;
  getMergedProviders: () => ProviderCatalogEntry[];
  getEffectiveSessionTitle: (session: DaemonAgentSessionSummary) => string;
  getAllRootPaths: () => string[];
}

const initialRecentWorkspaces = readStorageJSON<RecentWorkspaceEntry[]>(
  STORAGE_KEYS.recentWorkspaces,
  [],
);
const initialWorkspaceColors = readStorageJSON<Record<string, WorkspaceColorId>>(
  STORAGE_KEYS.workspaceColors,
  {},
);
const initialAppearance = readStorageString<AppearanceMode>(
  STORAGE_KEYS.appearanceMode,
  ['system', 'light', 'dark'],
  'system',
);
const initialFontScale = readStorageString<FontScalePreset>(
  STORAGE_KEYS.fontScale,
  ['normal', 'large', 'extraLarge'],
  'normal',
);
const initialSidebarTab = readStorageString<SidebarTab>(
  STORAGE_KEYS.sidebarTab,
  ['all', 'active', 'pinned', 'overseers'],
  'all',
);
const initialProviderPermissions = {
  ...PROVIDER_DEFAULT_PERMISSIONS,
  ...readStorageJSON<Record<string, string>>(STORAGE_KEYS.providerPermissions, {}),
};
const initialSubagentPermissionPolicy = readStorageString<SubagentPermissionPolicy>(
  STORAGE_KEYS.subagentPermissionPolicy,
  ['inherit', 'mcpOnly', 'readOnly'],
  'mcpOnly',
);
const initialUseNativeTitlebar = readStorageJSON<boolean>(STORAGE_KEYS.useNativeTitlebar, false);
const initialMcpAutoStart = readStorageJSON<boolean>(STORAGE_KEYS.mcpAutoStart, true);
const initialMcpUseModelPresets = readStorageJSON<boolean>(STORAGE_KEYS.mcpUseModelPresets, true);
const initialMcpOraclePresetId = readStorageJSON<string>(
  STORAGE_KEYS.mcpOraclePresetId,
  DEFAULT_ORACLE_MODEL_PRESETS[0].id,
);
const initialMcpFallbackOracleModel = readStorageJSON<string>(
  STORAGE_KEYS.mcpFallbackOracleModel,
  'anthropic::claude-sonnet-4-6',
);

let copiedNoticeTimeout: ReturnType<typeof setTimeout> | null = null;

export const useWorkbenchStore = create<WorkbenchState>((set, get) => ({
  // ---- Existing v1 state ----
  client: new DaemonClient(),
  connected: false,
  error: null,
  hello: null,
  workspace: null,
  tree: [],
  searchQuery: '',
  searchMode: 'both',
  searchMatches: [],
  activeFilePath: null,
  activeFileContent: '',
  selectedPaths: [],
  promptText: '',
  exportFormat: 'xml',
  lastExport: null,
  vcsStatus: null,
  agentSessions: [],
  activeAgentSession: null,
  overseerLinks: [],
  settings: {
    defaultExportFormat: 'xml',
    autoApproveSafeReads: true,
    backgroundDaemonMode: false,
  },
  credentials: [],

  // ---- UI-1..UI-4 parity state ----
  rootRoute: 'workspaceEntry',
  entrySubTab: 'landing',
  recentWorkspaces: initialRecentWorkspaces,
  appearanceMode: initialAppearance,
  fontScale: initialFontScale,
  sidebarOpen: true,
  sidebarWidth: 340,
  contextDrawerOpen: false,
  contextDrawerWidth: 460,
  contextDrawerTab: 'selections',
  workspaceColorId: null,
  workspaceColorsByPath: initialWorkspaceColors,
  extraRootPaths: [],
  sidebarTab: initialSidebarTab,
  sidebarSearch: '',
  pinnedSessionIds: [],
  stashedSessionIds: [],
  stashedSectionExpanded: false,
  sessionGroups: [],
  customSessionTitles: {},
  sessionMeta: {},
  deletedSessionIds: [],
  selectedSessionIds: [],
  collapsedGroupIds: [],
  activeProviderId: 'pi',
  activeModelId: 'pi/auto',
  providerPermissions: initialProviderPermissions,
  subagentPermissionPolicy: initialSubagentPermissionPolicy,
  codeMapState: {
    status: 'idle',
    progress: 0,
    indexedFiles: 0,
    totalFiles: 0,
    errorMessage: null,
  },
  mcpState: {
    running: true,
    endpoint: null,
    clients: [],
  },
  mcpEvents: [],
  mcpAutoStart: initialMcpAutoStart,
  mcpUseModelPresets: initialMcpUseModelPresets,
  mcpOraclePresetId: initialMcpOraclePresetId,
  mcpFallbackOracleModel: initialMcpFallbackOracleModel,
  mcpEnabledToolsCount: DEFAULT_MCP_ENABLED_TOOLS_COUNT,
  activeModal: null,
  navigationHudScope: 'window',
  settingsInitialTab: 'overview',
  useNativeTitlebar: initialUseNativeTitlebar,
  oraclePopoverOpen: false,
  monitorPopoverOpen: false,
  composerFocusNonce: 0,
  renameTitleNonce: 0,
  titleCopiedNotice: null,

  // ---- Existing v1 actions ----
  setClient: (client) => set({ client }),

  connect: async () => {
    try {
      const hello = await get().client.hello();
      const firstAvailable = hello.providers.find((p) => p.available && p.kind !== 'http')
        ?? hello.providers.find((p) => p.available);
      const hydratedPermissions: Record<string, string> = {};
      for (const prov of hello.providers) {
        if (prov.permissionLevel) {
          const lowerId = prov.id.toLowerCase();
          hydratedPermissions[lowerId] = fromDaemonPermissionLevel(lowerId, prov.permissionLevel);
        }
      }
      set((state) => {
        const nextPermissions =
          Object.keys(hydratedPermissions).length > 0
            ? { ...state.providerPermissions, ...hydratedPermissions }
            : state.providerPermissions;
        if (Object.keys(hydratedPermissions).length > 0) {
          writeStorageJSON(STORAGE_KEYS.providerPermissions, nextPermissions);
        }
        return {
          connected: true,
          hello,
          error: null,
          providerPermissions: nextPermissions,
          activeProviderId:
            firstAvailable && !hello.providers.some((p) => p.id === state.activeProviderId && p.available)
              ? firstAvailable.id
              : state.activeProviderId,
          mcpState: {
            ...state.mcpState,
            running: true,
            endpoint: `repoprompt-mcp (${hello.platform} • PID ${hello.pid})`,
          },
          mcpEvents: [
            {
              id: `mcp-evt-${Date.now()}`,
              timestampISO: new Date().toISOString(),
              kind: 'server' as const,
              source: 'daemon',
              message: `Connected to repoprompt-mcp v${hello.daemonBuildVersion} (PID ${hello.pid})`,
            },
            ...state.mcpEvents,
          ].slice(0, 50),
        };
      });
      await get().refreshAgentAndSettings();
    } catch (err) {
      set({ connected: false, error: err instanceof Error ? err.message : String(err) });
    }
  },

  openWorkspace: async (path) => {
    const client = get().client;
    try {
      const workspace = await client.openWorkspace(path);
      const [{ entries }, vcsStatus, codemapRes, worktreesRes] = await Promise.all([
        client.getTree(),
        client.vcsStatus(),
        client.codemapStatus().catch(() => null),
        client.vcsWorktreesList().catch(() => null),
      ]);

      const primaryPath = workspace.rootPaths[0] ?? path;
      const storedColor = normalizeWorkspaceColorId(get().workspaceColorsByPath[primaryPath]);
      const fileCount = entries.filter((e) => !e.isDirectory).length;

      const nextRecentEntry: RecentWorkspaceEntry = {
        id: primaryPath,
        name: workspace.name || basenameOfPath(primaryPath),
        rootPaths: workspace.rootPaths.length > 0 ? workspace.rootPaths : [primaryPath],
        colorId: storedColor,
        lastOpenedISO: new Date().toISOString(),
      };
      const nextRecents = [
        nextRecentEntry,
        ...get().recentWorkspaces.filter((r) => r.id !== nextRecentEntry.id),
      ].slice(0, 12);
      writeStorageJSON(STORAGE_KEYS.recentWorkspaces, nextRecents);

      const resolvedCodeMapState: CodeMapIndexState = codemapRes?.roots
        ? mapCodeMapRootsToState(codemapRes.roots)
        : {
            status: fileCount > 0 ? 'ready' : 'idle',
            progress: fileCount > 0 ? 1 : 0,
            indexedFiles: fileCount,
            totalFiles: fileCount,
            errorMessage: null,
          };

      if (worktreesRes?.worktrees) {
        useAgentPaneStore
          .getState()
          .setAvailableWorktrees(mapDaemonWorktreesToOptions(worktreesRes.worktrees));
      }

      set({
        workspace,
        tree: entries,
        vcsStatus,
        selectedPaths: workspace.selectedPaths,
        activeFilePath: null,
        activeFileContent: '',
        searchMatches: [],
        rootRoute: 'main',
        workspaceColorId: storedColor,
        extraRootPaths: [],
        recentWorkspaces: nextRecents,
        codeMapState: resolvedCodeMapState,
        error: null,
      });
      await get().refreshExport();
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  runSearch: async (query, mode) => {
    const nextMode = mode ?? get().searchMode;
    set({ searchQuery: query, searchMode: nextMode });
    if (!query.trim()) {
      set({ searchMatches: [] });
      return;
    }
    try {
      const { matches } = await get().client.search(query, nextMode);
      set({ searchMatches: matches, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  openFile: async (relativePath) => {
    try {
      const { content } = await get().client.readFile(relativePath);
      set({ activeFilePath: relativePath, activeFileContent: content, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  toggleSelectFile: async (relativePath) => {
    const current = get().selectedPaths;
    const next = current.includes(relativePath)
      ? current.filter((p) => p !== relativePath)
      : [...current, relativePath];
    try {
      await get().client.setSelection(next);
      set({ selectedPaths: next, error: null });
      await get().refreshExport();
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  updatePrompt: async (text) => {
    set({ promptText: text });
    if (!get().workspace) return;
    try {
      await get().client.setPrompt(text);
      await get().refreshExport();
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  setExportFormat: async (format) => {
    set({ exportFormat: format });
    await get().refreshExport();
  },

  refreshExport: async () => {
    if (!get().workspace) return null;
    try {
      const exported = await get().client.exportPrompt(get().exportFormat);
      set({ lastExport: exported, error: null });
      return exported;
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
      return null;
    }
  },

  selectedEstimatedTokens: () => {
    const { tree, selectedPaths, promptText } = get();
    const selectedSet = new Set(selectedPaths);
    const fileTokens = tree
      .filter((entry) => !entry.isDirectory && selectedSet.has(entry.relativePath))
      .reduce((acc, entry) => acc + entry.estimatedTokens, 0);
    const promptTokens = promptText.length > 0 ? Math.max(1, Math.ceil(promptText.length / 4)) : 0;
    return fileTokens + promptTokens;
  },

  refreshAgentAndSettings: async () => {
    const client = get().client;
    try {
      const [{ sessions }, { links }, settings, { credentials }, permsRes, mcpRes] =
        await Promise.all([
          client.listAgentSessions(),
          client.listOverseerLinks(),
          client.getSettings(),
          client.credentialsStatus(),
          client.permissionsGetAll().catch(() => null),
          client.mcpStatus().catch(() => null),
        ]);
      const now = new Date().toISOString();
      const prevMeta = get().sessionMeta;
      const nextMeta: Record<string, SessionMetaOverlay> = { ...prevMeta };
      for (const s of sessions) {
        if (!nextMeta[s.id]) {
          nextMeta[s.id] = { createdAtISO: now, updatedAtISO: now };
        }
      }

      const patch: Partial<WorkbenchState> = {
        agentSessions: sessions,
        sessionMeta: nextMeta,
        overseerLinks: links,
        settings,
        exportFormat: settings.defaultExportFormat,
        credentials,
      };

      if (permsRes?.permissions) {
        const normalized = normalizeDaemonPermissionsMap(permsRes.permissions);
        const mergedPermissions = {
          ...get().providerPermissions,
          ...normalized.providerPermissions,
        };
        writeStorageJSON(STORAGE_KEYS.providerPermissions, mergedPermissions);
        patch.providerPermissions = mergedPermissions;
        if (normalized.subagentPolicy) {
          writeStorageString(STORAGE_KEYS.subagentPermissionPolicy, normalized.subagentPolicy);
          patch.subagentPermissionPolicy = normalized.subagentPolicy;
        }
      }

      if (mcpRes) {
        patch.mcpState = mapDaemonMcpStatusToState(mcpRes);
        if (typeof mcpRes.toolCount === 'number') {
          patch.mcpEnabledToolsCount = mcpRes.toolCount;
        }
      }

      set(patch);
    } catch {
      // Keep workbench usable if older daemon lacks Wave 2-3 namespaces.
    }
  },

  createAgentSession: async (providerId, title) => {
    try {
      const detail = await get().client.createAgentSession(providerId, title);
      const { sessions } = await get().client.listAgentSessions();
      const now = new Date().toISOString();
      set((state) => ({
        agentSessions: sessions,
        activeAgentSession: detail,
        activeProviderId: providerId,
        sessionMeta: {
          ...state.sessionMeta,
          [detail.summary.id]: {
            createdAtISO: now,
            updatedAtISO: now,
          },
        },
        error: null,
      }));
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  selectAgentSession: async (sessionId) => {
    try {
      const detail = await get().client.getAgentSession(sessionId);
      set((state) => ({
        activeAgentSession: detail,
        activeProviderId: detail.summary.providerId,
        sessionMeta: {
          ...state.sessionMeta,
          [sessionId]: {
            ...state.sessionMeta[sessionId],
            unseenCompleted: false,
          },
        },
        error: null,
      }));
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  sendAgentMessage: async (text, options) => {
    const active = get().activeAgentSession;
    if (!active || !text.trim()) return;
    try {
      const detail = await get().client.agentSendMessage(active.summary.id, text, options);
      daemonDeltaCoalescer.discardAgentSession(active.summary.id);
      useAgentPaneStore.getState().setStreamingOverlay(active.summary.id, null);
      const { sessions } = await get().client.listAgentSessions();
      const now = new Date().toISOString();
      set((state) => ({
        activeAgentSession: detail,
        agentSessions: sessions,
        sessionMeta: {
          ...state.sessionMeta,
          [detail.summary.id]: {
            ...state.sessionMeta[detail.summary.id],
            updatedAtISO: now,
          },
        },
        error: null,
      }));
    } catch (err) {
      daemonDeltaCoalescer.discardAgentSession(active.summary.id);
      useAgentPaneStore.getState().setStreamingOverlay(active.summary.id, null);
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  compactActiveAgentSession: async (instructions) => {
    const active = get().activeAgentSession;
    if (!active) return;
    try {
      const detail = await get().client.agentCompactSession(active.summary.id, instructions);
      const { sessions } = await get().client.listAgentSessions().catch(() => ({
        sessions: get().agentSessions,
      }));
      set({ activeAgentSession: detail, agentSessions: sessions, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  stopActiveAgentSession: async () => {
    const active = get().activeAgentSession;
    if (!active) return;
    try {
      const detail = await get().client.stopAgentSession(active.summary.id);
      daemonDeltaCoalescer.discardAgentSession(active.summary.id);
      useAgentPaneStore.getState().setStreamingOverlay(active.summary.id, null);
      const { sessions } = await get().client.listAgentSessions();
      set({ activeAgentSession: detail, agentSessions: sessions, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  respondToAgentInteraction: async (sessionId, request, decision) => {
    const wireDecision = buildDaemonInteractionDecisionPayload(request, decision);
    useAgentPaneStore.getState().resolveInteraction(sessionId, request.id, decision);
    const remaining =
      useAgentPaneStore.getState().pendingInteractionsBySession[sessionId]?.length ?? 0;
    set((state) => ({
      sessionMeta: {
        ...state.sessionMeta,
        [sessionId]: {
          ...state.sessionMeta[sessionId],
          awaitingApproval: remaining > 0,
        },
      },
    }));

    try {
      await get().client.respondInteraction(request.id, wireDecision);
    } catch {
      // Fail safely when offline or running in unit tests without Tauri runtime.
    }
  },

  refreshProviders: async () => {
    const client = get().client;
    try {
      const { providers } = await client.providersRefresh();
      get().applyLiveProvidersSnapshot(providers);
    } catch {
      try {
        const { providers } = await client.providersStatus();
        get().applyLiveProvidersSnapshot(providers);
      } catch {
        await get().connect();
      }
    }
  },

  applyLiveProvidersSnapshot: (providers) => {
    const hydratedPermissions: Record<string, string> = {};
    for (const prov of providers) {
      if (prov.permissionLevel) {
        const lowerId = prov.id.toLowerCase();
        hydratedPermissions[lowerId] = fromDaemonPermissionLevel(lowerId, prov.permissionLevel);
      }
    }
    set((state) => {
      const nextPermissions =
        Object.keys(hydratedPermissions).length > 0
          ? { ...state.providerPermissions, ...hydratedPermissions }
          : state.providerPermissions;
      if (Object.keys(hydratedPermissions).length > 0) {
        writeStorageJSON(STORAGE_KEYS.providerPermissions, nextPermissions);
      }
      return {
        hello: state.hello
          ? {
              ...state.hello,
              providers,
            }
          : state.hello,
        providerPermissions: nextPermissions,
      };
    });
  },

  applyDaemonPermissions: (rawPermissions) => {
    const normalized = normalizeDaemonPermissionsMap(rawPermissions);
    set((state) => {
      const merged = {
        ...state.providerPermissions,
        ...normalized.providerPermissions,
      };
      writeStorageJSON(STORAGE_KEYS.providerPermissions, merged);
      if (normalized.subagentPolicy) {
        writeStorageString(STORAGE_KEYS.subagentPermissionPolicy, normalized.subagentPolicy);
      }
      return {
        providerPermissions: merged,
        ...(normalized.subagentPolicy
          ? { subagentPermissionPolicy: normalized.subagentPolicy }
          : {}),
      };
    });
  },

  rehydrateFromDaemonSnapshot: async () => {
    const stateBefore = get();
    const client = stateBefore.client;
    const hasWorkspace = Boolean(stateBefore.workspace);
    const activeSessionId = stateBefore.activeAgentSession?.summary.id ?? null;

    const [
      helloRes,
      providersRes,
      permsRes,
      mcpRes,
      sessionsRes,
      linksRes,
      settingsRes,
      credsRes,
      treeRes,
      vcsRes,
      codemapRes,
      activeDetailRes,
    ] = await Promise.all([
      client.hello().catch(() => null),
      client.providersStatus().catch(() => null),
      client.permissionsGetAll().catch(() => null),
      client.mcpStatus().catch(() => null),
      client.listAgentSessions().catch(() => null),
      client.listOverseerLinks().catch(() => null),
      client.getSettings().catch(() => null),
      client.credentialsStatus().catch(() => null),
      hasWorkspace ? client.getTree().catch(() => null) : Promise.resolve(null),
      hasWorkspace ? client.vcsStatus().catch(() => null) : Promise.resolve(null),
      hasWorkspace ? client.codemapStatus().catch(() => null) : Promise.resolve(null),
      activeSessionId ? client.getAgentSession(activeSessionId).catch(() => null) : Promise.resolve(null),
    ]);

    set((state) => {
      const next: Partial<WorkbenchState> = {};

      let resolvedHello = helloRes ?? state.hello;
      if (resolvedHello && providersRes?.providers) {
        resolvedHello = {
          ...resolvedHello,
          providers: providersRes.providers,
        };
      }
      if (resolvedHello) {
        next.hello = resolvedHello;
        next.connected = true;
      }

      let nextPerms = { ...state.providerPermissions };
      const providersForPerms = providersRes?.providers ?? helloRes?.providers ?? [];
      for (const prov of providersForPerms) {
        if (prov.permissionLevel) {
          const lowerId = prov.id.toLowerCase();
          nextPerms[lowerId] = fromDaemonPermissionLevel(lowerId, prov.permissionLevel);
        }
      }
      if (permsRes?.permissions) {
        const normalized = normalizeDaemonPermissionsMap(permsRes.permissions);
        nextPerms = { ...nextPerms, ...normalized.providerPermissions };
        if (normalized.subagentPolicy) {
          next.subagentPermissionPolicy = normalized.subagentPolicy;
          writeStorageString(STORAGE_KEYS.subagentPermissionPolicy, normalized.subagentPolicy);
        }
      }
      next.providerPermissions = nextPerms;
      writeStorageJSON(STORAGE_KEYS.providerPermissions, nextPerms);

      if (mcpRes) {
        next.mcpState = mapDaemonMcpStatusToState(mcpRes);
        if (typeof mcpRes.toolCount === 'number') {
          next.mcpEnabledToolsCount = mcpRes.toolCount;
        }
      }
      if (sessionsRes) {
        next.agentSessions = sessionsRes.sessions;
      }
      if (linksRes) {
        next.overseerLinks = linksRes.links;
      }
      if (settingsRes) {
        next.settings = settingsRes;
        next.exportFormat = settingsRes.defaultExportFormat;
      }
      if (credsRes) {
        next.credentials = credsRes.credentials;
      }
      if (treeRes) {
        next.tree = treeRes.entries;
      }
      if (vcsRes) {
        next.vcsStatus = vcsRes;
      }
      if (codemapRes?.roots) {
        next.codeMapState = mapCodeMapRootsToState(codemapRes.roots);
      }
      if (activeDetailRes) {
        next.activeAgentSession = activeDetailRes;
      }

      return next;
    });
  },

  createOverseerLink: async (overseerSessionId, targetSessionId) => {
    try {
      await get().client.createOverseerLink(overseerSessionId, targetSessionId);
      const { links } = await get().client.listOverseerLinks();
      set({ overseerLinks: links, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  revokeOverseerLink: async (linkId) => {
    try {
      await get().client.revokeOverseerLink(linkId);
      const { links } = await get().client.listOverseerLinks();
      set({ overseerLinks: links, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  updateSettings: async (patch) => {
    try {
      const settings = await get().client.updateSettings(patch);
      set({ settings, exportFormat: settings.defaultExportFormat, error: null });
      broadcastUiSync({ settings });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  setCredential: async (id, value) => {
    try {
      const { credentials } = await get().client.setCredential(id, value);
      set({ credentials, error: null });
      broadcastUiSync({ credentials });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  deleteCredential: async (id) => {
    try {
      const { credentials } = await get().client.deleteCredential(id);
      set({ credentials, error: null });
      broadcastUiSync({ credentials });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  // ---- UI-1..UI-4 Parity Actions ----
  setRootRoute: (route) => set({ rootRoute: route }),

  setEntrySubTab: (tab) => set({ entrySubTab: tab }),

  exitWorkspace: () =>
    set({
      rootRoute: 'workspaceEntry',
      entrySubTab: 'landing',
      contextDrawerOpen: false,
      activeModal: null,
      oraclePopoverOpen: false,
      monitorPopoverOpen: false,
    }),

  removeRecentWorkspace: (id) => {
    const next = get().recentWorkspaces.filter((w) => w.id !== id);
    writeStorageJSON(STORAGE_KEYS.recentWorkspaces, next);
    set({ recentWorkspaces: next });
    broadcastUiSync({ recentWorkspaces: next });
  },

  setAppearanceMode: (mode) => {
    writeStorageString(STORAGE_KEYS.appearanceMode, mode);
    set({ appearanceMode: mode });
    broadcastUiSync({ appearanceMode: mode });
  },

  setFontScale: (scale) => {
    writeStorageString(STORAGE_KEYS.fontScale, scale);
    set({ fontScale: scale });
    broadcastUiSync({ fontScale: scale });
  },

  toggleSidebar: () => set((state) => ({ sidebarOpen: !state.sidebarOpen })),
  setSidebarOpen: (open) => set({ sidebarOpen: open }),
  setSidebarWidth: (width) => set({ sidebarWidth: width }),

  toggleContextDrawer: () => set((state) => ({ contextDrawerOpen: !state.contextDrawerOpen })),
  setContextDrawerOpen: (open) => set({ contextDrawerOpen: open }),
  setContextDrawerWidth: (width) => set({ contextDrawerWidth: width }),
  setContextDrawerTab: (tab) => set({ contextDrawerTab: tab }),

  setWorkspaceColor: (colorId) => {
    const ws = get().workspace;
    const primaryPath = ws?.rootPaths[0];
    const nextMap = { ...get().workspaceColorsByPath };
    if (primaryPath) {
      if (colorId) {
        nextMap[primaryPath] = colorId;
      } else {
        delete nextMap[primaryPath];
      }
      writeStorageJSON(STORAGE_KEYS.workspaceColors, nextMap);
    }
    const nextRecents = primaryPath
      ? get().recentWorkspaces.map((entry) =>
          entry.id === primaryPath ? { ...entry, colorId } : entry,
        )
      : get().recentWorkspaces;
    if (primaryPath) {
      writeStorageJSON(STORAGE_KEYS.recentWorkspaces, nextRecents);
    }
    set({
      workspaceColorId: colorId,
      workspaceColorsByPath: nextMap,
      recentWorkspaces: nextRecents,
    });
    broadcastUiSync({
      workspaceColorId: colorId,
      workspaceColorsByPath: nextMap,
      recentWorkspaces: nextRecents,
    });
  },

  addExtraRootPath: (path) => {
    const trimmed = path.trim();
    if (!trimmed) return;
    const all = get().getAllRootPaths();
    if (all.includes(trimmed)) return;
    set((state) => ({ extraRootPaths: [...state.extraRootPaths, trimmed] }));
  },

  removeExtraRootPath: (path) => {
    set((state) => ({
      extraRootPaths: state.extraRootPaths.filter((p) => p !== path),
    }));
  },

  moveRootPath: (path, direction) => {
    set((state) => {
      const idx = state.extraRootPaths.indexOf(path);
      if (idx === -1) return state;
      const target = direction === 'up' ? idx - 1 : idx + 1;
      if (target < 0 || target >= state.extraRootPaths.length) return state;
      const next = [...state.extraRootPaths];
      [next[idx], next[target]] = [next[target], next[idx]];
      return { extraRootPaths: next };
    });
  },

  setSidebarTab: (tab) => {
    writeStorageString(STORAGE_KEYS.sidebarTab, tab);
    set({ sidebarTab: tab });
  },

  setSidebarSearch: (query) => set({ sidebarSearch: query }),

  pinSession: (sessionId, pinned) => {
    set((state) => {
      const exists = state.pinnedSessionIds.includes(sessionId);
      const shouldPin = pinned !== undefined ? pinned : !exists;
      const pinnedSessionIds = shouldPin
        ? exists
          ? state.pinnedSessionIds
          : [sessionId, ...state.pinnedSessionIds]
        : state.pinnedSessionIds.filter((id) => id !== sessionId);
      return { pinnedSessionIds };
    });
  },

  stashSession: (sessionId) => {
    set((state) => {
      const stashedSessionIds = state.stashedSessionIds.includes(sessionId)
        ? state.stashedSessionIds
        : [sessionId, ...state.stashedSessionIds];
      const activeIsStashed = state.activeAgentSession?.summary.id === sessionId;
      return {
        stashedSessionIds,
        pinnedSessionIds: state.pinnedSessionIds.filter((id) => id !== sessionId),
        selectedSessionIds: state.selectedSessionIds.filter((id) => id !== sessionId),
        activeAgentSession: activeIsStashed ? null : state.activeAgentSession,
      };
    });
  },

  unstashSession: (sessionId) => {
    set((state) => ({
      stashedSessionIds: state.stashedSessionIds.filter((id) => id !== sessionId),
    }));
    void get().selectAgentSession(sessionId);
  },

  reopenLastStashed: () => {
    const stashed = get().stashedSessionIds;
    if (stashed.length === 0) return;
    const [latest, ...rest] = stashed;
    set({ stashedSessionIds: rest });
    void get().selectAgentSession(latest);
  },

  renameSession: (sessionId, title) => {
    const trimmed = title.trim();
    if (!trimmed) return;
    set((state) => ({
      customSessionTitles: {
        ...state.customSessionTitles,
        [sessionId]: trimmed,
      },
    }));
  },

  deleteSession: (sessionId) => {
    set((state) => ({
      deletedSessionIds: state.deletedSessionIds.includes(sessionId)
        ? state.deletedSessionIds
        : [...state.deletedSessionIds, sessionId],
      pinnedSessionIds: state.pinnedSessionIds.filter((id) => id !== sessionId),
      stashedSessionIds: state.stashedSessionIds.filter((id) => id !== sessionId),
      selectedSessionIds: state.selectedSessionIds.filter((id) => id !== sessionId),
      sessionGroups: state.sessionGroups.map((g) => ({
        ...g,
        sessionIds: g.sessionIds.filter((id) => id !== sessionId),
      })),
      activeAgentSession:
        state.activeAgentSession?.summary.id === sessionId ? null : state.activeAgentSession,
    }));
  },

  deleteSessions: (sessionIds) => {
    const toDelete = new Set(sessionIds);
    set((state) => ({
      deletedSessionIds: Array.from(new Set([...state.deletedSessionIds, ...sessionIds])),
      pinnedSessionIds: state.pinnedSessionIds.filter((id) => !toDelete.has(id)),
      stashedSessionIds: state.stashedSessionIds.filter((id) => !toDelete.has(id)),
      selectedSessionIds: [],
      sessionGroups: state.sessionGroups.map((g) => ({
        ...g,
        sessionIds: g.sessionIds.filter((id) => !toDelete.has(id)),
      })),
      activeAgentSession:
        state.activeAgentSession && toDelete.has(state.activeAgentSession.summary.id)
          ? null
          : state.activeAgentSession,
    }));
  },

  handoffSession: async (sessionId) => {
    const source = get().agentSessions.find((s) => s.id === sessionId);
    const providerId = source?.providerId ?? get().activeProviderId;
    const baseTitle = source ? get().getEffectiveSessionTitle(source) : 'Session';
    await get().createAgentSession(providerId, `${baseTitle} (Handoff)`);
    const createdId = get().activeAgentSession?.summary.id;
    if (createdId) {
      set((state) => ({
        sessionMeta: {
          ...state.sessionMeta,
          [createdId]: {
            ...state.sessionMeta[createdId],
            creatorSessionId: sessionId,
          },
        },
      }));
    }
  },

  createGroup: (name, initialSessionIds = []) => {
    const id = `grp-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
    const trimmed = name.trim() || 'New Group';
    const initialSet = new Set(initialSessionIds);
    set((state) => ({
      sessionGroups: [
        ...state.sessionGroups.map((g) => ({
          ...g,
          sessionIds: g.sessionIds.filter((sid) => !initialSet.has(sid)),
        })),
        { id, name: trimmed, collapsed: false, sessionIds: [...initialSessionIds] },
      ],
    }));
    return id;
  },

  renameGroup: (groupId, name) => {
    const trimmed = name.trim();
    if (!trimmed) return;
    set((state) => ({
      sessionGroups: state.sessionGroups.map((g) =>
        g.id === groupId ? { ...g, name: trimmed } : g,
      ),
    }));
  },

  deleteGroup: (groupId) => {
    set((state) => ({
      sessionGroups: state.sessionGroups.filter((g) => g.id !== groupId),
      collapsedGroupIds: state.collapsedGroupIds.filter((id) => id !== groupId),
    }));
  },

  toggleGroupCollapsed: (groupId) => {
    set((state) => {
      const exists = state.collapsedGroupIds.includes(groupId);
      return {
        collapsedGroupIds: exists
          ? state.collapsedGroupIds.filter((id) => id !== groupId)
          : [...state.collapsedGroupIds, groupId],
        sessionGroups: state.sessionGroups.map((g) =>
          g.id === groupId ? { ...g, collapsed: !g.collapsed } : g,
        ),
      };
    });
  },

  collapseAllGroups: () => {
    set((state) => {
      const allBucketKeys = [
        'bucket:today',
        'bucket:yesterday',
        'bucket:previous7Days',
        'bucket:previous30Days',
        'bucket:older',
        ...state.sessionGroups.map((g) => g.id),
      ];
      return {
        collapsedGroupIds: allBucketKeys,
        sessionGroups: state.sessionGroups.map((g) => ({ ...g, collapsed: true })),
        stashedSectionExpanded: false,
      };
    });
  },

  expandAllGroups: () => {
    set((state) => ({
      collapsedGroupIds: [],
      sessionGroups: state.sessionGroups.map((g) => ({ ...g, collapsed: false })),
    }));
  },

  moveSessionToGroup: (sessionId, groupId) => {
    set((state) => ({
      sessionGroups: state.sessionGroups.map((g) => {
        const filtered = g.sessionIds.filter((id) => id !== sessionId);
        if (g.id === groupId) {
          return { ...g, sessionIds: [...filtered, sessionId] };
        }
        return { ...g, sessionIds: filtered };
      }),
    }));
  },

  toggleStashedSection: () =>
    set((state) => ({ stashedSectionExpanded: !state.stashedSectionExpanded })),

  toggleSelectSession: (sessionId, multi = true) => {
    set((state) => {
      if (!multi) {
        return { selectedSessionIds: [sessionId] };
      }
      const exists = state.selectedSessionIds.includes(sessionId);
      return {
        selectedSessionIds: exists
          ? state.selectedSessionIds.filter((id) => id !== sessionId)
          : [...state.selectedSessionIds, sessionId],
      };
    });
  },

  clearSelectedSessions: () => set({ selectedSessionIds: [] }),

  setActiveProvider: (providerId, modelId) => {
    const merged = get().getMergedProviders();
    const provider = merged.find((p) => p.id === providerId);
    const resolvedModelId = modelId ?? provider?.models[0]?.id ?? `${providerId}/default`;
    set({
      activeProviderId: providerId,
      activeModelId: resolvedModelId,
    });
    broadcastUiSync({
      activeProviderId: providerId,
      activeModelId: resolvedModelId,
    });
  },

  setProviderPermission: (providerId, level) => {
    const next = {
      ...get().providerPermissions,
      [providerId]: level,
    };
    writeStorageJSON(STORAGE_KEYS.providerPermissions, next);
    set({ providerPermissions: next });
    broadcastUiSync({ providerPermissions: next });

    if (get().connected) {
      const wireLevel = toDaemonPermissionLevel(providerId, level);
      void get()
        .client.permissionsSetProvider(providerId, wireLevel)
        .then((res) => {
          if (res?.permissions) {
            get().applyDaemonPermissions(res.permissions);
          }
        })
        .catch(() => {
          // Graceful local fallback when offline or connected to v1 daemon.
        });
    }
  },

  setSubagentPermissionPolicy: (policy) => {
    writeStorageString(STORAGE_KEYS.subagentPermissionPolicy, policy);
    set({ subagentPermissionPolicy: policy });
    broadcastUiSync({ subagentPermissionPolicy: policy });

    if (get().connected) {
      const wireLevel = toDaemonPermissionLevel('subagent', policy);
      void get()
        .client.permissionsSetProvider('subagent', wireLevel)
        .then((res) => {
          if (res?.permissions) {
            get().applyDaemonPermissions(res.permissions);
          }
        })
        .catch(() => {});
    }
  },

  resetAllPermissions: () => {
    const defaults = { ...PROVIDER_DEFAULT_PERMISSIONS };
    writeStorageJSON(STORAGE_KEYS.providerPermissions, defaults);
    writeStorageString(STORAGE_KEYS.subagentPermissionPolicy, 'mcpOnly');
    set({
      providerPermissions: defaults,
      subagentPermissionPolicy: 'mcpOnly',
    });
    broadcastUiSync({
      providerPermissions: defaults,
      subagentPermissionPolicy: 'mcpOnly',
    });

    if (get().connected) {
      void get()
        .client.permissionsResetAll()
        .then((res) => {
          if (res?.permissions) {
            get().applyDaemonPermissions(res.permissions);
          }
        })
        .catch(() => {
          // Graceful local fallback when offline or connected to v1 daemon.
        });
    }
  },

  toggleCodeMapPause: () => {
    const willPause = get().codeMapState.status !== 'paused';
    set((state) => {
      const cur = state.codeMapState;
      if (!willPause) {
        return {
          codeMapState: {
            ...cur,
            status: cur.totalFiles > 0 && cur.indexedFiles >= cur.totalFiles ? 'ready' : 'indexing',
          },
        };
      }
      return {
        codeMapState: {
          ...cur,
          status: 'paused',
        },
      };
    });

    if (get().connected && get().workspace) {
      const rpc = willPause ? get().client.codemapPause() : get().client.codemapResume();
      void rpc
        .then((res) => {
          if (res?.roots) {
            set({ codeMapState: mapCodeMapRootsToState(res.roots) });
          }
        })
        .catch(() => {});
    }
  },

  retryCodeMapIndex: () => {
    const fileCount = get().tree.filter((e) => !e.isDirectory).length;
    set({
      codeMapState: {
        status: fileCount > 0 ? 'ready' : 'idle',
        progress: fileCount > 0 ? 1 : 0,
        indexedFiles: fileCount,
        totalFiles: fileCount,
        errorMessage: null,
      },
    });

    if (get().connected && get().workspace) {
      void get()
        .client.codemapRetry()
        .then((res) => {
          if (res?.roots) {
            set({ codeMapState: mapCodeMapRootsToState(res.roots) });
          }
        })
        .catch(() => {});
    }
  },

  toggleMcpRunning: () => {
    get().setMcpRunning(!get().mcpState.running);
  },

  setMcpRunning: (running) => {
    set((state) => ({
      mcpState: {
        ...state.mcpState,
        running,
      },
      mcpEvents: [
        {
          id: `mcp-evt-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
          timestampISO: new Date().toISOString(),
          kind: 'server' as const,
          source: 'MCP Server',
          message: running ? 'MCP server listening on local transport' : 'MCP server paused by user',
        },
        ...state.mcpEvents,
      ].slice(0, 50),
    }));
    broadcastUiSync({ mcpRunning: running });

    if (get().connected) {
      const rpc = running ? get().client.mcpStart() : get().client.mcpStop();
      void rpc
        .then((status) => {
          set((state) => ({
            mcpState: mapDaemonMcpStatusToState(status),
            mcpEnabledToolsCount:
              typeof status.toolCount === 'number' ? status.toolCount : state.mcpEnabledToolsCount,
          }));
        })
        .catch(() => {});
    }
  },

  setMcpAutoStart: (enabled) => {
    writeStorageJSON(STORAGE_KEYS.mcpAutoStart, enabled);
    set({ mcpAutoStart: enabled });
    broadcastUiSync({ mcpAutoStart: enabled });
  },

  setMcpUseModelPresets: (enabled) => {
    writeStorageJSON(STORAGE_KEYS.mcpUseModelPresets, enabled);
    set({ mcpUseModelPresets: enabled });
    broadcastUiSync({ mcpUseModelPresets: enabled });
  },

  setMcpOraclePresetId: (presetId) => {
    writeStorageJSON(STORAGE_KEYS.mcpOraclePresetId, presetId);
    set({ mcpOraclePresetId: presetId });
    broadcastUiSync({ mcpOraclePresetId: presetId });
  },

  setMcpFallbackOracleModel: (modelKey) => {
    writeStorageJSON(STORAGE_KEYS.mcpFallbackOracleModel, modelKey);
    set({ mcpFallbackOracleModel: modelKey });
    broadcastUiSync({ mcpFallbackOracleModel: modelKey });
  },

  appendMcpEvent: (event) => {
    set((state) => ({
      mcpEvents: [
        {
          ...event,
          id: `mcp-evt-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
          timestampISO: new Date().toISOString(),
        },
        ...state.mcpEvents,
      ].slice(0, 50),
    }));
  },

  openModal: (modal, settingsTab) => {
    if (modal === 'settings' && isTauriRuntime()) {
      const requestedTab = settingsTab ?? 'overview';
      set({
        activeModal: null,
        settingsInitialTab: requestedTab,
      });
      void invoke('open_settings_window', { tab: requestedTab }).catch(() => {
        set({
          activeModal: 'settings',
          settingsInitialTab: requestedTab,
        });
      });
      return;
    }
    set((state) => ({
      activeModal: modal,
      settingsInitialTab: settingsTab ?? state.settingsInitialTab,
    }));
  },

  closeModal: () => set({ activeModal: null }),

  applyUiSyncPatch: (message) => {
    if (!message || message.senderId === UI_SYNC_SENDER_ID || !message.patch) {
      return;
    }
    const { patch } = message;
    set((state) => {
      const next: Partial<WorkbenchState> = {};
      if (patch.appearanceMode !== undefined) {
        next.appearanceMode = patch.appearanceMode;
      }
      if (patch.fontScale !== undefined) {
        next.fontScale = patch.fontScale;
      }
      if (patch.useNativeTitlebar !== undefined) {
        next.useNativeTitlebar = patch.useNativeTitlebar;
      }
      if (patch.providerPermissions !== undefined) {
        next.providerPermissions = patch.providerPermissions;
      }
      if (patch.subagentPermissionPolicy !== undefined) {
        next.subagentPermissionPolicy = patch.subagentPermissionPolicy;
      }
      if (patch.workspaceColorId !== undefined) {
        next.workspaceColorId = patch.workspaceColorId;
      }
      if (patch.workspaceColorsByPath !== undefined) {
        next.workspaceColorsByPath = patch.workspaceColorsByPath;
      }
      if (patch.recentWorkspaces !== undefined) {
        next.recentWorkspaces = patch.recentWorkspaces;
      }
      if (patch.settings !== undefined) {
        next.settings = patch.settings;
        next.exportFormat = patch.settings.defaultExportFormat;
      }
      if (patch.credentials !== undefined) {
        next.credentials = patch.credentials;
      }
      if (patch.activeProviderId !== undefined) {
        next.activeProviderId = patch.activeProviderId;
      }
      if (patch.activeModelId !== undefined) {
        next.activeModelId = patch.activeModelId;
      }
      if (patch.mcpRunning !== undefined && patch.mcpRunning !== state.mcpState.running) {
        next.mcpState = {
          ...state.mcpState,
          running: patch.mcpRunning,
        };
      }
      if (patch.mcpAutoStart !== undefined) {
        next.mcpAutoStart = patch.mcpAutoStart;
      }
      if (patch.mcpUseModelPresets !== undefined) {
        next.mcpUseModelPresets = patch.mcpUseModelPresets;
      }
      if (patch.mcpOraclePresetId !== undefined) {
        next.mcpOraclePresetId = patch.mcpOraclePresetId;
      }
      if (patch.mcpFallbackOracleModel !== undefined) {
        next.mcpFallbackOracleModel = patch.mcpFallbackOracleModel;
      }
      return next;
    });
  },

  setNavigationHudScope: (scope) => set({ navigationHudScope: scope }),
  setUseNativeTitlebar: (enabled) => {
    writeStorageJSON(STORAGE_KEYS.useNativeTitlebar, enabled);
    set({ useNativeTitlebar: enabled });
    broadcastUiSync({ useNativeTitlebar: enabled });
  },
  setOraclePopoverOpen: (open) => set({ oraclePopoverOpen: open }),
  setMonitorPopoverOpen: (open) => set({ monitorPopoverOpen: open }),
  focusComposer: () => set((state) => ({ composerFocusNonce: state.composerFocusNonce + 1 })),
  triggerRenameTitle: () => set((state) => ({ renameTitleNonce: state.renameTitleNonce + 1 })),

  showTitleCopiedNotice: (notice) => {
    if (copiedNoticeTimeout) {
      clearTimeout(copiedNoticeTimeout);
      copiedNoticeTimeout = null;
    }
    set({ titleCopiedNotice: notice });
    if (notice) {
      copiedNoticeTimeout = setTimeout(() => {
        set({ titleCopiedNotice: null });
        copiedNoticeTimeout = null;
      }, 1500);
    }
  },

  clearError: () => set({ error: null }),

  getMergedProviders: () => {
    const daemonProviders = get().hello?.providers ?? [];
    const daemonMap = new Map(daemonProviders.map((p) => [p.id.toLowerCase(), p]));

    const mapDaemonModels = (
      live: DaemonProviderDescriptor,
      fallback: ProviderModelOption[],
    ): ProviderModelOption[] => {
      if (!live.models || live.models.length === 0) return fallback;
      return live.models.map((m) => ({
        id: m.id,
        displayName: m.displayName || m.id,
        thoughtLevel: m.thinkingLevels?.[0],
        description: m.description ?? null,
        isDefault: m.isDefault,
        thinkingLevels: m.thinkingLevels,
        contextWindow: m.contextWindow ?? null,
      }));
    };

    const resolveStatusDetail = (live: DaemonProviderDescriptor): string => {
      if (live.statusDetail && live.statusDetail.trim().length > 0) {
        return live.statusDetail;
      }
      if (live.available && live.executablePath) {
        return `Ready · ${live.executablePath}`;
      }
      if (live.available) {
        return `Connected via daemon (${live.kind.toUpperCase()})`;
      }
      return `Not detected on PATH (${live.kind.toUpperCase()})`;
    };

    const merged: ProviderCatalogEntry[] = CANONICAL_AGENT_PROVIDERS.map((entry) => {
      const live = daemonMap.get(entry.id);
      if (!live) return entry;
      const displayName =
        entry.id === 'pi' && live.displayName.toLowerCase() === 'pi'
          ? entry.displayName
          : live.displayName || entry.displayName;
      const permissionLevel = live.permissionLevel
        ? fromDaemonPermissionLevel(entry.id, live.permissionLevel)
        : null;
      return {
        ...entry,
        displayName,
        available: live.available,
        executablePath: live.executablePath ?? null,
        permissionLevel,
        statusDetail: resolveStatusDetail(live),
        models: mapDaemonModels(live, entry.models),
        supportsThinkingLevel:
          live.supportsThinkingLevel !== undefined
            ? live.supportsThinkingLevel
            : entry.supportsThinkingLevel,
        supportsSteer:
          live.supportsSteer !== undefined ? live.supportsSteer : entry.supportsSteer,
        supportsCompact:
          live.supportsCompact !== undefined ? live.supportsCompact : entry.supportsCompact,
      };
    });

    // Include any extra daemon-reported providers not in canonical list
    for (const live of daemonProviders) {
      if (!merged.some((m) => m.id === live.id.toLowerCase())) {
        const lowerId = live.id.toLowerCase();
        const permissionLevel = live.permissionLevel
          ? fromDaemonPermissionLevel(lowerId, live.permissionLevel)
          : null;
        merged.push({
          id: live.id,
          displayName: live.displayName,
          shortBadge: live.displayName.slice(0, 10),
          kind: (live.kind === 'rpc' || live.kind === 'acp' || live.kind === 'http'
            ? live.kind
            : 'cli'),
          available: live.available,
          executablePath: live.executablePath ?? null,
          permissionLevel,
          statusDetail:
            live.statusDetail && live.statusDetail.trim().length > 0
              ? live.statusDetail
              : live.available
                ? 'Available via daemon'
                : 'Not configured',
          defaultPermission: permissionLevel ?? 'default',
          permissionOptions: [
            { id: 'default', label: 'Default', description: 'Standard permission prompting' },
          ],
          models: mapDaemonModels(live, [
            { id: `${live.id}/default`, displayName: `${live.displayName} Default` },
          ]),
          supportsThinkingLevel: live.supportsThinkingLevel,
          supportsSteer: live.supportsSteer,
          supportsCompact: live.supportsCompact,
        });
      }
    }

    return merged;
  },

  getEffectiveSessionTitle: (session) => {
    return get().customSessionTitles[session.id] ?? session.title;
  },

  getAllRootPaths: () => {
    const base = get().workspace?.rootPaths ?? [];
    const extras = get().extraRootPaths.filter((p) => !base.includes(p));
    return [...base, ...extras];
  },
}));
