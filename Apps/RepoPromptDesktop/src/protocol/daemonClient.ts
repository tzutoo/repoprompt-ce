import { invoke } from '@tauri-apps/api/core';

export const DAEMON_PROTOCOL_VERSION = 2;
export const MIN_COMPATIBLE_PROTOCOL_VERSION = 1;

export interface DaemonRPCError {
  code: string;
  message: string;
}

export interface DaemonRPCResponse<T = unknown> {
  id: string;
  ok: boolean;
  result?: T;
  error?: DaemonRPCError;
}

export interface DaemonEventFrame<T = unknown> {
  seq: number;
  topic: string;
  sessionId?: string | null;
  workspaceId?: string | null;
  timestampISO8601: string;
  payload: T;
}

export interface DaemonInteractionRequestFrame<T = unknown> {
  interactionId: string;
  seq: number;
  kind: string;
  sessionId?: string | null;
  timeoutSeconds?: number | null;
  payload: T;
}

export interface DaemonInteractionResponseFrame<T = unknown> {
  interactionId: string;
  decision: T;
}

export interface DaemonConnectionInfo {
  connected: boolean;
  endpoint: string | null;
  buildVersion: string;
  pid: number | null;
  platform: string;
  lastSeenSeq: number;
}

export interface WindowChromeInfo {
  os: string;
  titlebarHeight: number;
  leadingInset: number;
  trailingInset: number;
  isFullscreen: boolean;
  usesOverlayTitlebar: boolean;
}

export interface DaemonProviderModelDescriptor {
  id: string;
  displayName: string;
  description?: string | null;
  isDefault?: boolean;
  supportsImages?: boolean;
  thinkingLevels?: string[];
  contextWindow?: number | null;
}

export interface DaemonProviderDescriptor {
  id: string;
  displayName: string;
  kind: string;
  available: boolean;
  executablePath?: string | null;
  permissionLevel?: string | null;
  supportsImages?: boolean;
  supportsThinkingLevel?: boolean;
  supportsSteer?: boolean;
  supportsCompact?: boolean;
  models?: DaemonProviderModelDescriptor[];
  statusDetail?: string | null;
}

export interface DaemonHelloResponse {
  protocolVersion: number;
  daemonBuildVersion: string;
  pid: number;
  profile: string;
  platform: string;
  activeRunCount: number;
  capabilities: string[];
  providers: DaemonProviderDescriptor[];
  daemonInstanceId?: string | null;
}

export interface DaemonWorkspaceSummary {
  id: string;
  name: string;
  rootPaths: string[];
  selectedPaths: string[];
  promptLength: number;
}

export interface DaemonTreeEntry {
  relativePath: string;
  name: string;
  isDirectory: boolean;
  sizeBytes: number;
  estimatedTokens: number;
}

export interface DaemonSearchMatch {
  relativePath: string;
  lineNumber: number | null;
  preview: string;
}

export interface DaemonPromptExportResponse {
  format: string;
  selectedFileCount: number;
  totalEstimatedTokens: number;
  renderedText: string;
}

export interface DaemonVCSStatusEntry {
  status: string;
  path: string;
}

export interface DaemonVCSStatusResponse {
  isGitRepo: boolean;
  branch: string | null;
  clean: boolean;
  entries: DaemonVCSStatusEntry[];
}

export interface DaemonAgentTranscriptEntry {
  id: string;
  role: string;
  text: string;
  timestampISO8601: string;
}

export interface DaemonAgentSessionSummary {
  id: string;
  title: string;
  providerId: string;
  workspaceId: string | null;
  status: string;
  messageCount: number;
}

export interface DaemonAgentSessionDetail {
  summary: DaemonAgentSessionSummary;
  messages: DaemonAgentTranscriptEntry[];
}

export interface DaemonOverseerLink {
  id: string;
  overseerSessionId: string;
  targetSessionId: string;
  active: boolean;
}

export interface DaemonCredentialStatus {
  id: string;
  label: string;
  configured: boolean;
  source: string;
}

export interface DaemonSettingsSnapshot {
  defaultExportFormat: 'xml' | 'markdown';
  autoApproveSafeReads: boolean;
  backgroundDaemonMode: boolean;
}

export type DaemonPermissionsMap = Record<string, string>;

export interface DaemonPermissionsResponse {
  permissions: DaemonPermissionsMap;
}

export interface DaemonProvidersResponse {
  providers: DaemonProviderDescriptor[];
}

export interface DaemonCodeMapRootStatus {
  rootPath: string;
  state: 'idle' | 'indexing' | 'ready' | 'paused' | 'error' | string;
  indexedFiles: number;
  totalSupportedFiles: number;
  paused: boolean;
  lastError?: string | null;
}

export interface DaemonCodeMapStatusResponse {
  roots: DaemonCodeMapRootStatus[];
}

export interface DaemonCodeMapFileStructure {
  path: string;
  language: string;
  apiDescription: string;
  definedTypeNames: string[];
  tokenCount: number;
}

export interface DaemonCodeMapStructureResponse {
  structures: DaemonCodeMapFileStructure[];
}

export interface DaemonVCSBranchesResponse {
  rootPath: string;
  current: string | null;
  branches: string[];
}

export interface DaemonVCSDiffOptions {
  scope?: 'all' | 'selected' | 'none';
  compareRef?: string;
  staged?: boolean;
  workspaceId?: string;
  rootPath?: string;
}

export interface DaemonVCSDiffResponse {
  rootPath: string;
  diff: string;
}

export interface DaemonVCSWorktreeEntry {
  path: string;
  head: string | null;
  branch: string | null;
  label: string;
}

export interface DaemonVCSWorktreesResponse {
  rootPath: string;
  worktrees: DaemonVCSWorktreeEntry[];
}

export interface DaemonLineSlice {
  startLine: number;
  endLine: number;
}

export type DaemonSelectionMode = 'full' | 'slice' | 'codemap' | 'auto_map';

export interface DaemonSelectionEntry {
  path: string;
  mode: DaemonSelectionMode;
  slices: DaemonLineSlice[];
}

export interface DaemonSelectionResponse {
  paths: string[];
  entries?: DaemonSelectionEntry[];
}

export interface DaemonSelectionFileMetric {
  path: string;
  mode: DaemonSelectionMode;
  tokens: number;
  fullTokens: number;
  sliceCount: number;
}

export interface DaemonSelectionMetricsResponse {
  totalTokens: number;
  fileTokens: number;
  codemapTokens: number;
  promptTokens: number;
  gitDiffTokens: number;
  fullCount: number;
  sliceCount: number;
  codemapCount: number;
  files: DaemonSelectionFileMetric[];
}

export interface DaemonMCPClientRegistration {
  pid: number;
  clientName: string;
  runId?: string | null;
}

export interface DaemonMCPStatusResponse {
  running: boolean;
  endpoint: string;
  activeClientCount: number;
  clients: DaemonMCPClientRegistration[];
  toolCount: number;
}

export interface DaemonMCPToolPolicyEntry {
  name: string;
  enabled: boolean;
  policy: 'allow' | 'ask' | 'deny';
}

export interface DaemonMCPToolsListResponse {
  tools: DaemonMCPToolPolicyEntry[];
}

export interface DaemonAgentSendMessageOptions {
  model?: string;
  thinkingLevel?: string;
  attachments?: string[];
  permissionLevel?: string;
  steer?: boolean;
}

export interface DaemonAgentCommandDescriptor {
  name: string;
  description?: string | null;
  source?: string | null;
}

export interface DaemonAgentCommandsResponse {
  commands: DaemonAgentCommandDescriptor[];
}

export interface DaemonOracleSendRequest {
  providerId: string;
  prompt: string;
  model?: string;
  systemPrompt?: string;
  laneId?: string;
}

export interface DaemonOracleSendResponse {
  laneId: string;
  providerId: string;
  text: string;
}

export interface DaemonInteractionResponseAck {
  interactionId: string;
  accepted: boolean;
  reason?: string | null;
}

export type UpgradeDecision =
  | { kind: 'compatibleReuse' }
  | { kind: 'restartForUpgrade' }
  | { kind: 'deferUpgradeActiveRuns'; activeRunCount: number }
  | { kind: 'incompatibleProtocol'; clientVersion: number; daemonVersion: number };

export function evaluateUpgradeDecision(
  hello: DaemonHelloResponse,
  expectedBuildVersion: string,
): UpgradeDecision {
  if (
    hello.protocolVersion < MIN_COMPATIBLE_PROTOCOL_VERSION ||
    hello.protocolVersion > DAEMON_PROTOCOL_VERSION
  ) {
    return {
      kind: 'incompatibleProtocol',
      clientVersion: DAEMON_PROTOCOL_VERSION,
      daemonVersion: hello.protocolVersion,
    };
  }
  if (hello.daemonBuildVersion === expectedBuildVersion) {
    return { kind: 'compatibleReuse' };
  }
  if (hello.activeRunCount === 0) {
    return { kind: 'restartForUpgrade' };
  }
  return { kind: 'deferUpgradeActiveRuns', activeRunCount: hello.activeRunCount };
}

export interface DaemonTransport {
  call<T>(method: string, params?: Record<string, unknown>): Promise<T>;
  respondInteraction?(interactionId: string, decision: unknown): Promise<void>;
}

export class TauriDaemonTransport implements DaemonTransport {
  async call<T>(method: string, params?: Record<string, unknown>): Promise<T> {
    const response = await invoke<DaemonRPCResponse<T>>('daemon_rpc', {
      method,
      params: params ?? null,
    });
    if (!response.ok || response.result === undefined) {
      throw new Error(response.error?.message ?? `Daemon RPC failed: ${method}`);
    }
    return response.result;
  }

  async respondInteraction(interactionId: string, decision: unknown): Promise<void> {
    await invoke<void>('daemon_respond_interaction', {
      interactionId,
      decision,
    });
  }
}

export class DaemonClient {
  constructor(private readonly transport: DaemonTransport = new TauriDaemonTransport()) {}

  hello(): Promise<DaemonHelloResponse> {
    return this.transport.call<DaemonHelloResponse>('daemon.hello', {
      clientProtocolVersion: DAEMON_PROTOCOL_VERSION,
    });
  }

  respondInteraction(interactionId: string, decision: unknown): Promise<void> {
    if (typeof this.transport.respondInteraction === 'function') {
      return this.transport.respondInteraction(interactionId, decision);
    }
    return this.transport
      .call<DaemonInteractionResponseAck>('interaction_response', {
        interactionId,
        decision,
      })
      .then(() => undefined);
  }

  connectionInfo(): Promise<DaemonConnectionInfo> {
    return invoke<DaemonConnectionInfo>('daemon_connection_info');
  }

  windowPlatformChromeInfo(): Promise<WindowChromeInfo> {
    return invoke<WindowChromeInfo>('window_platform_chrome_info');
  }

  // ---- Providers & Permissions ----

  providersStatus(): Promise<DaemonProvidersResponse> {
    return this.transport.call<DaemonProvidersResponse>('providers.status');
  }

  providersRefresh(): Promise<DaemonProvidersResponse> {
    return this.transport.call<DaemonProvidersResponse>('providers.refresh');
  }

  permissionsGetAll(): Promise<DaemonPermissionsResponse> {
    return this.transport.call<DaemonPermissionsResponse>('permissions.get_all');
  }

  permissionsSetProvider(providerId: string, level: string): Promise<DaemonPermissionsResponse> {
    return this.transport.call<DaemonPermissionsResponse>('permissions.set_provider', {
      providerId,
      level,
    });
  }

  permissionsResetAll(): Promise<DaemonPermissionsResponse> {
    return this.transport.call<DaemonPermissionsResponse>('permissions.reset_all');
  }

  // ---- Workspace, Filesystem & Selection ----

  openWorkspace(path: string): Promise<DaemonWorkspaceSummary> {
    return this.transport.call<DaemonWorkspaceSummary>('workspace.open', { path });
  }

  getTree(maxEntries = 2000): Promise<{ rootPath: string; entries: DaemonTreeEntry[] }> {
    return this.transport.call('workspace.tree', { maxEntries });
  }

  search(
    query: string,
    mode: 'path' | 'content' | 'both' = 'both',
    maxResults = 100,
  ): Promise<{ matches: DaemonSearchMatch[] }> {
    return this.transport.call('workspace.search', { query, mode, maxResults });
  }

  readFile(path: string): Promise<{ path: string; content: string; totalLines?: number; tokens?: number }> {
    return this.transport.call('workspace.read_file', { path });
  }

  setSelection(paths: string[]): Promise<DaemonSelectionResponse> {
    return this.transport.call('selection.set', { paths });
  }

  selectionMetrics(workspaceId?: string): Promise<DaemonSelectionMetricsResponse> {
    return this.transport.call<DaemonSelectionMetricsResponse>(
      'selection.metrics',
      workspaceId ? { workspaceId } : undefined,
    );
  }

  selectionSetSlices(
    path: string,
    slices: DaemonLineSlice[],
    workspaceId?: string,
  ): Promise<DaemonSelectionResponse> {
    return this.transport.call<DaemonSelectionResponse>('selection.set_slices', {
      path,
      slices,
      ...(workspaceId ? { workspaceId } : {}),
    });
  }

  selectionSetMode(
    path: string,
    mode: DaemonSelectionMode,
    workspaceId?: string,
  ): Promise<DaemonSelectionResponse> {
    return this.transport.call<DaemonSelectionResponse>('selection.set_mode', {
      path,
      mode,
      ...(workspaceId ? { workspaceId } : {}),
    });
  }

  // ---- CodeMap ----

  codemapStatus(workspaceId?: string): Promise<DaemonCodeMapStatusResponse> {
    return this.transport.call<DaemonCodeMapStatusResponse>(
      'codemap.status',
      workspaceId ? { workspaceId } : undefined,
    );
  }

  codemapPause(workspaceId?: string): Promise<DaemonCodeMapStatusResponse> {
    return this.transport.call<DaemonCodeMapStatusResponse>(
      'codemap.pause',
      workspaceId ? { workspaceId } : undefined,
    );
  }

  codemapResume(workspaceId?: string): Promise<DaemonCodeMapStatusResponse> {
    return this.transport.call<DaemonCodeMapStatusResponse>(
      'codemap.resume',
      workspaceId ? { workspaceId } : undefined,
    );
  }

  codemapRetry(workspaceId?: string): Promise<DaemonCodeMapStatusResponse> {
    return this.transport.call<DaemonCodeMapStatusResponse>(
      'codemap.retry',
      workspaceId ? { workspaceId } : undefined,
    );
  }

  codemapGetStructure(
    path?: string | string[],
    workspaceId?: string,
  ): Promise<DaemonCodeMapStructureResponse> {
    const params: Record<string, unknown> = {};
    if (typeof path === 'string' && path.length > 0) {
      params.path = path;
    } else if (Array.isArray(path) && path.length > 0) {
      params.paths = path;
    }
    if (workspaceId) {
      params.workspaceId = workspaceId;
    }
    return this.transport.call<DaemonCodeMapStructureResponse>(
      'codemap.get_structure',
      Object.keys(params).length > 0 ? params : undefined,
    );
  }

  // ---- Prompt & Export ----

  setPrompt(text: string): Promise<{ text: string; tokens?: number }> {
    return this.transport.call('prompt.set', { text });
  }

  exportPrompt(format: 'xml' | 'markdown' = 'xml'): Promise<DaemonPromptExportResponse> {
    return this.transport.call('prompt.export', { format });
  }

  // ---- VCS / Git ----

  vcsStatus(): Promise<DaemonVCSStatusResponse> {
    return this.transport.call('vcs.status');
  }

  vcsBranches(options?: { workspaceId?: string; rootPath?: string }): Promise<DaemonVCSBranchesResponse> {
    return this.transport.call<DaemonVCSBranchesResponse>(
      'vcs.branches',
      options && (options.workspaceId || options.rootPath) ? options : undefined,
    );
  }

  vcsSwitchBranch(
    branch: string,
    options?: { create?: boolean; workspaceId?: string; rootPath?: string },
  ): Promise<DaemonVCSStatusResponse> {
    return this.transport.call<DaemonVCSStatusResponse>('vcs.switch_branch', {
      branch,
      ...(options?.create !== undefined ? { create: options.create } : {}),
      ...(options?.workspaceId ? { workspaceId: options.workspaceId } : {}),
      ...(options?.rootPath ? { rootPath: options.rootPath } : {}),
    });
  }

  vcsDiff(options?: DaemonVCSDiffOptions): Promise<DaemonVCSDiffResponse> {
    return this.transport.call<DaemonVCSDiffResponse>(
      'vcs.diff',
      options && Object.keys(options).length > 0 ? { ...options } : undefined,
    );
  }

  vcsWorktreesList(options?: { workspaceId?: string; rootPath?: string }): Promise<DaemonVCSWorktreesResponse> {
    return this.transport.call<DaemonVCSWorktreesResponse>(
      'vcs.worktrees.list',
      options && (options.workspaceId || options.rootPath) ? options : undefined,
    );
  }

  // ---- Agent Mode & Oracle ----

  listAgentSessions(): Promise<{ sessions: DaemonAgentSessionSummary[] }> {
    return this.transport.call('agent.list_sessions');
  }

  createAgentSession(
    providerId: string,
    title?: string,
    options?: { workspaceId?: string; model?: string; thinkingLevel?: string },
  ): Promise<DaemonAgentSessionDetail> {
    return this.transport.call('agent.create_session', {
      providerId,
      ...(title ? { title } : {}),
      ...(options?.workspaceId ? { workspaceId: options.workspaceId } : {}),
      ...(options?.model ? { model: options.model } : {}),
      ...(options?.thinkingLevel ? { thinkingLevel: options.thinkingLevel } : {}),
    });
  }

  getAgentSession(sessionId: string): Promise<DaemonAgentSessionDetail> {
    return this.transport.call('agent.get_session', { sessionId });
  }

  agentSendMessage(
    sessionId: string,
    text: string,
    options?: DaemonAgentSendMessageOptions,
  ): Promise<DaemonAgentSessionDetail> {
    const params: Record<string, unknown> = { sessionId, text };
    if (options?.model) params.model = options.model;
    if (options?.thinkingLevel) params.thinkingLevel = options.thinkingLevel;
    if (options?.attachments && options.attachments.length > 0) {
      params.attachments = options.attachments;
    }
    if (options?.permissionLevel) params.permissionLevel = options.permissionLevel;
    if (options?.steer !== undefined) params.steer = options.steer;
    return this.transport.call<DaemonAgentSessionDetail>('agent.send_message', params);
  }

  sendAgentMessage(
    sessionId: string,
    text: string,
    options?: DaemonAgentSendMessageOptions,
  ): Promise<DaemonAgentSessionDetail> {
    return this.agentSendMessage(sessionId, text, options);
  }

  stopAgentSession(sessionId: string): Promise<DaemonAgentSessionDetail> {
    return this.transport.call('agent.stop_session', { sessionId });
  }

  agentCompactSession(
    sessionId: string,
    instructions?: string,
  ): Promise<DaemonAgentSessionDetail> {
    return this.transport.call<DaemonAgentSessionDetail>('agent.compact_session', {
      sessionId,
      ...(instructions ? { instructions } : {}),
    });
  }

  agentCommandsList(
    sessionOrOptions?: string | { sessionId?: string; providerId?: string },
  ): Promise<DaemonAgentCommandsResponse> {
    if (!sessionOrOptions) {
      return this.transport.call<DaemonAgentCommandsResponse>('agent.commands.list');
    }
    if (typeof sessionOrOptions === 'string') {
      return this.transport.call<DaemonAgentCommandsResponse>('agent.commands.list', {
        sessionId: sessionOrOptions,
      });
    }
    const params: Record<string, unknown> = {};
    if (sessionOrOptions.sessionId) params.sessionId = sessionOrOptions.sessionId;
    if (sessionOrOptions.providerId) params.providerId = sessionOrOptions.providerId;
    return this.transport.call<DaemonAgentCommandsResponse>(
      'agent.commands.list',
      Object.keys(params).length > 0 ? params : undefined,
    );
  }

  agentSetPermissionLevel(
    providerId: string,
    level: string,
  ): Promise<DaemonPermissionsResponse> {
    return this.transport.call<DaemonPermissionsResponse>('agent.set_permission_level', {
      providerId,
      level,
    });
  }

  oracleSend(request: DaemonOracleSendRequest): Promise<DaemonOracleSendResponse> {
    const params: Record<string, unknown> = {
      providerId: request.providerId,
      prompt: request.prompt,
    };
    if (request.model) params.model = request.model;
    if (request.systemPrompt) params.systemPrompt = request.systemPrompt;
    if (request.laneId) params.laneId = request.laneId;
    return this.transport.call<DaemonOracleSendResponse>('oracle.send', params);
  }

  // ---- Overseer ----

  listOverseerLinks(): Promise<{ links: DaemonOverseerLink[] }> {
    return this.transport.call('overseer.list_links');
  }

  createOverseerLink(overseerSessionId: string, targetSessionId: string): Promise<DaemonOverseerLink> {
    return this.transport.call('overseer.create_link', { overseerSessionId, targetSessionId });
  }

  revokeOverseerLink(linkId: string): Promise<DaemonOverseerLink> {
    return this.transport.call('overseer.revoke_link', { linkId });
  }

  // ---- Settings, Credentials & MCP ----

  getSettings(): Promise<DaemonSettingsSnapshot> {
    return this.transport.call('settings.get');
  }

  updateSettings(patch: Partial<DaemonSettingsSnapshot>): Promise<DaemonSettingsSnapshot> {
    return this.transport.call('settings.update', patch);
  }

  credentialsStatus(): Promise<{ credentials: DaemonCredentialStatus[] }> {
    return this.transport.call('credentials.status');
  }

  setCredential(id: string, value: string): Promise<{ credentials: DaemonCredentialStatus[] }> {
    return this.transport.call('credentials.set', { id, value });
  }

  deleteCredential(id: string): Promise<{ credentials: DaemonCredentialStatus[] }> {
    return this.transport.call('credentials.delete', { id });
  }

  mcpStatus(): Promise<DaemonMCPStatusResponse> {
    return this.transport.call<DaemonMCPStatusResponse>('mcp.status');
  }

  mcpStart(): Promise<DaemonMCPStatusResponse> {
    return this.transport.call<DaemonMCPStatusResponse>('mcp.start');
  }

  mcpStop(): Promise<DaemonMCPStatusResponse> {
    return this.transport.call<DaemonMCPStatusResponse>('mcp.stop');
  }

  mcpToolsList(): Promise<DaemonMCPToolsListResponse> {
    return this.transport.call<DaemonMCPToolsListResponse>('mcp.tools.list');
  }

  mcpToolsSetPolicy(
    toolName: string,
    patch: { enabled?: boolean; policy?: 'allow' | 'ask' | 'deny' },
  ): Promise<DaemonMCPToolPolicyEntry> {
    return this.transport.call<DaemonMCPToolPolicyEntry>('mcp.tools.set_policy', {
      toolName,
      ...(patch.enabled !== undefined ? { enabled: patch.enabled } : {}),
      ...(patch.policy !== undefined ? { policy: patch.policy } : {}),
    });
  }
}
