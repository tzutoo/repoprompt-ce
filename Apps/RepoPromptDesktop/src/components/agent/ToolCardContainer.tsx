import type { ReactNode } from 'react';
import {
  ChevronDownIcon,
  ChevronRightIcon,
  CodeIcon,
  FolderIcon,
  GitBranchIcon,
  GitMergeIcon,
  LayersIcon,
  SearchIcon,
  ServerRackIcon,
  TerminalIcon,
} from '../icons';
import {
  BotIcon,
  CheckCircleIcon,
  FileDiffIcon,
  FileTextIcon,
  WrenchIcon,
  XCircleIcon,
} from './agentIcons';
import {
  AgentToolCallItem,
  SpecializedToolKind,
  formatElapsedTime,
  resolveSpecializedToolKind,
  resolveToolFamily,
  resolveToolFamilyAccentVar,
} from './agentModels';
import { useAgentPaneStore } from './agentPaneStore';
import { UnifiedDiffView } from './UnifiedDiffView';

export interface ToolCardContainerProps {
  tool: AgentToolCallItem;
  defaultExpanded?: boolean;
  onOpenChildSession?: (sessionId: string) => void;
  onOpenFile?: (relativePath: string) => void;
}

function renderToolIcon(kind: SpecializedToolKind): ReactNode {
  switch (kind) {
    case 'edit':
      return <FileDiffIcon size={14} />;
    case 'bash':
      return <TerminalIcon size={14} />;
    case 'read':
      return <FileTextIcon size={14} />;
    case 'search':
      return <SearchIcon size={14} />;
    case 'tree':
      return <FolderIcon size={14} />;
    case 'codemap':
      return <CodeIcon size={14} />;
    case 'git':
      return <GitBranchIcon size={14} />;
    case 'worktree':
      return <GitMergeIcon size={14} />;
    case 'mcp':
      return <ServerRackIcon size={14} />;
    case 'subagent':
      return <BotIcon size={14} />;
    default:
      return <WrenchIcon size={14} />;
  }
}

function defaultTitleForTool(tool: AgentToolCallItem, kind: SpecializedToolKind): string {
  if (tool.displayTitle) return tool.displayTitle;
  switch (kind) {
    case 'edit':
      return tool.filePath ? `Edit ${tool.filePath}` : 'Apply Edits';
    case 'bash':
      return tool.command ? `Run ${tool.command.slice(0, 64)}` : 'Run Command';
    case 'read':
      return tool.filePath ? `Read ${tool.filePath}` : 'Read File';
    case 'search':
      return tool.searchQuery ? `Search "${tool.searchQuery}"` : 'Workspace Search';
    case 'tree':
      return 'Inspect File Tree';
    case 'codemap':
      return tool.filePath ? `CodeMap ${tool.filePath}` : 'Extract CodeMap';
    case 'git':
      return tool.branch ? `Git · ${tool.branch}` : 'Git Operation';
    case 'worktree':
      return tool.branch ? `Worktree · ${tool.branch}` : 'Git Worktree';
    case 'mcp':
      return tool.serverName ? `MCP · ${tool.serverName}` : `MCP · ${tool.toolName}`;
    case 'subagent':
      return tool.childSessionTitle ? `Sub-agent · ${tool.childSessionTitle}` : 'Sub-agent Run';
    default:
      return tool.toolName;
  }
}

export function ToolCardContainer({
  tool,
  defaultExpanded,
  onOpenChildSession,
  onOpenFile,
}: ToolCardContainerProps) {
  const expandedMap = useAgentPaneStore((s) => s.expandedToolIds);
  const toggleToolExpanded = useAgentPaneStore((s) => s.toggleToolExpanded);

  const family = resolveToolFamily(tool.toolName);
  const accentVar = resolveToolFamilyAccentVar(family);
  const kind = resolveSpecializedToolKind(tool.toolName);
  const title = defaultTitleForTool(tool, kind);

  const hasBody = Boolean(
    tool.diffText ||
      tool.command ||
      tool.stdout ||
      tool.stderr ||
      tool.contentPreview ||
      (tool.searchMatches && tool.searchMatches.length > 0) ||
      tool.argumentsJson ||
      tool.resultText ||
      tool.childSessionId ||
      tool.worktreePath,
  );

  const isExpanded =
    expandedMap[tool.id] ?? (defaultExpanded ?? (kind === 'edit' && Boolean(tool.diffText)));

  return (
    <div
      className={`rp-tool-card status-${tool.status} family-${family}`}
      style={{ '--rp-tool-accent': accentVar } as React.CSSProperties}
      data-tool-family={family}
    >
      <button
        type="button"
        className="rp-tool-card-header"
        onClick={() => hasBody && toggleToolExpanded(tool.id)}
        disabled={!hasBody}
        aria-expanded={hasBody ? isExpanded : undefined}
      >
        <span className="rp-tool-card-accent-bar" aria-hidden="true" />
        <span className="rp-tool-card-icon">{renderToolIcon(kind)}</span>
        <span className="rp-tool-card-title rp-truncate">{title}</span>

        {tool.subtitle && <span className="rp-tool-card-subtitle rp-truncate">{tool.subtitle}</span>}

        {kind === 'bash' && typeof tool.exitCode === 'number' && (
          <span
            className={`rp-tool-exit-badge rp-mono ${tool.exitCode === 0 ? 'is-ok' : 'is-fail'}`}
          >
            exit {tool.exitCode}
          </span>
        )}

        {tool.lineRange && <span className="rp-tool-chip rp-mono">{tool.lineRange}</span>}

        {typeof tool.durationMs === 'number' && (
          <span className="rp-tool-duration rp-mono">{formatElapsedTime(tool.durationMs)}</span>
        )}

        <span className={`rp-tool-status-indicator status-${tool.status}`}>
          {tool.status === 'running' && <span className="rp-tool-spinner" aria-label="Running" />}
          {tool.status === 'completed' && <CheckCircleIcon size={13} />}
          {tool.status === 'error' && <XCircleIcon size={13} />}
          {tool.status === 'cancelled' && <span className="rp-tool-chip">Cancelled</span>}
        </span>

        {hasBody && (
          <span className="rp-tool-chevron">
            {isExpanded ? <ChevronDownIcon size={13} /> : <ChevronRightIcon size={13} />}
          </span>
        )}
      </button>

      {hasBody && isExpanded && (
        <div className="rp-tool-card-body">
          {/* Edit / ApplyDiff specialized card */}
          {kind === 'edit' && tool.diffText && (
            <UnifiedDiffView filePath={tool.filePath} diffText={tool.diffText} />
          )}

          {/* Bash / Execution specialized card */}
          {kind === 'bash' && (
            <div className="rp-tool-bash">
              {tool.command && (
                <div className="rp-tool-bash-cmd rp-mono">
                  <span className="rp-tool-bash-prompt">$</span>
                  <span>{tool.command}</span>
                </div>
              )}
              {tool.stdout && <pre className="rp-tool-pre rp-mono">{tool.stdout}</pre>}
              {tool.stderr && <pre className="rp-tool-pre is-stderr rp-mono">{tool.stderr}</pre>}
            </div>
          )}

          {/* Search specialized card */}
          {kind === 'search' && tool.searchMatches && tool.searchMatches.length > 0 && (
            <ul className="rp-tool-match-list">
              {tool.searchMatches.slice(0, 20).map((match, idx) => (
                <li key={`${match.path}-${idx}`} className="rp-tool-match-row">
                  <button
                    type="button"
                    className="rp-tool-file-link rp-mono"
                    onClick={() => onOpenFile?.(match.path)}
                  >
                    {match.path}
                    {match.line !== undefined ? `:${match.line}` : ''}
                  </button>
                  <span className="rp-tool-match-preview rp-mono rp-truncate">{match.preview}</span>
                </li>
              ))}
            </ul>
          )}

          {/* Read / Tree / CodeMap preview */}
          {(kind === 'read' || kind === 'tree' || kind === 'codemap') && tool.contentPreview && (
            <div className="rp-tool-preview-wrap">
              {tool.filePath && onOpenFile && (
                <div className="rp-tool-preview-bar">
                  <button
                    type="button"
                    className="rp-tool-file-link rp-mono"
                    onClick={() => onOpenFile(tool.filePath!)}
                  >
                    {tool.filePath}
                  </button>
                  {tool.lineRange && <span className="rp-tool-chip rp-mono">{tool.lineRange}</span>}
                </div>
              )}
              <pre className="rp-tool-pre rp-mono">{tool.contentPreview}</pre>
            </div>
          )}

          {/* Git / Worktree card */}
          {(kind === 'git' || kind === 'worktree') && (
            <div className="rp-tool-kv-stack">
              {tool.branch && (
                <div className="rp-tool-kv-line">
                  <span className="rp-muted">Branch</span>
                  <span className="rp-mono">{tool.branch}</span>
                </div>
              )}
              {tool.worktreePath && (
                <div className="rp-tool-kv-line">
                  <span className="rp-muted">Worktree</span>
                  <span className="rp-mono">{tool.worktreePath}</span>
                </div>
              )}
              {tool.diffText && <UnifiedDiffView filePath={tool.filePath} diffText={tool.diffText} />}
              {tool.resultText && <pre className="rp-tool-pre rp-mono">{tool.resultText}</pre>}
            </div>
          )}

          {/* Sub-agent Run specialized card */}
          {kind === 'subagent' && (
            <div className="rp-tool-subagent">
              <div className="rp-tool-subagent-info">
                <LayersIcon size={13} />
                <span>{tool.childSessionTitle ?? 'Child Agent Session'}</span>
                {tool.childProviderId && (
                  <span className="rp-kind-chip">{tool.childProviderId.toUpperCase()}</span>
                )}
              </div>
              {tool.childSessionId && onOpenChildSession && (
                <button
                  type="button"
                  className="rp-btn rp-btn-subtle rp-btn-xs"
                  onClick={() => onOpenChildSession(tool.childSessionId!)}
                >
                  Open Child Thread
                </button>
              )}
              {tool.resultText && <pre className="rp-tool-pre rp-mono">{tool.resultText}</pre>}
            </div>
          )}

          {/* MCP / Generic fallback payload */}
          {(kind === 'mcp' || kind === 'generic') && (
            <div className="rp-tool-kv-stack">
              {tool.argumentsJson && (
                <div>
                  <div className="rp-tool-subhead">Arguments</div>
                  <pre className="rp-tool-pre rp-mono">{tool.argumentsJson}</pre>
                </div>
              )}
              {tool.resultText && (
                <div>
                  <div className="rp-tool-subhead">Result</div>
                  <pre className="rp-tool-pre rp-mono">{tool.resultText}</pre>
                </div>
              )}
            </div>
          )}
        </div>
      )}
    </div>
  );
}
