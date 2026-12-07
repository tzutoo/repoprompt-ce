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

export interface DaemonProviderDescriptor {
  id: string;
  displayName: string;
  kind: string;
  available: boolean;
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
}

export class DaemonClient {
  constructor(private readonly transport: DaemonTransport = new TauriDaemonTransport()) {}

  hello(): Promise<DaemonHelloResponse> {
    return this.transport.call<DaemonHelloResponse>('daemon.hello', {
      clientProtocolVersion: DAEMON_PROTOCOL_VERSION,
    });
  }

  respondInteraction(interactionId: string, decision: unknown): Promise<void> {
    return invoke<void>('daemon_respond_interaction', {
      interactionId,
      decision,
    });
  }

  connectionInfo(): Promise<DaemonConnectionInfo> {
    return invoke<DaemonConnectionInfo>('daemon_connection_info');
  }

  windowPlatformChromeInfo(): Promise<WindowChromeInfo> {
    return invoke<WindowChromeInfo>('window_platform_chrome_info');
  }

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

  readFile(path: string): Promise<{ path: string; content: string }> {
    return this.transport.call('workspace.read_file', { path });
  }

  setSelection(paths: string[]): Promise<{ paths: string[] }> {
    return this.transport.call('selection.set', { paths });
  }

  setPrompt(text: string): Promise<{ text: string }> {
    return this.transport.call('prompt.set', { text });
  }

  exportPrompt(format: 'xml' | 'markdown' = 'xml'): Promise<DaemonPromptExportResponse> {
    return this.transport.call('prompt.export', { format });
  }

  vcsStatus(): Promise<DaemonVCSStatusResponse> {
    return this.transport.call('vcs.status');
  }

  listAgentSessions(): Promise<{ sessions: DaemonAgentSessionSummary[] }> {
    return this.transport.call('agent.list_sessions');
  }

  createAgentSession(providerId: string, title?: string): Promise<DaemonAgentSessionDetail> {
    return this.transport.call('agent.create_session', { providerId, ...(title ? { title } : {}) });
  }

  getAgentSession(sessionId: string): Promise<DaemonAgentSessionDetail> {
    return this.transport.call('agent.get_session', { sessionId });
  }

  sendAgentMessage(sessionId: string, text: string): Promise<DaemonAgentSessionDetail> {
    return this.transport.call('agent.send_message', { sessionId, text });
  }

  stopAgentSession(sessionId: string): Promise<DaemonAgentSessionDetail> {
    return this.transport.call('agent.stop_session', { sessionId });
  }

  listOverseerLinks(): Promise<{ links: DaemonOverseerLink[] }> {
    return this.transport.call('overseer.list_links');
  }

  createOverseerLink(overseerSessionId: string, targetSessionId: string): Promise<DaemonOverseerLink> {
    return this.transport.call('overseer.create_link', { overseerSessionId, targetSessionId });
  }

  revokeOverseerLink(linkId: string): Promise<DaemonOverseerLink> {
    return this.transport.call('overseer.revoke_link', { linkId });
  }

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
}
