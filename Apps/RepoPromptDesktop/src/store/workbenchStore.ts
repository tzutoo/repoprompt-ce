import { create } from 'zustand';
import {
  DaemonClient,
  DaemonHelloResponse,
  DaemonPromptExportResponse,
  DaemonSearchMatch,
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

  setClient: (client) => set({ client }),

  connect: async () => {
    try {
      const hello = await get().client.hello();
      set({ connected: true, hello, error: null });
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
}));
