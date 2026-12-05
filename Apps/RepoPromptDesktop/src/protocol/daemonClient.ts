import { invoke } from '@tauri-apps/api/core';

export const DAEMON_PROTOCOL_VERSION = 1;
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
    return this.transport.call<DaemonHelloResponse>('daemon.hello');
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
}
