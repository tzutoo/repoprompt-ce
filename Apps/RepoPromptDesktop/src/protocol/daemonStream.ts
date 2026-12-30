import { listen, type UnlistenFn } from '@tauri-apps/api/event';
import {
  type AgentInteractionDecision,
  type AgentInteractionRequest,
  type AgentToolCallItem,
  resolveSpecializedToolKind,
} from '../components/agent/agentModels';
import { useAgentPaneStore, type WorktreeOption } from '../components/agent/agentPaneStore';
import { useContextDrawerStore, type FileSelectionMode } from '../components/context/contextDrawerStore';
import type {
  DaemonAgentSessionDetail,
  DaemonCodeMapRootStatus,
  DaemonCredentialStatus,
  DaemonEventFrame,
  DaemonInteractionRequestFrame,
  DaemonMCPStatusResponse,
  DaemonProviderDescriptor,
  DaemonSelectionEntry,
  DaemonSettingsSnapshot,
  DaemonVCSStatusResponse,
  DaemonVCSWorktreeEntry,
} from './daemonClient';
import {
  type CodeMapIndexState,
  type MCPConnectedClient,
  type MCPStatusState,
  type SubagentPermissionPolicy,
  isTauriRuntime,
  useWorkbenchStore,
} from '../store/workbenchStore';

export const EVENT_DAEMON_EVENT = 'daemon://event';
export const EVENT_DAEMON_INTERACTION = 'daemon://interaction';

/* ============================================================================
 * Permission Level Wire Normalization (UI <-> Swift Daemon Enums)
 * ============================================================================ */

export function toDaemonPermissionLevel(providerId: string, uiLevel: string): string {
  const provider = providerId.trim().toLowerCase();
  const level = uiLevel.trim();
  switch (provider) {
    case 'pi':
      return level;
    case 'antigravity':
      if (level === 'autoEdit') return 'auto_edit';
      return level;
    case 'codex':
      if (level === 'onRequest') return 'defaultPermission';
      return level;
    case 'claude':
      if (level === 'default') return 'requireApproval';
      if (level === 'acceptEdits') return 'autoApproveEdits';
      if (level === 'bypassPermissions') return 'fullAccess';
      return level;
    case 'opencode':
    case 'cursor':
    case 'grok-build':
      if (level === 'default') return 'managedDefault';
      if (level === 'autoEdit') return 'fullAccess';
      return level;
    case 'devin':
      if (level === 'default') return 'providerDefault';
      if (level === 'autoEdit') return 'acceptEdits';
      return level;
    case 'subagent':
      if (level === 'inherit') return 'inheritProviderSettings';
      if (level === 'mcpOnly' || level === 'readOnly') return 'safeManaged';
      return level;
    default:
      return level;
  }
}

export function fromDaemonPermissionLevel(providerId: string, daemonLevel: string): string {
  const provider = providerId.trim().toLowerCase();
  const level = daemonLevel.trim();
  switch (provider) {
    case 'pi':
      return level;
    case 'antigravity':
      if (level === 'auto_edit') return 'autoEdit';
      return level;
    case 'codex':
      if (level === 'defaultPermission' || level === 'autoReview') return 'onRequest';
      return level;
    case 'claude':
      if (level === 'requireApproval') return 'default';
      if (level === 'autoApproveEdits' || level === 'auto') return 'acceptEdits';
      if (level === 'fullAccess') return 'bypassPermissions';
      return level;
    case 'opencode':
    case 'cursor':
    case 'grok-build':
      if (level === 'managedDefault') return 'default';
      if (level === 'fullAccess') return 'autoEdit';
      return level;
    case 'devin':
      if (level === 'providerDefault' || level === 'normal') return 'default';
      if (level === 'acceptEdits' || level === 'smart' || level === 'fullApproval') return 'autoEdit';
      return level;
    default:
      return level;
  }
}

export function fromDaemonSubagentPolicy(raw?: string | null): SubagentPermissionPolicy | null {
  if (!raw) return null;
  if (raw === 'inheritProviderSettings' || raw === 'inherit') return 'inherit';
  if (raw === 'readOnly') return 'readOnly';
  if (raw === 'safeManaged' || raw === 'mcpOnly' || raw === 'custom') return 'mcpOnly';
  return null;
}

export function normalizeDaemonPermissionsMap(
  raw: Record<string, string>,
): { providerPermissions: Record<string, string>; subagentPolicy: SubagentPermissionPolicy | null } {
  const providerPermissions: Record<string, string> = {};
  let subagentPolicy: SubagentPermissionPolicy | null = null;
  for (const [key, value] of Object.entries(raw)) {
    if (typeof value !== 'string') continue;
    const lower = key.toLowerCase();
    if (lower === 'subagent') {
      subagentPolicy = fromDaemonSubagentPolicy(value);
      continue;
    }
    providerPermissions[lower] = fromDaemonPermissionLevel(lower, value);
  }
  return { providerPermissions, subagentPolicy };
}

/* ============================================================================
 * CodeMap & MCP Payload Mappers
 * ============================================================================ */

export function mapCodeMapRootsToState(roots: DaemonCodeMapRootStatus[]): CodeMapIndexState {
  if (!roots || roots.length === 0) {
    return {
      status: 'idle',
      progress: 0,
      indexedFiles: 0,
      totalFiles: 0,
      errorMessage: null,
    };
  }
  let indexedFiles = 0;
  let totalFiles = 0;
  let hasError = false;
  let errorMessage: string | null = null;
  let allPaused = true;
  let anyIndexing = false;

  for (const root of roots) {
    indexedFiles += root.indexedFiles ?? 0;
    totalFiles += root.totalSupportedFiles ?? 0;
    if (root.state === 'error' || root.lastError) {
      hasError = true;
      errorMessage = root.lastError ?? 'CodeMap indexing error';
    }
    if (!root.paused && root.state !== 'paused') {
      allPaused = false;
    }
    if (root.state === 'indexing') {
      anyIndexing = true;
    }
  }

  let status: CodeMapIndexState['status'];
  if (hasError) {
    status = 'error';
  } else if (allPaused) {
    status = 'paused';
  } else if (anyIndexing) {
    status = 'indexing';
  } else if (totalFiles > 0) {
    status = 'ready';
  } else {
    status = 'idle';
  }

  const progress =
    totalFiles > 0 ? Math.max(0, Math.min(1, indexedFiles / totalFiles)) : status === 'ready' ? 1 : 0;

  return {
    status,
    progress,
    indexedFiles,
    totalFiles,
    errorMessage,
  };
}

export function mapDaemonMcpStatusToState(status: DaemonMCPStatusResponse): MCPStatusState {
  const now = new Date().toISOString();
  const clients: MCPConnectedClient[] = (status.clients ?? []).map((client, idx) => ({
    id: client.runId ? `${client.clientName}-${client.runId}` : `${client.clientName}-${client.pid}-${idx}`,
    name: client.clientName,
    pid: client.pid,
    workspace: null,
    lastSeenISO: now,
  }));
  return {
    running: Boolean(status.running),
    endpoint: status.endpoint || null,
    clients,
  };
}

export function mapDaemonWorktreesToOptions(entries: DaemonVCSWorktreeEntry[]): WorktreeOption[] {
  return entries.map((wt, idx) => ({
    id: `wt-${idx}-${wt.path}`,
    branch: wt.branch ?? wt.label,
    label: wt.label || wt.branch || wt.path,
    path: wt.path,
  }));
}

/* ============================================================================
 * Interaction Request / Response Wire Mappers
 * ============================================================================ */

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function asString(value: unknown): string | undefined {
  return typeof value === 'string' && value.length > 0 ? value : undefined;
}

function asNumber(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined;
}

export function mapInteractionFrameToRequest(
  frame: DaemonInteractionRequestFrame,
): AgentInteractionRequest {
  const payload = isRecord(frame.payload) ? frame.payload : {};
  const id = frame.interactionId;
  const createdAtISO = new Date().toISOString();
  const timeoutSeconds =
    typeof frame.timeoutSeconds === 'number' && frame.timeoutSeconds > 0
      ? Math.round(frame.timeoutSeconds)
      : undefined;

  // 1. Pi extension UI confirmation (`pi_extension_ui`)
  if (frame.kind === 'pi_extension_ui') {
    const method = asString(payload.method) ?? 'confirm';
    const title = asString(payload.title) ?? 'Pi Agent Approval Required';
    const reason = asString(payload.reason);
    const command = asString(payload.command);
    const filePath = asString(payload.filePath) ?? asString(payload.path);
    return {
      id,
      kind: 'tool_approval',
      providerId: 'pi',
      source: 'pi_approval_gate',
      toolName: method,
      title,
      command,
      filePath,
      rationale: reason,
      timeoutSeconds,
      createdAtISO,
    };
  }

  // 2. ACP / Antigravity `.oneTime` tool approval & explicit permissions_approval
  if (
    frame.kind === 'permissions_approval' ||
    (frame.kind === 'tool_approval' &&
      (asString(payload.providerId)?.toLowerCase() === 'antigravity' ||
        asString(payload.scope) === 'one_time' ||
        asString(payload.scope) === 'oneTime'))
  ) {
    const providerId = asString(payload.providerId) ?? 'antigravity';
    const rawScope = asString(payload.scope);
    const scope: 'oneTime' | 'session' = rawScope === 'session' ? 'session' : 'oneTime';
    const requestedPermission =
      asString(payload.requestedPermission) ?? asString(payload.method) ?? 'tool_execution';
    const actionSummary =
      asString(payload.actionSummary) ?? asString(payload.title) ?? 'Approve tool action';
    const detailParts = [
      asString(payload.detail),
      asString(payload.command) ? `$ ${asString(payload.command)}` : undefined,
      asString(payload.reason),
    ].filter((part): part is string => Boolean(part));
    return {
      id,
      kind: 'permissions_approval',
      providerId,
      scope,
      requestedPermission,
      actionSummary,
      detail: detailParts.length > 0 ? detailParts.join('\n') : undefined,
      timeoutSeconds,
      createdAtISO,
    };
  }

  // 3. Generic tool_approval
  if (frame.kind === 'tool_approval') {
    const providerId = asString(payload.providerId) ?? 'agent';
    return {
      id,
      kind: 'tool_approval',
      providerId,
      source: providerId === 'pi' ? 'pi_approval_gate' : 'generic',
      toolName: asString(payload.toolName) ?? asString(payload.method) ?? 'tool',
      title: asString(payload.title) ?? 'Tool Approval Required',
      command: asString(payload.command),
      filePath: asString(payload.filePath) ?? asString(payload.path),
      rationale: asString(payload.reason) ?? asString(payload.rationale),
      timeoutSeconds,
      createdAtISO,
    };
  }

  // 4. Ask User Wizard
  if (frame.kind === 'ask_user') {
    const rawQuestions = Array.isArray(payload.questions) ? payload.questions : [];
    const questions = rawQuestions
      .filter(isRecord)
      .map((q, qIdx) => ({
        id: asString(q.id) ?? `q-${qIdx}`,
        prompt: asString(q.prompt) ?? asString(q.question) ?? 'Please choose an option',
        multiSelect: Boolean(q.multiSelect),
        allowFreeform: q.allowFreeform === undefined ? true : Boolean(q.allowFreeform),
        options: (Array.isArray(q.options) ? q.options : [])
          .map((opt, oIdx) => {
            if (typeof opt === 'string') {
              return { id: opt, label: opt };
            }
            if (isRecord(opt)) {
              const label = asString(opt.label) ?? asString(opt.id) ?? `Option ${oIdx + 1}`;
              return {
                id: asString(opt.id) ?? label,
                label,
                description: asString(opt.description),
              };
            }
            return null;
          })
          .filter((o): o is NonNullable<typeof o> => o !== null),
      }));
    return {
      id,
      kind: 'ask_user',
      title: asString(payload.title) ?? 'Agent Question',
      questions:
        questions.length > 0
          ? questions
          : [
              {
                id: 'q-0',
                prompt: asString(payload.prompt) ?? 'Provide input to continue',
                allowFreeform: true,
                options: [],
              },
            ],
      timeoutSeconds,
      createdAtISO,
    };
  }

  // 5. Request User Input
  if (frame.kind === 'request_user_input') {
    const options = Array.isArray(payload.options)
      ? payload.options.filter((item): item is string => typeof item === 'string')
      : undefined;
    return {
      id,
      kind: 'request_user_input',
      title: asString(payload.title) ?? 'Input Requested',
      prompt: asString(payload.prompt) ?? 'Provide input to continue',
      placeholder: asString(payload.placeholder),
      options,
      timeoutSeconds,
      createdAtISO,
    };
  }

  // 6. Apply Edits Review
  if (frame.kind === 'apply_edits_review') {
    const files = (Array.isArray(payload.files) ? payload.files : [])
      .filter(isRecord)
      .map((f) => ({
        path: asString(f.path) ?? 'unknown',
        diffText: asString(f.diffText) ?? asString(f.diff) ?? '',
        additions: asNumber(f.additions) ?? 0,
        deletions: asNumber(f.deletions) ?? 0,
      }));
    return {
      id,
      kind: 'apply_edits_review',
      title: asString(payload.title) ?? 'Review Proposed Edits',
      summary: asString(payload.summary),
      files,
      createdAtISO,
    };
  }

  // 7. Worktree Merge Review
  if (frame.kind === 'worktree_merge_review') {
    return {
      id,
      kind: 'worktree_merge_review',
      sourceBranch: asString(payload.sourceBranch) ?? 'worktree',
      targetBranch: asString(payload.targetBranch) ?? 'main',
      changedFilesCount: asNumber(payload.changedFilesCount) ?? 0,
      additions: asNumber(payload.additions) ?? 0,
      deletions: asNumber(payload.deletions) ?? 0,
      defaultCommitMessage: asString(payload.defaultCommitMessage) ?? 'Merge worktree changes',
      diffPreview: asString(payload.diffPreview),
      createdAtISO,
    };
  }

  // 8. Worktree Merge Conflict
  if (frame.kind === 'worktree_merge_conflict') {
    const conflictedFiles = Array.isArray(payload.conflictedFiles)
      ? payload.conflictedFiles.filter((f): f is string => typeof f === 'string')
      : [];
    return {
      id,
      kind: 'worktree_merge_conflict',
      sourceBranch: asString(payload.sourceBranch) ?? 'worktree',
      targetBranch: asString(payload.targetBranch) ?? 'main',
      conflictedFiles,
      summary: asString(payload.summary),
      createdAtISO,
    };
  }

  // 9. Codex Hook Review
  if (frame.kind === 'codex_hook_review') {
    return {
      id,
      kind: 'codex_hook_review',
      hookName: asString(payload.hookName) ?? 'hook',
      eventType: asString(payload.eventType) ?? 'pre_tool',
      command: asString(payload.command) ?? '',
      workingDirectory: asString(payload.workingDirectory),
      createdAtISO,
    };
  }

  // 10. MCP Elicitation
  if (frame.kind === 'mcp_elicitation') {
    const fields = (Array.isArray(payload.fields) ? payload.fields : [])
      .filter(isRecord)
      .map((field, idx) => {
        const rawType = asString(field.type);
        const type: 'text' | 'boolean' | 'select' =
          rawType === 'boolean' || rawType === 'select' ? rawType : 'text';
        return {
          key: asString(field.key) ?? `field_${idx}`,
          label: asString(field.label) ?? asString(field.key) ?? `Field ${idx + 1}`,
          type,
          required: Boolean(field.required),
          placeholder: asString(field.placeholder),
          options: Array.isArray(field.options)
            ? field.options.filter((o): o is string => typeof o === 'string')
            : undefined,
          defaultValue:
            typeof field.defaultValue === 'string' || typeof field.defaultValue === 'boolean'
              ? field.defaultValue
              : undefined,
        };
      });
    return {
      id,
      kind: 'mcp_elicitation',
      serverName: asString(payload.serverName) ?? 'MCP Server',
      title: asString(payload.title) ?? 'MCP Elicitation',
      description: asString(payload.description),
      fields,
      createdAtISO,
    };
  }

  // Safe fail-closed fallback for unrecognized kinds
  return {
    id,
    kind: 'tool_approval',
    providerId: asString(payload.providerId) ?? 'agent',
    source: 'generic',
    toolName: frame.kind || 'action',
    title: asString(payload.title) ?? `Approve ${frame.kind || 'action'}`,
    command: asString(payload.command),
    rationale: asString(payload.reason),
    timeoutSeconds,
    createdAtISO,
  };
}

/**
 * Serializes a UI `AgentInteractionDecision` into the exact JSON schema expected by
 * `DaemonInteractionCoordinator` and `DaemonAgentExecutionCoordinator.mapInteractionResolutionToApprovalDecision`.
 */
export function buildDaemonInteractionDecisionPayload(
  request: AgentInteractionRequest,
  decision: AgentInteractionDecision,
): Record<string, unknown> {
  const approved = Boolean(decision.approved) && !decision.cancelled;
  const action =
    decision.action ?? (approved ? 'allow_once' : decision.cancelled ? 'cancel' : 'deny');
  const scope =
    request.kind === 'permissions_approval'
      ? request.scope === 'session'
        ? 'session'
        : 'one_time'
      : 'one_time';

  const wire: Record<string, unknown> = {
    approved,
    confirmed: approved,
    decision: action,
    scope,
  };

  if (decision.cancelled !== undefined) wire.cancelled = decision.cancelled;
  if (decision.answers !== undefined) wire.answers = decision.answers;
  if (decision.selectedFiles !== undefined) wire.selectedFiles = decision.selectedFiles;
  if (decision.commitMessage !== undefined) wire.commitMessage = decision.commitMessage;
  if (decision.inputText !== undefined) wire.inputText = decision.inputText;

  return wire;
}

/* ============================================================================
 * Live Tool Event Mapper (`agent.tool`)
 * ============================================================================ */

function tryParseJsonRecord(raw?: string): Record<string, unknown> | null {
  if (!raw) return null;
  const trimmed = raw.trim();
  if (!trimmed.startsWith('{')) return null;
  try {
    const parsed: unknown = JSON.parse(trimmed);
    return isRecord(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

export function mapToolEventPayloadToItem(
  sessionId: string,
  frame: DaemonEventFrame,
  existingTools: readonly AgentToolCallItem[],
): AgentToolCallItem | null {
  const payload = isRecord(frame.payload) ? frame.payload : null;
  if (!payload) return null;

  const phase = asString(payload.phase) ?? 'call';
  const toolName = asString(payload.toolName) ?? 'tool';
  const explicitId = asString(payload.id) ?? asString(payload.toolCallId);
  const toolArgs = asString(payload.toolArgs);
  const toolOutput = asString(payload.toolOutput);
  const isError = Boolean(payload.isError);
  const parsedArgs = tryParseJsonRecord(toolArgs);
  const specialized = resolveSpecializedToolKind(toolName);

  const filePath =
    asString(payload.filePath) ??
    asString(parsedArgs?.path) ??
    asString(parsedArgs?.file_path) ??
    asString(parsedArgs?.filePath);
  const command =
    asString(payload.command) ??
    asString(parsedArgs?.command) ??
    asString(parsedArgs?.cmd);
  const searchQuery =
    asString(payload.searchQuery) ??
    asString(parsedArgs?.query) ??
    asString(parsedArgs?.pattern);

  if (phase === 'result') {
    let existing: AgentToolCallItem | undefined;
    if (explicitId) {
      existing = existingTools.find((t) => t.id === explicitId);
    }
    if (!existing) {
      for (let i = existingTools.length - 1; i >= 0; i -= 1) {
        const candidate = existingTools[i];
        if (candidate.status === 'running' && candidate.toolName === toolName) {
          existing = candidate;
          break;
        }
      }
    }

    const startedMs = existing?.startedAtISO ? Date.parse(existing.startedAtISO) : Number.NaN;
    const finishedMs = Date.parse(frame.timestampISO8601);
    const durationMs =
      Number.isFinite(startedMs) && Number.isFinite(finishedMs) && finishedMs >= startedMs
        ? finishedMs - startedMs
        : existing?.durationMs;

    const base: AgentToolCallItem = existing ?? {
      id: explicitId ?? `tool-${sessionId}-${frame.seq}`,
      toolName,
      status: isError ? 'error' : 'completed',
      startedAtISO: frame.timestampISO8601,
      filePath,
      command,
      searchQuery,
      argumentsJson: toolArgs,
    };

    return {
      ...base,
      status: isError ? 'error' : 'completed',
      durationMs,
      filePath: base.filePath ?? filePath,
      command: base.command ?? command,
      searchQuery: base.searchQuery ?? searchQuery,
      argumentsJson: base.argumentsJson ?? toolArgs,
      resultText: toolOutput ?? base.resultText,
      stdout: specialized === 'bash' && !isError ? (toolOutput ?? base.stdout) : base.stdout,
      stderr: specialized === 'bash' && isError ? (toolOutput ?? base.stderr) : base.stderr,
      contentPreview: specialized === 'read' ? (toolOutput ?? base.contentPreview) : base.contentPreview,
      diffText:
        specialized === 'edit' && toolOutput && (toolOutput.includes('@@') || toolOutput.includes('+++'))
          ? toolOutput
          : base.diffText,
    };
  }

  return {
    id: explicitId ?? `tool-${sessionId}-${frame.seq}`,
    toolName,
    status: 'running',
    startedAtISO: frame.timestampISO8601,
    filePath,
    command,
    searchQuery,
    argumentsJson: toolArgs,
    subtitle: filePath ?? command ?? searchQuery,
  };
}

/* ============================================================================
 * 16ms / rAF Delta Coalescer (60fps High-Rate Streaming)
 * ============================================================================ */

interface PendingAgentDelta {
  text: string;
  reasoning: string;
}

class DaemonDeltaCoalescer {
  private agentBuffers = new Map<string, PendingAgentDelta>();
  private oracleBuffers = new Map<string, string>();
  private cancelScheduledFlush: (() => void) | null = null;

  enqueueAgentDelta(sessionId: string, text?: string, reasoning?: string): void {
    if (!text && !reasoning) return;
    const existing = this.agentBuffers.get(sessionId) ?? { text: '', reasoning: '' };
    if (text) existing.text += text;
    if (reasoning) existing.reasoning += reasoning;
    this.agentBuffers.set(sessionId, existing);
    this.ensureFlushScheduled();
  }

  enqueueOracleDelta(laneId: string, text?: string): void {
    if (!text) return;
    const prev = this.oracleBuffers.get(laneId) ?? '';
    this.oracleBuffers.set(laneId, prev + text);
    this.ensureFlushScheduled();
  }

  discardAgentSession(sessionId: string): void {
    this.agentBuffers.delete(sessionId);
  }

  discardOracleLane(laneId: string): void {
    this.oracleBuffers.delete(laneId);
  }

  discardAll(): void {
    this.agentBuffers.clear();
    this.oracleBuffers.clear();
    if (this.cancelScheduledFlush) {
      this.cancelScheduledFlush();
      this.cancelScheduledFlush = null;
    }
  }

  flushNow(): void {
    if (this.cancelScheduledFlush) {
      this.cancelScheduledFlush();
      this.cancelScheduledFlush = null;
    }

    if (this.agentBuffers.size > 0) {
      const updates: Record<string, { text?: string; reasoning?: string }> = {};
      for (const [sessionId, buf] of this.agentBuffers.entries()) {
        updates[sessionId] = {
          ...(buf.text ? { text: buf.text } : {}),
          ...(buf.reasoning ? { reasoning: buf.reasoning } : {}),
        };
      }
      this.agentBuffers.clear();
      useAgentPaneStore.getState().appendStreamingDeltasBatch(updates);
    }

    if (this.oracleBuffers.size > 0) {
      const updates: Record<string, string> = {};
      for (const [laneId, text] of this.oracleBuffers.entries()) {
        if (text) updates[laneId] = text;
      }
      this.oracleBuffers.clear();
      useAgentPaneStore.getState().appendOracleStreamingBatch(updates);
    }
  }

  private ensureFlushScheduled(): void {
    if (this.cancelScheduledFlush) return;
    if (typeof window !== 'undefined' && typeof window.requestAnimationFrame === 'function') {
      const rafId = window.requestAnimationFrame(() => {
        this.cancelScheduledFlush = null;
        this.flushNow();
      });
      this.cancelScheduledFlush = () => window.cancelAnimationFrame(rafId);
      return;
    }
    const timerId = setTimeout(() => {
      this.cancelScheduledFlush = null;
      this.flushNow();
    }, 16);
    this.cancelScheduledFlush = () => clearTimeout(timerId);
  }
}

export const daemonDeltaCoalescer = new DaemonDeltaCoalescer();

/* ============================================================================
 * Duplex Event & Interaction Frame Router
 * ============================================================================ */

const TERMINAL_AGENT_STATUSES = new Set(['completed', 'stopped', 'failed']);

function mapDaemonSelectionModeToUI(mode: string): FileSelectionMode {
  if (mode === 'slice') return 'slice';
  if (mode === 'codemap') return 'codemap';
  if (mode === 'auto_map') return 'autoMap';
  return 'full';
}

function isSessionDetailPayload(payload: unknown): payload is DaemonAgentSessionDetail {
  return (
    isRecord(payload) &&
    isRecord(payload.summary) &&
    typeof payload.summary.id === 'string' &&
    Array.isArray(payload.messages)
  );
}

export async function handleDaemonEventFrame(frame: DaemonEventFrame): Promise<void> {
  if (!frame || typeof frame.topic !== 'string') return;
  const payload = isRecord(frame.payload) ? frame.payload : {};

  switch (frame.topic) {
    case 'agent.delta': {
      const sessionId = frame.sessionId;
      if (!sessionId) return;
      const text = typeof payload.text === 'string' ? payload.text : undefined;
      const reasoning = typeof payload.reasoning === 'string' ? payload.reasoning : undefined;
      daemonDeltaCoalescer.enqueueAgentDelta(sessionId, text, reasoning);
      return;
    }

    case 'oracle.delta': {
      const laneId = frame.sessionId ?? asString(payload.laneId);
      if (!laneId) return;
      const text = typeof payload.text === 'string' ? payload.text : undefined;
      daemonDeltaCoalescer.enqueueOracleDelta(laneId, text);
      return;
    }

    case 'agent.tool': {
      const sessionId = frame.sessionId;
      if (!sessionId) return;
      const existing = useAgentPaneStore.getState().toolItemsBySession[sessionId] ?? [];
      const item = mapToolEventPayloadToItem(sessionId, frame, existing);
      if (item) {
        useAgentPaneStore.getState().upsertToolItem(sessionId, item);
      }
      return;
    }

    case 'agent.state': {
      const detailFromPayload = isSessionDetailPayload(frame.payload) ? frame.payload : null;
      const sessionId = frame.sessionId ?? detailFromPayload?.summary.id;
      if (!sessionId) return;
      const status =
        detailFromPayload?.summary.status ??
        asString(payload.status) ??
        'idle';
      const isTerminal = TERMINAL_AGENT_STATUSES.has(status);

      if (isTerminal) {
        daemonDeltaCoalescer.discardAgentSession(sessionId);
        useAgentPaneStore.getState().setStreamingOverlay(sessionId, null);
      }

      const wb = useWorkbenchStore.getState();
      const now = new Date().toISOString();

      if (detailFromPayload) {
        const nextSessions = wb.agentSessions.some((s) => s.id === detailFromPayload.summary.id)
          ? wb.agentSessions.map((s) =>
              s.id === detailFromPayload.summary.id ? detailFromPayload.summary : s,
            )
          : [...wb.agentSessions, detailFromPayload.summary];
        const isActive = wb.activeAgentSession?.summary.id === detailFromPayload.summary.id;
        useWorkbenchStore.setState((state) => ({
          agentSessions: nextSessions,
          activeAgentSession: isActive ? detailFromPayload : state.activeAgentSession,
          sessionMeta: {
            ...state.sessionMeta,
            [sessionId]: {
              ...state.sessionMeta[sessionId],
              updatedAtISO: now,
              ...(isTerminal && !isActive ? { unseenCompleted: true } : {}),
            },
          },
        }));
      } else {
        useWorkbenchStore.setState((state) => ({
          agentSessions: state.agentSessions.map((s) =>
            s.id === sessionId ? { ...s, status } : s,
          ),
          activeAgentSession:
            state.activeAgentSession?.summary.id === sessionId
              ? {
                  ...state.activeAgentSession,
                  summary: { ...state.activeAgentSession.summary, status },
                }
              : state.activeAgentSession,
        }));
      }

      // On terminal state, refresh authoritative session detail via agent.get_session
      // so transcript messages stay 100% consistent without duplicates.
      if (isTerminal) {
        try {
          const freshDetail = await useWorkbenchStore.getState().client.getAgentSession(sessionId);
          useWorkbenchStore.setState((state) => {
            const exists = state.agentSessions.some((s) => s.id === freshDetail.summary.id);
            const updatedSessions = exists
              ? state.agentSessions.map((s) =>
                  s.id === freshDetail.summary.id ? freshDetail.summary : s,
                )
              : [...state.agentSessions, freshDetail.summary];
            const isActive = state.activeAgentSession?.summary.id === freshDetail.summary.id;
            return {
              agentSessions: updatedSessions,
              activeAgentSession: isActive ? freshDetail : state.activeAgentSession,
              sessionMeta: {
                ...state.sessionMeta,
                [sessionId]: {
                  ...state.sessionMeta[sessionId],
                  updatedAtISO: new Date().toISOString(),
                },
              },
            };
          });
        } catch {
          // Keep payload-applied state if daemon is temporarily unavailable.
        }
      }
      return;
    }

    case 'interaction.resolved': {
      const interactionId = asString(payload.interactionId);
      if (!interactionId) return;
      const decisionRaw = isRecord(payload.decision) ? payload.decision : undefined;
      const decision: AgentInteractionDecision | undefined = decisionRaw
        ? {
            approved:
              typeof decisionRaw.approved === 'boolean' ? decisionRaw.approved : undefined,
            cancelled:
              typeof decisionRaw.cancelled === 'boolean' ? decisionRaw.cancelled : undefined,
            action: asString(decisionRaw.decision) ?? asString(decisionRaw.action),
          }
        : asString(payload.status) === 'cancelled' || asString(payload.status) === 'timed_out'
          ? { approved: false, cancelled: true, action: asString(payload.status) }
          : undefined;

      const affectedSessions = useAgentPaneStore
        .getState()
        .removeInteractionEverywhere(interactionId, decision);

      if (frame.sessionId && !affectedSessions.includes(frame.sessionId)) {
        affectedSessions.push(frame.sessionId);
      }

      if (affectedSessions.length > 0) {
        const pendingMap = useAgentPaneStore.getState().pendingInteractionsBySession;
        useWorkbenchStore.setState((state) => {
          const nextMeta = { ...state.sessionMeta };
          for (const sid of affectedSessions) {
            const remaining = pendingMap[sid]?.length ?? 0;
            nextMeta[sid] = {
              ...nextMeta[sid],
              awaitingApproval: remaining > 0,
            };
          }
          return { sessionMeta: nextMeta };
        });
      }
      return;
    }

    case 'workspace.fs': {
      const wb = useWorkbenchStore.getState();
      if (!wb.workspace) return;
      if (payload.deleted === true && asString(payload.workspaceId) === wb.workspace.id) {
        return;
      }
      try {
        const { entries } = await wb.client.getTree();
        useWorkbenchStore.setState((state) => {
          const updatedWorkspace =
            state.workspace &&
            Array.isArray(payload.rootPaths) &&
            asString(payload.id) === state.workspace.id
              ? {
                  ...state.workspace,
                  rootPaths: payload.rootPaths.filter((p): p is string => typeof p === 'string'),
                }
              : state.workspace;
          return {
            workspace: updatedWorkspace,
            tree: entries,
          };
        });
      } catch {
        // Ignore transient tree refresh errors.
      }
      return;
    }

    case 'workspace.selection': {
      const wb = useWorkbenchStore.getState();
      if (Array.isArray(payload.paths)) {
        const paths = payload.paths.filter((p): p is string => typeof p === 'string');
        useWorkbenchStore.setState({ selectedPaths: paths });

        if (Array.isArray(payload.entries)) {
          const entries = payload.entries as DaemonSelectionEntry[];
          const nextModes: Record<string, FileSelectionMode> = {};
          const nextSlices: Record<string, Array<{ id: string; startLine: number; endLine: number }>> = {};
          for (const entry of entries) {
            if (!entry || typeof entry.path !== 'string') continue;
            nextModes[entry.path] = mapDaemonSelectionModeToUI(entry.mode);
            if (Array.isArray(entry.slices) && entry.slices.length > 0) {
              nextSlices[entry.path] = entry.slices.map((s, idx) => ({
                id: `daemon-slice-${entry.path}-${idx}-${s.startLine}-${s.endLine}`,
                startLine: s.startLine,
                endLine: s.endLine,
              }));
            }
          }
          useContextDrawerStore.setState({
            fileModes: nextModes,
            fileSlices: nextSlices,
          });
        }
      }
      if (wb.workspace) {
        void wb.refreshExport();
      }
      return;
    }

    case 'workspace.codemap': {
      if (Array.isArray(payload.roots)) {
        const nextState = mapCodeMapRootsToState(payload.roots as DaemonCodeMapRootStatus[]);
        useWorkbenchStore.setState({ codeMapState: nextState });
      }
      return;
    }

    case 'workspace.git': {
      if (typeof payload.isGitRepo === 'boolean') {
        useWorkbenchStore.setState({
          vcsStatus: payload as unknown as DaemonVCSStatusResponse,
        });
        return;
      }
      if (Array.isArray(payload.worktrees)) {
        useAgentPaneStore
          .getState()
          .setAvailableWorktrees(
            mapDaemonWorktreesToOptions(payload.worktrees as DaemonVCSWorktreeEntry[]),
          );
      }
      const wb = useWorkbenchStore.getState();
      if (wb.workspace) {
        try {
          const vcsStatus = await wb.client.vcsStatus();
          useWorkbenchStore.setState({ vcsStatus });
        } catch {
          // Ignore transient VCS refresh error.
        }
      }
      return;
    }

    case 'providers.updated': {
      const wb = useWorkbenchStore.getState();
      if (Array.isArray(payload.providers)) {
        const nextProviders = payload.providers as DaemonProviderDescriptor[];
        wb.applyLiveProvidersSnapshot(nextProviders);
      }
      if (isRecord(payload.permissions)) {
        const rawPerms: Record<string, string> = {};
        for (const [k, v] of Object.entries(payload.permissions)) {
          if (typeof v === 'string') rawPerms[k] = v;
        }
        wb.applyDaemonPermissions(rawPerms);
      }
      if (Array.isArray(payload.credentials)) {
        useWorkbenchStore.setState({
          credentials: payload.credentials as DaemonCredentialStatus[],
        });
      }
      if (!Array.isArray(payload.providers) && asString(payload.providerId)) {
        try {
          const { providers } = await wb.client.providersStatus();
          useWorkbenchStore.getState().applyLiveProvidersSnapshot(providers);
        } catch {
          // Ignore if v1 daemon.
        }
      }
      return;
    }

    case 'mcp.status': {
      if (typeof payload.running === 'boolean') {
        const status = payload as unknown as DaemonMCPStatusResponse;
        useWorkbenchStore.setState((state) => ({
          mcpState: mapDaemonMcpStatusToState(status),
          mcpEnabledToolsCount:
            typeof status.toolCount === 'number' ? status.toolCount : state.mcpEnabledToolsCount,
        }));
      } else if (isRecord(payload.tool)) {
        try {
          const { tools } = await useWorkbenchStore.getState().client.mcpToolsList();
          const enabledCount = tools.filter((t) => t.enabled).length;
          useWorkbenchStore.setState({ mcpEnabledToolsCount: enabledCount });
        } catch {
          // Ignore if v1 daemon.
        }
      }
      return;
    }

    case 'settings.updated': {
      if (
        typeof payload.defaultExportFormat === 'string' &&
        typeof payload.autoApproveSafeReads === 'boolean' &&
        typeof payload.backgroundDaemonMode === 'boolean'
      ) {
        const snapshot: DaemonSettingsSnapshot = {
          defaultExportFormat: payload.defaultExportFormat === 'markdown' ? 'markdown' : 'xml',
          autoApproveSafeReads: payload.autoApproveSafeReads,
          backgroundDaemonMode: payload.backgroundDaemonMode,
        };
        useWorkbenchStore.setState({
          settings: snapshot,
          exportFormat: snapshot.defaultExportFormat,
        });
      }
      return;
    }

    case 'overseer.event': {
      try {
        const { links } = await useWorkbenchStore.getState().client.listOverseerLinks();
        useWorkbenchStore.setState({ overseerLinks: links });
      } catch {
        // Ignore transient overseer refresh errors.
      }
      return;
    }

    case 'snapshot_required': {
      daemonDeltaCoalescer.discardAll();
      useAgentPaneStore.getState().clearAllStreamingOverlays();
      await useWorkbenchStore.getState().rehydrateFromDaemonSnapshot();
      return;
    }

    default:
      return;
  }
}

export function handleDaemonInteractionFrame(frame: DaemonInteractionRequestFrame): void {
  if (!frame || !frame.interactionId) return;
  const targetSessionId =
    frame.sessionId ??
    useWorkbenchStore.getState().activeAgentSession?.summary.id;
  if (!targetSessionId) return;

  const request = mapInteractionFrameToRequest(frame);
  useAgentPaneStore.getState().enqueueInteraction(targetSessionId, request);

  useWorkbenchStore.setState((state) => ({
    sessionMeta: {
      ...state.sessionMeta,
      [targetSessionId]: {
        ...state.sessionMeta[targetSessionId],
        awaitingApproval: true,
        updatedAtISO: new Date().toISOString(),
      },
    },
  }));
}

/* ============================================================================
 * Singleton Ref-Counted Tauri Listener Lifecycle (StrictMode / HMR Safe)
 * ============================================================================ */

let subscriberRefCount = 0;
let subscriptionGeneration = 0;
let unlistenEvent: UnlistenFn | null = null;
let unlistenInteraction: UnlistenFn | null = null;

export function attachDaemonStreamListeners(): () => void {
  if (!isTauriRuntime()) {
    return () => {};
  }

  subscriberRefCount += 1;
  if (subscriberRefCount === 1) {
    subscriptionGeneration += 1;
    const gen = subscriptionGeneration;

    void listen<DaemonEventFrame>(EVENT_DAEMON_EVENT, (event) => {
      if (gen !== subscriptionGeneration) return;
      void handleDaemonEventFrame(event.payload);
    })
      .then((fn) => {
        if (gen === subscriptionGeneration && subscriberRefCount > 0) {
          unlistenEvent = fn;
        } else {
          fn();
        }
      })
      .catch(() => {});

    void listen<DaemonInteractionRequestFrame>(EVENT_DAEMON_INTERACTION, (event) => {
      if (gen !== subscriptionGeneration) return;
      handleDaemonInteractionFrame(event.payload);
    })
      .then((fn) => {
        if (gen === subscriptionGeneration && subscriberRefCount > 0) {
          unlistenInteraction = fn;
        } else {
          fn();
        }
      })
      .catch(() => {});
  }

  let released = false;
  return () => {
    if (released) return;
    released = true;
    subscriberRefCount = Math.max(0, subscriberRefCount - 1);
    if (subscriberRefCount === 0) {
      subscriptionGeneration += 1;
      unlistenEvent?.();
      unlistenEvent = null;
      unlistenInteraction?.();
      unlistenInteraction = null;
      daemonDeltaCoalescer.discardAll();
    }
  };
}
