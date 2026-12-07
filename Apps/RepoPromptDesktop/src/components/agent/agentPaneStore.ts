import { create } from 'zustand';
import {
  AgentInteractionDecision,
  AgentInteractionRequest,
  AgentToolCallItem,
  ComposerAttachment,
  SlashCommandItem,
  getDefaultThinkingLevel,
  validateAttachmentsForProvider,
} from './agentModels';

export interface ExecutionLocationState {
  mode: 'local' | 'worktree';
  branch?: string;
  label?: string;
  worktreePath?: string;
}

export interface WorktreeOption {
  id: string;
  branch: string;
  label: string;
  path: string;
}

export interface UserMessageOverlay {
  attachments?: ComposerAttachment[];
  fileTags?: string[];
  workflowName?: string | null;
  handoffFrom?: string | null;
}

export interface StreamingTurnOverlay {
  text: string;
  thinkingText?: string;
  thinkingElapsedMs?: number;
  thinkingStartedAtMs?: number;
}

export interface AgentPaneState {
  // Composer state
  draft: string;
  attachments: ComposerAttachment[];
  attachmentNotice: string | null;
  fileTags: string[];
  stagedSlashCommand: SlashCommandItem | null;
  daemonSlashCommands: SlashCommandItem[];

  // Per-provider model & thinking selections
  activeModelByProvider: Record<string, string>;
  thinkingLevelByProvider: Record<string, string>;

  // Floating status pills state
  executionLocation: ExecutionLocationState;
  availableWorktrees: WorktreeOption[];
  selectedWorkflowId: string | null;
  interviewEnabled: boolean;
  repromptEnabled: boolean;
  modelRouterEnabled: boolean;
  autoEffortEnabled: boolean;
  computerUseEnabled: boolean;
  autoEditEnabled: boolean;

  // Overseer monitor local controls
  overseerAutoWakeEnabled: boolean;
  overseerSnoozedUntilISO: string | null;
  overseerLastWakeISO: string | null;

  // Transcript expansion & v2-ready overlays
  expandedReplyIds: Record<string, boolean>;
  expandedToolIds: Record<string, boolean>;
  expandedThinkingIds: Record<string, boolean>;
  userMessageOverlays: Record<string, UserMessageOverlay>;
  toolItemsBySession: Record<string, AgentToolCallItem[]>;
  pendingInteractionsBySession: Record<string, AgentInteractionRequest[]>;
  resolvedInteractions: Record<string, AgentInteractionDecision>;
  streamingBySession: Record<string, StreamingTurnOverlay | null>;
  oracleStreamingByLane: Record<string, string>;

  // Actions
  setDraft: (draft: string) => void;
  addAttachments: (incoming: ComposerAttachment[], providerId: string) => void;
  removeAttachment: (id: string) => void;
  clearAttachmentNotice: () => void;
  addFileTag: (relativePath: string) => void;
  removeFileTag: (relativePath: string) => void;
  setStagedSlashCommand: (cmd: SlashCommandItem | null) => void;
  setDaemonSlashCommands: (commands: SlashCommandItem[]) => void;
  clearComposer: () => void;

  setActiveModelForProvider: (providerId: string, modelId: string) => void;
  setThinkingLevelForProvider: (providerId: string, level: string) => void;
  getThinkingLevelForProvider: (providerId: string) => string;

  setExecutionLocation: (location: ExecutionLocationState) => void;
  setAvailableWorktrees: (worktrees: WorktreeOption[]) => void;
  createWorktreeOption: (branch: string, label?: string) => void;
  setSelectedWorkflowId: (id: string | null) => void;
  toggleInterview: () => void;
  toggleReprompt: () => void;
  toggleModelRouter: () => void;
  toggleAutoEffort: () => void;
  toggleComputerUse: () => void;
  toggleAutoEdit: () => void;
  setAutoEditEnabled: (enabled: boolean) => void;

  setOverseerAutoWake: (enabled: boolean) => void;
  snoozeOverseerMinutes: (minutes: number | null) => void;
  triggerOverseerWakeNow: () => void;

  toggleReplyExpanded: (messageId: string, defaultExpanded?: boolean) => void;
  toggleToolExpanded: (toolId: string) => void;
  toggleThinkingExpanded: (messageId: string) => void;
  recordUserMessageOverlay: (key: string, overlay: UserMessageOverlay) => void;

  // Daemon v2 streaming & interaction extension hooks
  upsertToolItem: (sessionId: string, item: AgentToolCallItem) => void;
  enqueueInteraction: (sessionId: string, interaction: AgentInteractionRequest) => void;
  resolveInteraction: (
    sessionId: string,
    interactionId: string,
    decision: AgentInteractionDecision,
  ) => void;
  removeInteractionEverywhere: (
    interactionId: string,
    decision?: AgentInteractionDecision,
  ) => string[];
  setStreamingOverlay: (sessionId: string, overlay: StreamingTurnOverlay | null) => void;
  appendStreamingDeltasBatch: (
    updates: Record<string, { text?: string; reasoning?: string }>,
  ) => void;
  appendOracleStreamingBatch: (updates: Record<string, string>) => void;
  clearOracleStreaming: (laneId: string) => void;
  clearAllStreamingOverlays: () => void;
}

export const useAgentPaneStore = create<AgentPaneState>((set, get) => ({
  draft: '',
  attachments: [],
  attachmentNotice: null,
  fileTags: [],
  stagedSlashCommand: null,
  daemonSlashCommands: [],

  activeModelByProvider: {
    pi: 'pi/auto',
    antigravity: 'gemini-2.5-pro-high',
    codex: 'gpt-5.3-codex',
    claude: 'claude-opus-4-6',
    opencode: 'opencode/default',
    devin: 'devin/default',
    'grok-build': 'grok-code-fast-1',
    cursor: 'cursor/auto',
  },
  thinkingLevelByProvider: {
    pi: 'medium',
    antigravity: 'high',
    codex: 'medium',
    claude: 'high',
  },

  executionLocation: { mode: 'local' },
  availableWorktrees: [],
  selectedWorkflowId: null,
  interviewEnabled: false,
  repromptEnabled: false,
  modelRouterEnabled: false,
  autoEffortEnabled: true,
  computerUseEnabled: false,
  autoEditEnabled: false,

  overseerAutoWakeEnabled: true,
  overseerSnoozedUntilISO: null,
  overseerLastWakeISO: null,

  expandedReplyIds: {},
  expandedToolIds: {},
  expandedThinkingIds: {},
  userMessageOverlays: {},
  toolItemsBySession: {},
  pendingInteractionsBySession: {},
  resolvedInteractions: {},
  streamingBySession: {},
  oracleStreamingByLane: {},

  setDraft: (draft) => set({ draft }),

  addAttachments: (incoming, providerId) => {
    const result = validateAttachmentsForProvider(get().attachments, incoming, providerId);
    set({
      attachments: result.accepted,
      attachmentNotice: result.notice,
    });
  },

  removeAttachment: (id) =>
    set((state) => ({
      attachments: state.attachments.filter((a) => a.id !== id),
      attachmentNotice: null,
    })),

  clearAttachmentNotice: () => set({ attachmentNotice: null }),

  addFileTag: (relativePath) =>
    set((state) => ({
      fileTags: state.fileTags.includes(relativePath)
        ? state.fileTags
        : [...state.fileTags, relativePath],
    })),

  removeFileTag: (relativePath) =>
    set((state) => ({
      fileTags: state.fileTags.filter((p) => p !== relativePath),
    })),

  setStagedSlashCommand: (cmd) => set({ stagedSlashCommand: cmd }),

  setDaemonSlashCommands: (daemonSlashCommands) => set({ daemonSlashCommands }),

  clearComposer: () =>
    set({
      draft: '',
      attachments: [],
      attachmentNotice: null,
      fileTags: [],
      stagedSlashCommand: null,
  daemonSlashCommands: [],
    }),

  setActiveModelForProvider: (providerId, modelId) =>
    set((state) => ({
      activeModelByProvider: {
        ...state.activeModelByProvider,
        [providerId]: modelId,
      },
    })),

  setThinkingLevelForProvider: (providerId, level) =>
    set((state) => ({
      thinkingLevelByProvider: {
        ...state.thinkingLevelByProvider,
        [providerId]: level,
      },
    })),

  getThinkingLevelForProvider: (providerId) => {
    const map = get().thinkingLevelByProvider;
    return map[providerId] ?? getDefaultThinkingLevel(providerId);
  },

  setExecutionLocation: (executionLocation) => set({ executionLocation }),

  setAvailableWorktrees: (availableWorktrees) => set({ availableWorktrees }),

  createWorktreeOption: (branch, label) => {
    const cleanBranch = branch.trim();
    if (!cleanBranch) return;
    const cleanLabel = (label?.trim() || cleanBranch.split('/').pop() || cleanBranch).slice(0, 24);
    const id = `wt-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
    const option: WorktreeOption = {
      id,
      branch: cleanBranch,
      label: cleanLabel,
      path: `.worktrees/${cleanLabel}`,
    };
    set((state) => ({
      availableWorktrees: [option, ...state.availableWorktrees],
      executionLocation: {
        mode: 'worktree',
        branch: option.branch,
        label: option.label,
        worktreePath: option.path,
      },
    }));
  },

  setSelectedWorkflowId: (selectedWorkflowId) => set({ selectedWorkflowId }),
  toggleInterview: () => set((s) => ({ interviewEnabled: !s.interviewEnabled })),
  toggleReprompt: () => set((s) => ({ repromptEnabled: !s.repromptEnabled })),
  toggleModelRouter: () => set((s) => ({ modelRouterEnabled: !s.modelRouterEnabled })),
  toggleAutoEffort: () => set((s) => ({ autoEffortEnabled: !s.autoEffortEnabled })),
  toggleComputerUse: () => set((s) => ({ computerUseEnabled: !s.computerUseEnabled })),
  toggleAutoEdit: () => set((s) => ({ autoEditEnabled: !s.autoEditEnabled })),
  setAutoEditEnabled: (autoEditEnabled) => set({ autoEditEnabled }),

  setOverseerAutoWake: (overseerAutoWakeEnabled) => set({ overseerAutoWakeEnabled }),

  snoozeOverseerMinutes: (minutes) => {
    if (minutes === null) {
      set({ overseerSnoozedUntilISO: null });
      return;
    }
    const until = new Date(Date.now() + minutes * 60_000).toISOString();
    set({ overseerSnoozedUntilISO: until });
  },

  triggerOverseerWakeNow: () =>
    set({
      overseerSnoozedUntilISO: null,
      overseerLastWakeISO: new Date().toISOString(),
    }),

  toggleReplyExpanded: (messageId, defaultExpanded = false) =>
    set((state) => {
      const current = state.expandedReplyIds[messageId] ?? defaultExpanded;
      return {
        expandedReplyIds: {
          ...state.expandedReplyIds,
          [messageId]: !current,
        },
      };
    }),

  toggleToolExpanded: (toolId) =>
    set((state) => ({
      expandedToolIds: {
        ...state.expandedToolIds,
        [toolId]: !state.expandedToolIds[toolId],
      },
    })),

  toggleThinkingExpanded: (messageId) =>
    set((state) => ({
      expandedThinkingIds: {
        ...state.expandedThinkingIds,
        [messageId]: !state.expandedThinkingIds[messageId],
      },
    })),

  recordUserMessageOverlay: (key, overlay) =>
    set((state) => ({
      userMessageOverlays: {
        ...state.userMessageOverlays,
        [key]: overlay,
      },
    })),

  upsertToolItem: (sessionId, item) =>
    set((state) => {
      const existing = state.toolItemsBySession[sessionId] ?? [];
      const idx = existing.findIndex((t) => t.id === item.id);
      const next =
        idx >= 0
          ? existing.map((t, i) => (i === idx ? item : t))
          : [...existing, item];
      return {
        toolItemsBySession: {
          ...state.toolItemsBySession,
          [sessionId]: next,
        },
      };
    }),

  enqueueInteraction: (sessionId, interaction) =>
    set((state) => {
      const existing = state.pendingInteractionsBySession[sessionId] ?? [];
      if (existing.some((i) => i.id === interaction.id)) return state;
      return {
        pendingInteractionsBySession: {
          ...state.pendingInteractionsBySession,
          [sessionId]: [...existing, interaction],
        },
      };
    }),

  resolveInteraction: (sessionId, interactionId, decision) =>
    set((state) => {
      const existing = state.pendingInteractionsBySession[sessionId] ?? [];
      return {
        pendingInteractionsBySession: {
          ...state.pendingInteractionsBySession,
          [sessionId]: existing.filter((i) => i.id !== interactionId),
        },
        resolvedInteractions: {
          ...state.resolvedInteractions,
          [interactionId]: decision,
        },
      };
    }),

  removeInteractionEverywhere: (interactionId, decision) => {
    const state = get();
    const affectedSessions: string[] = [];
    let changed = false;
    const nextPending: Record<string, AgentInteractionRequest[]> = {};
    for (const [sid, list] of Object.entries(state.pendingInteractionsBySession)) {
      const filtered = list.filter((item) => item.id !== interactionId);
      if (filtered.length !== list.length) {
        changed = true;
        affectedSessions.push(sid);
      }
      nextPending[sid] = filtered;
    }
    if (changed || decision) {
      set({
        pendingInteractionsBySession: changed ? nextPending : state.pendingInteractionsBySession,
        resolvedInteractions: decision
          ? { ...state.resolvedInteractions, [interactionId]: decision }
          : state.resolvedInteractions,
      });
    }
    return affectedSessions;
  },

  setStreamingOverlay: (sessionId, overlay) =>
    set((state) => ({
      streamingBySession: {
        ...state.streamingBySession,
        [sessionId]: overlay,
      },
    })),

  appendStreamingDeltasBatch: (updates) =>
    set((state) => {
      const entries = Object.entries(updates);
      if (entries.length === 0) return state;
      const now = Date.now();
      const nextStreaming = { ...state.streamingBySession };
      for (const [sessionId, delta] of entries) {
        const prev = nextStreaming[sessionId] ?? { text: '' };
        const nextText = delta.text ? `${prev.text}${delta.text}` : prev.text;
        let nextThinkingText = prev.thinkingText;
        let thinkingStartedAtMs = prev.thinkingStartedAtMs;
        let thinkingElapsedMs = prev.thinkingElapsedMs;
        if (delta.reasoning) {
          if (!thinkingStartedAtMs) {
            thinkingStartedAtMs = now;
          }
          nextThinkingText = `${prev.thinkingText ?? ''}${delta.reasoning}`;
          thinkingElapsedMs = Math.max(0, now - thinkingStartedAtMs);
        }
        nextStreaming[sessionId] = {
          text: nextText,
          thinkingText: nextThinkingText,
          thinkingStartedAtMs,
          thinkingElapsedMs,
        };
      }
      return { streamingBySession: nextStreaming };
    }),

  appendOracleStreamingBatch: (updates) =>
    set((state) => {
      const entries = Object.entries(updates);
      if (entries.length === 0) return state;
      const nextOracle = { ...state.oracleStreamingByLane };
      for (const [laneId, chunk] of entries) {
        if (!chunk) continue;
        nextOracle[laneId] = `${nextOracle[laneId] ?? ''}${chunk}`;
      }
      return { oracleStreamingByLane: nextOracle };
    }),

  clearOracleStreaming: (laneId) =>
    set((state) => {
      if (!(laneId in state.oracleStreamingByLane)) return state;
      const next = { ...state.oracleStreamingByLane };
      delete next[laneId];
      return { oracleStreamingByLane: next };
    }),

  clearAllStreamingOverlays: () =>
    set({
      streamingBySession: {},
      oracleStreamingByLane: {},
    }),
}));
