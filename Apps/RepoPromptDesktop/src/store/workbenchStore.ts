import { create } from 'zustand';
import {
  DaemonAgentSessionDetail,
  DaemonAgentSessionSummary,
  DaemonClient,
  DaemonCredentialStatus,
  DaemonHelloResponse,
  DaemonOverseerLink,
  DaemonPromptExportResponse,
  DaemonSearchMatch,
  DaemonSettingsSnapshot,
  DaemonTreeEntry,
  DaemonVCSStatusResponse,
  DaemonWorkspaceSummary,
} from '../protocol/daemonClient';

export interface WorkbenchState {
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
  sendAgentMessage: (text: string) => Promise<void>;
  stopActiveAgentSession: () => Promise<void>;
  createOverseerLink: (overseerSessionId: string, targetSessionId: string) => Promise<void>;
  revokeOverseerLink: (linkId: string) => Promise<void>;
  updateSettings: (patch: Partial<DaemonSettingsSnapshot>) => Promise<void>;
  setCredential: (id: string, value: string) => Promise<void>;
  deleteCredential: (id: string) => Promise<void>;
}

export const useWorkbenchStore = create<WorkbenchState>((set, get) => ({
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

  setClient: (client) => set({ client }),

  connect: async () => {
    try {
      const hello = await get().client.hello();
      set({ connected: true, hello, error: null });
      await get().refreshAgentAndSettings();
    } catch (err) {
      set({ connected: false, error: err instanceof Error ? err.message : String(err) });
    }
  },

  openWorkspace: async (path) => {
    const client = get().client;
    try {
      const workspace = await client.openWorkspace(path);
      const [{ entries }, vcsStatus] = await Promise.all([
        client.getTree(),
        client.vcsStatus(),
      ]);
      set({
        workspace,
        tree: entries,
        vcsStatus,
        selectedPaths: workspace.selectedPaths,
        activeFilePath: null,
        activeFileContent: '',
        searchMatches: [],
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
      const [{ sessions }, { links }, settings, { credentials }] = await Promise.all([
        client.listAgentSessions(),
        client.listOverseerLinks(),
        client.getSettings(),
        client.credentialsStatus(),
      ]);
      set({
        agentSessions: sessions,
        overseerLinks: links,
        settings,
        exportFormat: settings.defaultExportFormat,
        credentials,
      });
    } catch {
      // Keep workbench usable if older daemon lacks Wave 2-3 namespaces.
    }
  },

  createAgentSession: async (providerId, title) => {
    try {
      const detail = await get().client.createAgentSession(providerId, title);
      const { sessions } = await get().client.listAgentSessions();
      set({ agentSessions: sessions, activeAgentSession: detail, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  selectAgentSession: async (sessionId) => {
    try {
      const detail = await get().client.getAgentSession(sessionId);
      set({ activeAgentSession: detail, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  sendAgentMessage: async (text) => {
    const active = get().activeAgentSession;
    if (!active || !text.trim()) return;
    try {
      const detail = await get().client.sendAgentMessage(active.summary.id, text);
      const { sessions } = await get().client.listAgentSessions();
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
      const { sessions } = await get().client.listAgentSessions();
      set({ activeAgentSession: detail, agentSessions: sessions, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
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
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  setCredential: async (id, value) => {
    try {
      const { credentials } = await get().client.setCredential(id, value);
      set({ credentials, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },

  deleteCredential: async (id) => {
    try {
      const { credentials } = await get().client.deleteCredential(id);
      set({ credentials, error: null });
    } catch (err) {
      set({ error: err instanceof Error ? err.message : String(err) });
    }
  },
}));
