import type {
  DaemonAgentTranscriptEntry,
  DaemonTreeEntry,
} from '../../protocol/daemonClient';

/* ============================================================================
 * Tool Families & Exact BubbleColors Accent Mapping (§5.4 & §5.7)
 * ============================================================================ */

export type ToolFamily =
  | 'navigation'
  | 'edit'
  | 'execution'
  | 'communication'
  | 'config'
  | 'other';

export type ToolCardStatus = 'running' | 'completed' | 'error' | 'cancelled' | 'neutral';

export type SpecializedToolKind =
  | 'edit'
  | 'bash'
  | 'read'
  | 'search'
  | 'tree'
  | 'codemap'
  | 'git'
  | 'worktree'
  | 'mcp'
  | 'subagent'
  | 'generic';

export const TOOL_FAMILY_ACCENT_VAR: Record<ToolFamily, string> = {
  navigation: 'var(--rp-tool-nav-accent)',
  edit: 'var(--rp-tool-edit-accent)',
  execution: 'var(--rp-tool-exec-accent)',
  communication: 'var(--rp-tool-comm-accent)',
  config: 'var(--rp-tool-config-accent)',
  other: 'var(--rp-neutral-gray)',
};

export const TOOL_FAMILY_LABEL: Record<ToolFamily, string> = {
  navigation: 'Navigation',
  edit: 'Edit',
  execution: 'Execution',
  communication: 'Communication',
  config: 'Config',
  other: 'Tool',
};

const NAVIGATION_TOOLS = new Set([
  'read_file',
  'read',
  'file_read',
  'view_file',
  'get_file_tree',
  'file_tree',
  'list_dir',
  'glob',
  'find_files',
  'file_search',
  'grep',
  'ripgrep',
  'search',
  'workspace_search',
  'get_code_structure',
  'codemap',
  'code_map',
  'outline',
  'list_symbols',
  'workspace_context',
  'manage_selection',
]);

const EDIT_TOOLS = new Set([
  'apply_edits',
  'apply_diff',
  'edit_file',
  'edit',
  'write_file',
  'write',
  'create_file',
  'delete_file',
  'move_file',
  'patch',
  'file_actions',
  'notebook_edit',
]);

const EXECUTION_TOOLS = new Set([
  'bash',
  'shell',
  'run_command',
  'exec',
  'terminal',
  'command',
  'git',
  'git_status',
  'git_diff',
  'git_commit',
  'worktree',
  'worktree_merge',
  'test',
  'build',
]);

const COMMUNICATION_TOOLS = new Set([
  'ask_user',
  'request_user_input',
  'chats',
  'chat_send',
  'oracle',
  'agent_run',
  'agent_manage',
  'subagent',
  'delegate',
  'spawn_agent',
  'overseer',
  'handoff',
]);

const CONFIG_TOOLS = new Set([
  'app_settings',
  'settings',
  'manage_workspaces',
  'workspace_switch',
  'mcp_config',
  'permissions',
  'model_select',
  'prompt',
]);

export function normalizeToolName(toolName?: string | null): string {
  if (!toolName) return '';
  let normalized = toolName.trim().toLowerCase();
  // Strip common MCP prefixes like "mcp__repoprompt__" or "repoprompt:"
  const doubleUnderscoreIdx = normalized.lastIndexOf('__');
  if (doubleUnderscoreIdx >= 0) {
    normalized = normalized.slice(doubleUnderscoreIdx + 2);
  }
  const colonIdx = normalized.lastIndexOf(':');
  if (colonIdx >= 0) {
    normalized = normalized.slice(colonIdx + 1);
  }
  return normalized.replace(/[-\s]+/g, '_');
}

export function resolveToolFamily(toolName?: string | null): ToolFamily {
  const norm = normalizeToolName(toolName);
  if (!norm) return 'other';
  if (NAVIGATION_TOOLS.has(norm)) return 'navigation';
  if (EDIT_TOOLS.has(norm)) return 'edit';
  if (EXECUTION_TOOLS.has(norm)) return 'execution';
  if (COMMUNICATION_TOOLS.has(norm)) return 'communication';
  if (CONFIG_TOOLS.has(norm)) return 'config';

  // Keyword heuristics matching ToolCardAccentResolver / ClusterToolCategory
  if (/(read|search|grep|glob|tree|codemap|code_structure|find|list|inspect|context)/.test(norm)) {
    return 'navigation';
  }
  if (/(edit|write|diff|patch|create_file|delete_file|replace|apply)/.test(norm)) {
    return 'edit';
  }
  if (/(bash|shell|exec|cmd|command|run|git|worktree|terminal)/.test(norm)) {
    return 'execution';
  }
  if (/(ask|chat|oracle|agent|subagent|delegate|overseer|handoff)/.test(norm)) {
    return 'communication';
  }
  if (/(setting|config|workspace|permission|prompt|model|mcp)/.test(norm)) {
    return 'config';
  }
  return 'other';
}

export function resolveToolFamilyAccentVar(family: ToolFamily): string {
  return TOOL_FAMILY_ACCENT_VAR[family] ?? TOOL_FAMILY_ACCENT_VAR.other;
}

export function resolveSpecializedToolKind(toolName?: string | null): SpecializedToolKind {
  const norm = normalizeToolName(toolName);
  if (!norm) return 'generic';
  if (/(apply_edits|apply_diff|edit_file|^edit$|write_file|^write$|patch|create_file)/.test(norm)) {
    return 'edit';
  }
  if (/(^bash$|^shell$|run_command|^exec$|terminal|command)/.test(norm)) {
    return 'bash';
  }
  if (/(read_file|^read$|view_file|file_read)/.test(norm)) {
    return 'read';
  }
  if (/(search|grep|ripgrep|glob|find_files)/.test(norm)) {
    return 'search';
  }
  if (/(file_tree|get_file_tree|list_dir)/.test(norm)) {
    return 'tree';
  }
  if (/(codemap|code_map|code_structure|outline|list_symbols)/.test(norm)) {
    return 'codemap';
  }
  if (/worktree/.test(norm)) {
    return 'worktree';
  }
  if (/^git/.test(norm)) {
    return 'git';
  }
  if (/(agent_run|subagent|delegate|spawn_agent)/.test(norm)) {
    return 'subagent';
  }
  if ((toolName ?? '').includes('__') || /^mcp/.test(norm)) {
    return 'mcp';
  }
  return 'generic';
}

/* ============================================================================
 * Structured Tool Call & Transcript Entry Models (v1-compatible + v2-ready)
 * ============================================================================ */

export interface AgentToolCallItem {
  id: string;
  toolName: string;
  displayTitle?: string;
  subtitle?: string;
  status: ToolCardStatus;
  startedAtISO?: string;
  durationMs?: number;
  // Edit / Diff payload
  filePath?: string;
  diffText?: string;
  // Bash / Execution payload
  command?: string;
  stdout?: string;
  stderr?: string;
  exitCode?: number | null;
  // Read / Search / Tree / CodeMap payload
  lineRange?: string;
  contentPreview?: string;
  searchQuery?: string;
  searchMatches?: Array<{ path: string; line?: number; preview: string }>;
  // Git / Worktree payload
  branch?: string;
  worktreePath?: string;
  // MCP payload
  serverName?: string;
  argumentsJson?: string;
  resultText?: string;
  // Sub-agent payload
  childSessionId?: string;
  childSessionTitle?: string;
  childProviderId?: string;
}

export interface ComposerAttachment {
  id: string;
  name: string;
  mimeType: string;
  sizeBytes: number;
  kind: 'image' | 'file';
  previewUrl?: string;
  localPath?: string;
}

export type TranscriptTimelineNode =
  | {
      kind: 'message';
      entry: DaemonAgentTranscriptEntry;
      role: 'user' | 'assistant' | 'thinking' | 'system' | 'error';
      thinkingElapsedMs?: number;
      attachments?: ComposerAttachment[];
      fileTags?: string[];
      workflowName?: string | null;
      handoffFrom?: string | null;
    }
  | {
      kind: 'tool';
      tool: AgentToolCallItem;
    }
  | {
      kind: 'compressed_tools';
      id: string;
      tools: AgentToolCallItem[];
      fileReadCount: number;
      searchCount: number;
      otherNavCount: number;
      summaryLabel: string;
    };

/**
 * Compresses consecutive completed navigation/read/search tool calls into a single
 * expandable `CompressedToolGroupCard` summary row ("Explored N files, M searches").
 */
export function compressConsecutiveNavigationTools(
  nodes: TranscriptTimelineNode[],
): TranscriptTimelineNode[] {
  const result: TranscriptTimelineNode[] = [];
  let buffer: AgentToolCallItem[] = [];

  const flushBuffer = () => {
    if (buffer.length === 0) return;
    if (buffer.length === 1) {
      result.push({ kind: 'tool', tool: buffer[0] });
    } else {
      let fileReadCount = 0;
      let searchCount = 0;
      let otherNavCount = 0;
      for (const item of buffer) {
        const spec = resolveSpecializedToolKind(item.toolName);
        if (spec === 'search') {
          searchCount += 1;
        } else if (spec === 'read') {
          fileReadCount += 1;
        } else {
          otherNavCount += 1;
        }
      }
      const parts: string[] = [];
      const totalFiles = fileReadCount + otherNavCount;
      if (totalFiles > 0) {
        parts.push(`${totalFiles} ${totalFiles === 1 ? 'file' : 'files'}`);
      }
      if (searchCount > 0) {
        parts.push(`${searchCount} ${searchCount === 1 ? 'search' : 'searches'}`);
      }
      const summaryLabel =
        parts.length > 0 ? `Explored ${parts.join(', ')}` : `Explored ${buffer.length} items`;

      result.push({
        kind: 'compressed_tools',
        id: `compressed-${buffer[0].id}-${buffer[buffer.length - 1].id}`,
        tools: [...buffer],
        fileReadCount,
        searchCount,
        otherNavCount,
        summaryLabel,
      });
    }
    buffer = [];
  };

  for (const node of nodes) {
    if (
      node.kind === 'tool' &&
      node.tool.status === 'completed' &&
      resolveToolFamily(node.tool.toolName) === 'navigation'
    ) {
      buffer.push(node.tool);
    } else {
      flushBuffer();
      result.push(node);
    }
  }
  flushBuffer();

  return result;
}

/* ============================================================================
 * Assistant Reply Line Counting & >10-Line Auto-Collapse Rule (§5.4)
 * ============================================================================ */

export const ASSISTANT_COLLAPSE_LINE_THRESHOLD = 10;

export function countTextLines(text: string): number {
  if (!text) return 0;
  return text.replace(/\r\n/g, '\n').split('\n').length;
}

export function shouldAutoCollapseAssistantReply(text: string, isLatestAssistant: boolean): boolean {
  if (isLatestAssistant) return false;
  return countTextLines(text) > ASSISTANT_COLLAPSE_LINE_THRESHOLD;
}

export function slicePreviewLines(text: string, maxLines = ASSISTANT_COLLAPSE_LINE_THRESHOLD): {
  preview: string;
  hiddenLineCount: number;
} {
  const lines = text.replace(/\r\n/g, '\n').split('\n');
  if (lines.length <= maxLines) {
    return { preview: text, hiddenLineCount: 0 };
  }
  return {
    preview: lines.slice(0, maxLines).join('\n'),
    hiddenLineCount: lines.length - maxLines,
  };
}

/* ============================================================================
 * Zero-Dependency GFM Markdown + Mermaid Block Parser
 * ============================================================================ */

export type MarkdownBlock =
  | { type: 'heading'; level: number; text: string }
  | { type: 'code'; language: string; code: string; isMermaid: boolean }
  | { type: 'blockquote'; text: string }
  | { type: 'hr' }
  | {
      type: 'list';
      ordered: boolean;
      items: Array<{ text: string; checked: boolean | null }>;
    }
  | {
      type: 'table';
      headers: string[];
      rows: string[][];
    }
  | { type: 'paragraph'; text: string };

export type InlineToken =
  | { type: 'text'; value: string }
  | { type: 'bold'; value: string }
  | { type: 'italic'; value: string }
  | { type: 'strike'; value: string }
  | { type: 'code'; value: string }
  | { type: 'link'; label: string; href: string }
  | { type: 'fileTag'; path: string };

function isTableSeparatorLine(line: string): boolean {
  const trimmed = line.trim();
  if (!trimmed.includes('|')) return false;
  const cells = splitTableRow(trimmed);
  return cells.length > 0 && cells.every((cell) => /^:?-{3,}:?$/.test(cell.trim()));
}

function splitTableRow(line: string): string[] {
  let trimmed = line.trim();
  if (trimmed.startsWith('|')) trimmed = trimmed.slice(1);
  if (trimmed.endsWith('|')) trimmed = trimmed.slice(0, -1);
  return trimmed.split('|').map((cell) => cell.trim());
}

export function parseMarkdownBlocks(source: string): MarkdownBlock[] {
  const normalized = source.replace(/\r\n/g, '\n');
  const lines = normalized.split('\n');
  const blocks: MarkdownBlock[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    const trimmed = line.trim();

    // Skip blank lines
    if (!trimmed) {
      i += 1;
      continue;
    }

    // Fenced code block (``` or ~~~)
    const fenceMatch = trimmed.match(/^(`{3,}|~{3,})([a-zA-Z0-9_+-]*)\s*$/);
    if (fenceMatch) {
      const fenceChar = fenceMatch[1][0];
      const fenceLen = fenceMatch[1].length;
      const language = (fenceMatch[2] || '').toLowerCase();
      const codeLines: string[] = [];
      i += 1;
      while (i < lines.length) {
        const closeMatch = lines[i].trim().match(new RegExp(`^${fenceChar}{${fenceLen},}\\s*$`));
        if (closeMatch) {
          i += 1;
          break;
        }
        codeLines.push(lines[i]);
        i += 1;
      }
      blocks.push({
        type: 'code',
        language,
        code: codeLines.join('\n'),
        isMermaid: language === 'mermaid',
      });
      continue;
    }

    // Horizontal rule
    if (/^(?:-{3,}|\*{3,}|_{3,})$/.test(trimmed)) {
      blocks.push({ type: 'hr' });
      i += 1;
      continue;
    }

    // Heading (# .. ######)
    const headingMatch = line.match(/^(#{1,6})\s+(.+?)\s*#*$/);
    if (headingMatch) {
      blocks.push({
        type: 'heading',
        level: headingMatch[1].length,
        text: headingMatch[2],
      });
      i += 1;
      continue;
    }

    // GFM Table
    if (
      line.includes('|') &&
      i + 1 < lines.length &&
      isTableSeparatorLine(lines[i + 1])
    ) {
      const headers = splitTableRow(line);
      i += 2;
      const rows: string[][] = [];
      while (i < lines.length && lines[i].trim() && lines[i].includes('|')) {
        rows.push(splitTableRow(lines[i]));
        i += 1;
      }
      blocks.push({ type: 'table', headers, rows });
      continue;
    }

    // Blockquote
    if (trimmed.startsWith('>')) {
      const quoteLines: string[] = [];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        quoteLines.push(lines[i].trim().replace(/^>\s?/, ''));
        i += 1;
      }
      blocks.push({ type: 'blockquote', text: quoteLines.join('\n') });
      continue;
    }

    // Unordered or task list
    if (/^\s*[-*+]\s+/.test(line)) {
      const items: Array<{ text: string; checked: boolean | null }> = [];
      while (i < lines.length && /^\s*[-*+]\s+/.test(lines[i])) {
        const content = lines[i].replace(/^\s*[-*+]\s+/, '');
        const taskMatch = content.match(/^\[([ xX])\]\s+(.*)$/);
        if (taskMatch) {
          items.push({
            checked: taskMatch[1].toLowerCase() === 'x',
            text: taskMatch[2],
          });
        } else {
          items.push({ checked: null, text: content });
        }
        i += 1;
      }
      blocks.push({ type: 'list', ordered: false, items });
      continue;
    }

    // Ordered list
    if (/^\s*\d+\.\s+/.test(line)) {
      const items: Array<{ text: string; checked: boolean | null }> = [];
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
        const content = lines[i].replace(/^\s*\d+\.\s+/, '');
        items.push({ checked: null, text: content });
        i += 1;
      }
      blocks.push({ type: 'list', ordered: true, items });
      continue;
    }

    // Paragraph (consume until blank line or start of another block)
    const paraLines: string[] = [line];
    i += 1;
    while (i < lines.length) {
      const next = lines[i];
      const nextTrim = next.trim();
      if (
        !nextTrim ||
        /^(`{3,}|~{3,})/.test(nextTrim) ||
        /^#{1,6}\s+/.test(next) ||
        nextTrim.startsWith('>') ||
        /^\s*[-*+]\s+/.test(next) ||
        /^\s*\d+\.\s+/.test(next) ||
        /^(?:-{3,}|\*{3,}|_{3,})$/.test(nextTrim) ||
        (next.includes('|') && i + 1 < lines.length && isTableSeparatorLine(lines[i + 1]))
      ) {
        break;
      }
      paraLines.push(next);
      i += 1;
    }
    blocks.push({ type: 'paragraph', text: paraLines.join('\n') });
  }

  return blocks;
}

export function isSafeLinkHref(href: string): boolean {
  const trimmed = href.trim().toLowerCase();
  return (
    trimmed.startsWith('http://') ||
    trimmed.startsWith('https://') ||
    trimmed.startsWith('mailto:') ||
    trimmed.startsWith('#')
  );
}

export function parseInlineMarkdown(text: string): InlineToken[] {
  const tokens: InlineToken[] = [];
  // Order matters: inline code first, then links, bold, strikethrough, italic, @file tags
  const pattern =
    /(`[^`\n]+`)|(\[([^\]]+)\]\(([^)\s]+)\))|(\*\*([^*\n]+)\*\*)|(~~([^~\n]+)~~)|(\*([^*\n]+)\*)|((?:^|[\s(])@([A-Za-z0-9._-]+(?:\/[A-Za-z0-9._-]+)+))/g;

  let lastIndex = 0;
  let match: RegExpExecArray | null = pattern.exec(text);

  while (match !== null) {
    if (match.index > lastIndex) {
      tokens.push({ type: 'text', value: text.slice(lastIndex, match.index) });
    }

    if (match[1]) {
      tokens.push({ type: 'code', value: match[1].slice(1, -1) });
    } else if (match[2]) {
      const label = match[3];
      const href = match[4];
      if (isSafeLinkHref(href)) {
        tokens.push({ type: 'link', label, href });
      } else {
        tokens.push({ type: 'text', value: match[2] });
      }
    } else if (match[5]) {
      tokens.push({ type: 'bold', value: match[6] });
    } else if (match[7]) {
      tokens.push({ type: 'strike', value: match[8] });
    } else if (match[9]) {
      tokens.push({ type: 'italic', value: match[10] });
    } else if (match[11]) {
      // Preserve leading space or paren before @path
      const full = match[11];
      const atIdx = full.indexOf('@');
      if (atIdx > 0) {
        tokens.push({ type: 'text', value: full.slice(0, atIdx) });
      }
      tokens.push({ type: 'fileTag', path: match[12] });
    }

    lastIndex = pattern.lastIndex;
    match = pattern.exec(text);
  }

  if (lastIndex < text.length) {
    tokens.push({ type: 'text', value: text.slice(lastIndex) });
  }

  return tokens;
}

/* ============================================================================
 * Unified Diff Parser
 * ============================================================================ */

export interface DiffLine {
  kind: 'hunk' | 'add' | 'del' | 'context' | 'meta';
  oldLine: number | null;
  newLine: number | null;
  text: string;
}

export interface ParsedUnifiedDiff {
  lines: DiffLine[];
  additions: number;
  deletions: number;
}

export function parseUnifiedDiff(diffText: string): ParsedUnifiedDiff {
  const rawLines = diffText.replace(/\r\n/g, '\n').split('\n');
  const lines: DiffLine[] = [];
  let oldLine = 1;
  let newLine = 1;
  let additions = 0;
  let deletions = 0;

  for (const raw of rawLines) {
    if (raw.startsWith('@@')) {
      const match = raw.match(/^@@\s+-(\d+)(?:,\d+)?\s+\+(\d+)(?:,\d+)?\s+@@/);
      if (match) {
        oldLine = Number(match[1]);
        newLine = Number(match[2]);
      }
      lines.push({ kind: 'hunk', oldLine: null, newLine: null, text: raw });
    } else if (raw.startsWith('+++') || raw.startsWith('---') || raw.startsWith('diff ')) {
      lines.push({ kind: 'meta', oldLine: null, newLine: null, text: raw });
    } else if (raw.startsWith('+')) {
      additions += 1;
      lines.push({ kind: 'add', oldLine: null, newLine, text: raw.slice(1) });
      newLine += 1;
    } else if (raw.startsWith('-')) {
      deletions += 1;
      lines.push({ kind: 'del', oldLine, newLine: null, text: raw.slice(1) });
      oldLine += 1;
    } else {
      const content = raw.startsWith(' ') ? raw.slice(1) : raw;
      lines.push({ kind: 'context', oldLine, newLine, text: content });
      oldLine += 1;
      newLine += 1;
    }
  }

  return { lines, additions, deletions };
}

/* ============================================================================
 * All 8 Live Tail Interactive Card Models (§5.4)
 * ============================================================================ */

export interface AskUserQuestionOption {
  id: string;
  label: string;
  description?: string;
}

export interface AskUserQuestion {
  id: string;
  prompt: string;
  multiSelect?: boolean;
  allowFreeform?: boolean;
  options: AskUserQuestionOption[];
}

export interface ApplyEditsFileDiff {
  path: string;
  diffText: string;
  additions: number;
  deletions: number;
}

export interface MCPElicitationField {
  key: string;
  label: string;
  type: 'text' | 'boolean' | 'select';
  required?: boolean;
  placeholder?: string;
  options?: string[];
  defaultValue?: string | boolean;
}

export type AgentInteractionRequest =
  | {
      id: string;
      kind: 'tool_approval';
      providerId: string;
      source?: 'pi_approval_gate' | 'generic';
      toolName: string;
      title: string;
      command?: string;
      filePath?: string;
      rationale?: string;
      timeoutSeconds?: number;
      createdAtISO: string;
    }
  | {
      id: string;
      kind: 'permissions_approval';
      providerId: string;
      scope: 'oneTime' | 'session';
      requestedPermission: string;
      actionSummary: string;
      detail?: string;
      timeoutSeconds?: number;
      createdAtISO: string;
    }
  | {
      id: string;
      kind: 'ask_user';
      title: string;
      questions: AskUserQuestion[];
      timeoutSeconds?: number;
      createdAtISO: string;
    }
  | {
      id: string;
      kind: 'request_user_input';
      title: string;
      prompt: string;
      placeholder?: string;
      options?: string[];
      timeoutSeconds?: number;
      createdAtISO: string;
    }
  | {
      id: string;
      kind: 'apply_edits_review';
      title: string;
      summary?: string;
      files: ApplyEditsFileDiff[];
      createdAtISO: string;
    }
  | {
      id: string;
      kind: 'worktree_merge_review';
      sourceBranch: string;
      targetBranch: string;
      changedFilesCount: number;
      additions: number;
      deletions: number;
      defaultCommitMessage: string;
      diffPreview?: string;
      createdAtISO: string;
    }
  | {
      id: string;
      kind: 'worktree_merge_conflict';
      sourceBranch: string;
      targetBranch: string;
      conflictedFiles: string[];
      summary?: string;
      createdAtISO: string;
    }
  | {
      id: string;
      kind: 'codex_hook_review';
      hookName: string;
      eventType: string;
      command: string;
      workingDirectory?: string;
      createdAtISO: string;
    }
  | {
      id: string;
      kind: 'mcp_elicitation';
      serverName: string;
      title: string;
      description?: string;
      fields: MCPElicitationField[];
      createdAtISO: string;
    };

export interface AgentInteractionDecision {
  approved?: boolean;
  cancelled?: boolean;
  action?: string;
  answers?: Record<string, string | string[] | boolean>;
  selectedFiles?: string[];
  commitMessage?: string;
  inputText?: string;
}

/* ============================================================================
 * @ File Tag Fuzzy Autocomplete & / Slash Commands (§5.4)
 * ============================================================================ */

export interface FuzzyFileMatch {
  entry: DaemonTreeEntry;
  score: number;
}

export function fuzzyScorePath(path: string, query: string): number | null {
  const q = query.trim().toLowerCase();
  if (!q) return 1;
  const lower = path.toLowerCase();
  const baseIdx = Math.max(lower.lastIndexOf('/'), lower.lastIndexOf('\\'));
  const base = baseIdx >= 0 ? lower.slice(baseIdx + 1) : lower;

  if (base === q) return 1000;
  if (base.startsWith(q)) return 800 - (base.length - q.length);
  if (lower.startsWith(q)) return 650 - (lower.length - q.length);
  const baseSub = base.indexOf(q);
  if (baseSub >= 0) return 500 - baseSub * 4 - (base.length - q.length);
  const pathSub = lower.indexOf(q);
  if (pathSub >= 0) return 350 - pathSub * 2;

  // Subsequence fuzzy match
  let qi = 0;
  let score = 150;
  let lastMatchIdx = -1;
  for (let pi = 0; pi < lower.length && qi < q.length; pi += 1) {
    if (lower[pi] === q[qi]) {
      if (lastMatchIdx >= 0 && pi === lastMatchIdx + 1) {
        score += 12; // consecutive bonus
      }
      if (pi === 0 || lower[pi - 1] === '/' || lower[pi - 1] === '_' || lower[pi - 1] === '-') {
        score += 10; // boundary bonus
      }
      lastMatchIdx = pi;
      qi += 1;
    }
  }
  return qi === q.length ? Math.max(1, score - lower.length) : null;
}

export function fuzzyMatchFiles(
  tree: DaemonTreeEntry[],
  query: string,
  limit = 12,
): FuzzyFileMatch[] {
  const matches: FuzzyFileMatch[] = [];
  for (const entry of tree) {
    if (entry.isDirectory) continue;
    const score = fuzzyScorePath(entry.relativePath, query);
    if (score !== null) {
      matches.push({ entry, score });
    }
  }
  matches.sort((a, b) => {
    if (b.score !== a.score) return b.score - a.score;
    return a.entry.relativePath.localeCompare(b.entry.relativePath);
  });
  return matches.slice(0, limit);
}

export interface AutocompleteTrigger {
  kind: 'at' | 'slash';
  startIndex: number;
  endIndex: number;
  query: string;
}

export function detectAtTrigger(text: string, cursorPos: number): AutocompleteTrigger | null {
  const before = text.slice(0, cursorPos);
  const match = before.match(/(?:^|\s)@([^\s@]*)$/);
  if (!match) return null;
  const query = match[1];
  const startIndex = before.length - query.length - 1; // index of '@'
  return { kind: 'at', startIndex, endIndex: cursorPos, query };
}

export function detectSlashTrigger(text: string, cursorPos: number): AutocompleteTrigger | null {
  const before = text.slice(0, cursorPos);
  // Only trigger '/' at the very start of the draft (optional leading whitespace)
  const match = before.match(/^\s*\/([^\s/]*)$/);
  if (!match) return null;
  const query = match[1];
  const startIndex = before.lastIndexOf('/');
  return { kind: 'slash', startIndex, endIndex: cursorPos, query };
}

export interface SlashCommandItem {
  id: string;
  command: string;
  label: string;
  description: string;
  source: 'builtin' | 'pi';
  stageable?: boolean;
}

export const BUILTIN_SLASH_COMMANDS: readonly SlashCommandItem[] = [
  {
    id: 'compact',
    command: '/compact',
    label: 'Compact Session',
    description: 'Summarize earlier turns to reclaim context window space',
    source: 'builtin',
    stageable: true,
  },
  {
    id: 'goal',
    command: '/goal',
    label: 'Set Goal',
    description: 'Pin a concise session objective for the active run',
    source: 'builtin',
    stageable: true,
  },
  {
    id: 'clear',
    command: '/clear',
    label: 'Clear Draft',
    description: 'Clear composer text, staged command, and temporary tags',
    source: 'builtin',
    stageable: false,
  },
  {
    id: 'handoff',
    command: '/handoff',
    label: 'Handoff Session',
    description: 'Carry context summary into a fresh agent session',
    source: 'builtin',
    stageable: true,
  },
  {
    id: 'review',
    command: '/review',
    label: 'Code Review',
    description: 'Review staged or recent workspace diffs for regressions',
    source: 'builtin',
    stageable: true,
  },
];

export const PI_SLASH_COMMANDS: readonly SlashCommandItem[] = [
  {
    id: 'pi-compact',
    command: '/pi-compact',
    label: 'Pi RPC Compact',
    description: 'Invoke Pi native RPC compact command on active pi --mode rpc session',
    source: 'pi',
    stageable: true,
  },
  {
    id: 'pi-models',
    command: '/pi-models',
    label: 'Refresh Pi Models',
    description: 'Query PiModelRegistry for available models via pi --mode rpc',
    source: 'pi',
    stageable: false,
  },
  {
    id: 'pi-thinking',
    command: '/pi-thinking',
    label: 'Pi Thinking Level',
    description: 'Switch Pi thinking budget (off, minimal, low, medium, high, xhigh)',
    source: 'pi',
    stageable: true,
  },
  {
    id: 'pi-tools',
    command: '/pi-tools',
    label: 'Pi Tool Policy',
    description: 'Inspect Pi MCP-only / Read-Only / Full Access approval gate state',
    source: 'pi',
    stageable: true,
  },
];

export function getSlashCommandsForProvider(providerId: string): SlashCommandItem[] {
  if (providerId.toLowerCase() === 'pi') {
    return [...BUILTIN_SLASH_COMMANDS, ...PI_SLASH_COMMANDS];
  }
  return [...BUILTIN_SLASH_COMMANDS];
}

export function filterSlashCommands(
  commands: readonly SlashCommandItem[],
  query: string,
): SlashCommandItem[] {
  const q = query.trim().toLowerCase();
  if (!q) return [...commands];
  return commands.filter(
    (cmd) =>
      cmd.command.toLowerCase().includes(q) ||
      cmd.label.toLowerCase().includes(q) ||
      cmd.description.toLowerCase().includes(q),
  );
}

/* ============================================================================
 * Pi Attachment Guard (8 images / 8 MiB client-side validation)
 * ============================================================================ */

export const PI_MAX_IMAGES = 8;
export const PI_MAX_TOTAL_IMAGE_BYTES = 8 * 1024 * 1024; // 8 MiB

export interface AttachmentValidationResult {
  accepted: ComposerAttachment[];
  rejectedCount: number;
  notice: string | null;
}

export function validateAttachmentsForProvider(
  existing: readonly ComposerAttachment[],
  incoming: readonly ComposerAttachment[],
  providerId: string,
): AttachmentValidationResult {
  const isPi = providerId.toLowerCase() === 'pi';
  if (!isPi) {
    return {
      accepted: [...existing, ...incoming],
      rejectedCount: 0,
      notice: null,
    };
  }

  const accepted = [...existing];
  let imageCount = existing.filter((a) => a.kind === 'image').length;
  let imageBytes = existing
    .filter((a) => a.kind === 'image')
    .reduce((sum, a) => sum + a.sizeBytes, 0);
  let rejectedCount = 0;
  const reasons: string[] = [];

  for (const item of incoming) {
    if (item.kind !== 'image') {
      accepted.push(item);
      continue;
    }
    if (imageCount + 1 > PI_MAX_IMAGES) {
      rejectedCount += 1;
      if (!reasons.includes('max-count')) reasons.push('max-count');
      continue;
    }
    if (imageBytes + item.sizeBytes > PI_MAX_TOTAL_IMAGE_BYTES) {
      rejectedCount += 1;
      if (!reasons.includes('max-bytes')) reasons.push('max-bytes');
      continue;
    }
    accepted.push(item);
    imageCount += 1;
    imageBytes += item.sizeBytes;
  }

  let notice: string | null = null;
  if (rejectedCount > 0) {
    const parts: string[] = [];
    if (reasons.includes('max-count')) {
      parts.push(`at most ${PI_MAX_IMAGES} images`);
    }
    if (reasons.includes('max-bytes')) {
      parts.push('8 MiB total image payload');
    }
    notice = `Pi Agent allows ${parts.join(' and ')} per turn (${rejectedCount} image${
      rejectedCount === 1 ? '' : 's'
    } skipped).`;
  }

  return { accepted, rejectedCount, notice };
}

/* ============================================================================
 * Provider Thinking / Effort Levels, Context Window & Auto-Edit Conflict
 * ============================================================================ */

export interface ThinkingLevelOption {
  id: string;
  label: string;
}

export const THINKING_LEVELS_BY_PROVIDER: Record<string, readonly ThinkingLevelOption[]> = {
  pi: [
    { id: 'off', label: 'Off' },
    { id: 'minimal', label: 'Minimal' },
    { id: 'low', label: 'Low' },
    { id: 'medium', label: 'Medium' },
    { id: 'high', label: 'High' },
    { id: 'xhigh', label: 'X-High' },
  ],
  antigravity: [
    { id: 'low', label: 'Thought · Low' },
    { id: 'medium', label: 'Thought · Medium' },
    { id: 'high', label: 'Thought · High' },
  ],
  codex: [
    { id: 'low', label: 'Low' },
    { id: 'medium', label: 'Medium' },
    { id: 'high', label: 'High' },
    { id: 'xhigh', label: 'X-High' },
  ],
  claude: [
    { id: 'low', label: 'Low' },
    { id: 'medium', label: 'Medium' },
    { id: 'high', label: 'High' },
    { id: 'max', label: 'Max' },
  ],
};

export function getThinkingLevelsForProvider(providerId: string): readonly ThinkingLevelOption[] {
  return (
    THINKING_LEVELS_BY_PROVIDER[providerId.toLowerCase()] ?? [
      { id: 'low', label: 'Low' },
      { id: 'medium', label: 'Medium' },
      { id: 'high', label: 'High' },
    ]
  );
}

export function getDefaultThinkingLevel(providerId: string): string {
  const lower = providerId.toLowerCase();
  if (lower === 'pi') return 'medium';
  if (lower === 'antigravity') return 'high';
  return 'medium';
}

export function estimateModelContextWindow(modelId: string): number {
  const lower = modelId.toLowerCase();
  if (lower.includes('gemini') || lower.includes('antigravity')) return 1_000_000;
  if (lower.includes('claude') || lower.includes('opus') || lower.includes('sonnet')) return 200_000;
  if (lower.includes('gpt-5') || lower.includes('codex')) return 256_000;
  return 128_000;
}

export function computeContextFillRatio(usedTokens: number, contextWindowTokens: number): number {
  if (contextWindowTokens <= 0) return 0;
  return Math.max(0, Math.min(1, usedTokens / contextWindowTokens));
}

export interface AutoEditConflictInfo {
  severity: 'restricted' | 'elevated';
  message: string;
  recommendedLevel?: string;
}

export function detectAutoEditPermissionConflict(
  autoEditEnabled: boolean,
  providerId: string,
  permissionLevel: string,
): AutoEditConflictInfo | null {
  if (!autoEditEnabled) return null;
  const lower = providerId.toLowerCase();
  if (lower === 'pi' && (permissionLevel === 'mcpOnly' || permissionLevel === 'readOnly')) {
    return {
      severity: 'restricted',
      message: `Auto Edit is active, but Pi Agent is restricted to "${permissionLevel === 'mcpOnly' ? 'MCP Only' : 'Read Only'}" (PiApprovalGate will prompt before built-in edits).`,
      recommendedLevel: 'fullAccess',
    };
  }
  if (lower === 'codex' && permissionLevel === 'readOnly') {
    return {
      severity: 'restricted',
      message: 'Auto Edit conflicts with Codex Read Only sandbox. Switch to On Request or Full Access to edit files.',
      recommendedLevel: 'onRequest',
    };
  }
  if (lower === 'antigravity' && permissionLevel === 'yolo') {
    return {
      severity: 'elevated',
      message: 'Antigravity is running in Yolo mode (--dangerously-skip-permissions). Revoking Yolo will stop the active session.',
      recommendedLevel: 'autoEdit',
    };
  }
  if (lower === 'claude' && permissionLevel === 'bypassPermissions') {
    return {
      severity: 'elevated',
      message: 'Claude Code Bypass mode skips interactive approvals for edits and shell commands.',
      recommendedLevel: 'acceptEdits',
    };
  }
  return null;
}

export interface WorkflowPreset {
  id: string;
  name: string;
  badge: string;
  description: string;
  systemHint: string;
}

export const WORKFLOW_PRESETS: readonly WorkflowPreset[] = [
  {
    id: 'architect-plan',
    name: 'Architect & Plan',
    badge: 'Plan',
    description: 'Inspect code first, design invariants, and propose an execution plan before editing.',
    systemHint: 'Analyze repository seams and propose a concrete plan before modifying files.',
  },
  {
    id: 'implement-verify',
    name: 'Implement & Verify',
    badge: 'Build',
    description: 'Make focused code changes and run typecheck, build, and unit tests to verify.',
    systemHint: 'Implement cleanly with minimal diff and run verification checks.',
  },
  {
    id: 'code-review',
    name: 'Deep Code Review',
    badge: 'Review',
    description: 'Audit correctness, edge cases, concurrency safety, and security invariants.',
    systemHint: 'Review changes critically for regressions, edge cases, and security issues.',
  },
  {
    id: 'debug-root-cause',
    name: 'Root Cause Debug',
    badge: 'Debug',
    description: 'Trace symptoms to verified evidence before writing a minimal regression test and fix.',
    systemHint: 'Gather evidence, isolate root cause, and verify the fix with a focused test.',
  },
];

export function formatBytesCompact(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

export function formatTokensCompact(tokens: number): string {
  if (tokens >= 1_000_000) return `${(tokens / 1_000_000).toFixed(1)}M`;
  if (tokens >= 1_000) return `${(tokens / 1_000).toFixed(1)}k`;
  return String(tokens);
}

export function formatElapsedTime(ms?: number): string {
  if (!ms || ms < 0) return '0.0s';
  if (ms < 1000) return `${Math.round(ms)}ms`;
  if (ms < 60_000) return `${(ms / 1000).toFixed(1)}s`;
  const mins = Math.floor(ms / 60_000);
  const secs = Math.round((ms % 60_000) / 1000);
  return `${mins}m ${secs}s`;
}
