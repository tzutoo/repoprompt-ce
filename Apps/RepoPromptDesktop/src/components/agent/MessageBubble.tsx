import { Fragment, useMemo, useState } from 'react';
import { MermaidPreview } from '../MermaidPreview';
import {
  AlertTriangleIcon,
  ArrowRightLeftIcon,
  CheckIcon,
  ChevronDownIcon,
  ChevronRightIcon,
  CopyIcon,
  GearIcon,
  PaperclipIcon,
  RefreshIcon,
} from '../icons';
import {
  BrainIcon,
  ClockIcon,
  FileTextIcon,
  ImageIcon,
  WorkflowIcon,
} from './agentIcons';
import {
  ComposerAttachment,
  MarkdownBlock,
  countTextLines,
  formatBytesCompact,
  formatElapsedTime,
  parseInlineMarkdown,
  parseMarkdownBlocks,
  shouldAutoCollapseAssistantReply,
  slicePreviewLines,
} from './agentModels';
import { useAgentPaneStore } from './agentPaneStore';

export interface MessageBubbleProps {
  id: string;
  role: 'user' | 'assistant' | 'thinking' | 'system' | 'error';
  text: string;
  providerBadge?: string;
  timestampISO?: string;
  isLatestAssistant?: boolean;
  isStreaming?: boolean;
  thinkingElapsedMs?: number;
  attachments?: ComposerAttachment[];
  fileTags?: string[];
  workflowName?: string | null;
  handoffFrom?: string | null;
  onClickFileTag?: (path: string) => void;
  onRetry?: () => void;
  onOpenSettings?: () => void;
}

function InlineMarkdownText({
  text,
  onClickFileTag,
}: {
  text: string;
  onClickFileTag?: (path: string) => void;
}) {
  const tokens = useMemo(() => parseInlineMarkdown(text), [text]);
  return (
    <>
      {tokens.map((tok, idx) => {
        switch (tok.type) {
          case 'bold':
            return <strong key={idx}>{tok.value}</strong>;
          case 'italic':
            return <em key={idx}>{tok.value}</em>;
          case 'strike':
            return <del key={idx}>{tok.value}</del>;
          case 'code':
            return (
              <code key={idx} className="rp-md-inline-code rp-mono">
                {tok.value}
              </code>
            );
          case 'link':
            return (
              <a
                key={idx}
                href={tok.href}
                target="_blank"
                rel="noopener noreferrer"
                className="rp-md-link"
              >
                {tok.label}
              </a>
            );
          case 'fileTag':
            return (
              <button
                key={idx}
                type="button"
                className="rp-inline-file-pill rp-mono"
                onClick={() => onClickFileTag?.(tok.path)}
                title={`Inspect ${tok.path}`}
              >
                <FileTextIcon size={11} />
                <span>@{tok.path}</span>
              </button>
            );
          default:
            return <Fragment key={idx}>{tok.value}</Fragment>;
        }
      })}
    </>
  );
}

function CodeBlockView({
  language,
  code,
  isMermaid,
}: {
  language: string;
  code: string;
  isMermaid: boolean;
}) {
  const [copied, setCopied] = useState(false);
  const [showRawMermaid, setShowRawMermaid] = useState(false);

  const handleCopy = async () => {
    try {
      await navigator.clipboard?.writeText(code);
      setCopied(true);
      setTimeout(() => setCopied(false), 1400);
    } catch {
      // Ignore clipboard failures in restricted environments.
    }
  };

  return (
    <div className="rp-md-code-block">
      <div className="rp-md-code-header">
        <span className="rp-md-code-lang rp-mono">{language || 'text'}</span>
        <div className="rp-md-code-actions">
          {isMermaid && (
            <button
              type="button"
              className="rp-md-code-btn"
              onClick={() => setShowRawMermaid((v) => !v)}
            >
              {showRawMermaid ? 'Diagram' : 'Source'}
            </button>
          )}
          <button
            type="button"
            className="rp-md-code-btn"
            onClick={() => void handleCopy()}
            title="Copy code"
          >
            {copied ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
            <span>{copied ? 'Copied' : 'Copy'}</span>
          </button>
        </div>
      </div>

      {isMermaid && !showRawMermaid ? (
        <div className="rp-md-mermaid-embed">
          <MermaidPreview source={code} isRawMermaid />
        </div>
      ) : (
        <pre className="rp-md-pre rp-mono">
          <code>{code}</code>
        </pre>
      )}
    </div>
  );
}

function MarkdownBlocksRenderer({
  blocks,
  onClickFileTag,
}: {
  blocks: MarkdownBlock[];
  onClickFileTag?: (path: string) => void;
}) {
  return (
    <div className="rp-md-root">
      {blocks.map((block, index) => {
        switch (block.type) {
          case 'heading': {
            const level = Math.min(6, Math.max(1, block.level));
            return (
              <div key={index} className={`rp-md-heading level-${level}`} role="heading" aria-level={level}>
                <InlineMarkdownText text={block.text} onClickFileTag={onClickFileTag} />
              </div>
            );
          }
          case 'code':
            return (
              <CodeBlockView
                key={index}
                language={block.language}
                code={block.code}
                isMermaid={block.isMermaid}
              />
            );
          case 'blockquote':
            return (
              <blockquote key={index} className="rp-md-blockquote">
                <InlineMarkdownText text={block.text} onClickFileTag={onClickFileTag} />
              </blockquote>
            );
          case 'hr':
            return <hr key={index} className="rp-md-hr" />;
          case 'list': {
            const ListTag = block.ordered ? 'ol' : 'ul';
            return (
              <ListTag key={index} className={`rp-md-list ${block.ordered ? 'is-ordered' : 'is-unordered'}`}>
                {block.items.map((item, liIdx) => (
                  <li key={liIdx} className={item.checked !== null ? 'is-task-item' : undefined}>
                    {item.checked !== null && (
                      <input
                        type="checkbox"
                        checked={item.checked}
                        readOnly
                        className="rp-md-task-checkbox"
                        aria-label={item.checked ? 'Completed task' : 'Open task'}
                      />
                    )}
                    <span>
                      <InlineMarkdownText text={item.text} onClickFileTag={onClickFileTag} />
                    </span>
                  </li>
                ))}
              </ListTag>
            );
          }
          case 'table':
            return (
              <div key={index} className="rp-md-table-wrap">
                <table className="rp-md-table">
                  <thead>
                    <tr>
                      {block.headers.map((h, hIdx) => (
                        <th key={hIdx}>
                          <InlineMarkdownText text={h} onClickFileTag={onClickFileTag} />
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {block.rows.map((row, rIdx) => (
                      <tr key={rIdx}>
                        {row.map((cell, cIdx) => (
                          <td key={cIdx}>
                            <InlineMarkdownText text={cell} onClickFileTag={onClickFileTag} />
                          </td>
                        ))}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            );
          default:
            return (
              <p key={index} className="rp-md-p">
                {block.text.split('\n').map((line, lIdx, arr) => (
                  <Fragment key={lIdx}>
                    <InlineMarkdownText text={line} onClickFileTag={onClickFileTag} />
                    {lIdx < arr.length - 1 && <br />}
                  </Fragment>
                ))}
              </p>
            );
        }
      })}
    </div>
  );
}

function formatShortTime(iso?: string): string {
  if (!iso) return '';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return '';
  return date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}

export function MessageBubble({
  id,
  role,
  text,
  providerBadge,
  timestampISO,
  isLatestAssistant = false,
  isStreaming = false,
  thinkingElapsedMs,
  attachments,
  fileTags,
  workflowName,
  handoffFrom,
  onClickFileTag,
  onRetry,
  onOpenSettings,
}: MessageBubbleProps) {
  const expandedReplyIds = useAgentPaneStore((s) => s.expandedReplyIds);
  const toggleReplyExpanded = useAgentPaneStore((s) => s.toggleReplyExpanded);
  const expandedThinkingIds = useAgentPaneStore((s) => s.expandedThinkingIds);
  const toggleThinkingExpanded = useAgentPaneStore((s) => s.toggleThinkingExpanded);

  const [copiedReply, setCopiedReply] = useState(false);

  const autoCollapse = role === 'assistant' && shouldAutoCollapseAssistantReply(text, isLatestAssistant);
  const isExpanded = expandedReplyIds[id] ?? !autoCollapse;
  const totalLines = useMemo(() => countTextLines(text), [text]);
  const { preview, hiddenLineCount } = useMemo(() => slicePreviewLines(text), [text]);
  const renderedAssistantText = autoCollapse && !isExpanded ? preview : text;
  const assistantBlocks = useMemo(
    () => (role === 'assistant' ? parseMarkdownBlocks(renderedAssistantText) : []),
    [role, renderedAssistantText],
  );

  // 1. User Bubble: right-aligned, border-radius 20px, --rp-user-bubble-bg / --rp-light-blue
  if (role === 'user') {
    return (
      <div className="rp-ap-row is-user">
        <div className="rp-ap-user-stack">
          {attachments && attachments.length > 0 && (
            <div className="rp-ap-user-attachments">
              {attachments.map((att) => (
                <div key={att.id} className="rp-ap-attachment-chip">
                  {att.kind === 'image' && att.previewUrl ? (
                    <img src={att.previewUrl} alt={att.name} className="rp-ap-att-thumb" />
                  ) : att.kind === 'image' ? (
                    <ImageIcon size={13} />
                  ) : (
                    <PaperclipIcon size={13} />
                  )}
                  <span className="rp-truncate">{att.name}</span>
                  <span className="rp-ap-att-size">{formatBytesCompact(att.sizeBytes)}</span>
                </div>
              ))}
            </div>
          )}

          <div className="rp-ap-user-bubble">
            {(workflowName || (fileTags && fileTags.length > 0)) && (
              <div className="rp-ap-user-meta-pills">
                {workflowName && (
                  <span className="rp-ap-workflow-badge">
                    <WorkflowIcon size={11} />
                    <span>{workflowName}</span>
                  </span>
                )}
                {fileTags?.map((path) => (
                  <button
                    key={path}
                    type="button"
                    className="rp-inline-file-pill rp-mono"
                    onClick={() => onClickFileTag?.(path)}
                  >
                    <FileTextIcon size={11} />
                    <span>@{path}</span>
                  </button>
                ))}
              </div>
            )}

            <div className="rp-ap-user-text">
              {text.split('\n').map((line, idx, arr) => (
                <Fragment key={idx}>
                  <InlineMarkdownText text={line} onClickFileTag={onClickFileTag} />
                  {idx < arr.length - 1 && <br />}
                </Fragment>
              ))}
            </div>

            {handoffFrom && (
              <div className="rp-ap-handoff-footer">
                <ArrowRightLeftIcon size={11} />
                <span>Handed off from {handoffFrom}</span>
              </div>
            )}
          </div>

          {timestampISO && <span className="rp-ap-timestamp">{formatShortTime(timestampISO)}</span>}
        </div>
      </div>
    );
  }

  // 2. Thinking / Reasoning Trace Bubble: --rp-thinking-bg + 3px left accent bar
  if (role === 'thinking') {
    const isThinkingOpen = expandedThinkingIds[id] ?? false;
    return (
      <div className="rp-ap-row is-thinking">
        <div className="rp-ap-thinking-bubble">
          <button
            type="button"
            className="rp-ap-thinking-header"
            onClick={() => toggleThinkingExpanded(id)}
            aria-expanded={isThinkingOpen}
          >
            <BrainIcon size={13} />
            <span className="rp-ap-thinking-label">Thinking trace</span>
            <span className="rp-ap-thinking-time rp-mono">
              <ClockIcon size={11} />
              <span>{formatElapsedTime(thinkingElapsedMs)}</span>
            </span>
            <span className="rp-tool-chevron">
              {isThinkingOpen ? <ChevronDownIcon size={12} /> : <ChevronRightIcon size={12} />}
            </span>
          </button>
          {isThinkingOpen && <div className="rp-ap-thinking-body">{text}</div>}
        </div>
      </div>
    );
  }

  // 3. System / Error Messages: centered compact banner cards
  if (role === 'system' || role === 'error') {
    return (
      <div className="rp-ap-row is-centered">
        <div className={`rp-ap-banner-card is-${role}`} role={role === 'error' ? 'alert' : 'status'}>
          <div className="rp-ap-banner-content">
            {role === 'error' && <AlertTriangleIcon size={14} className="rp-ap-banner-icon" />}
            <span>{text}</span>
          </div>
          {role === 'error' && (onRetry || onOpenSettings) && (
            <div className="rp-ap-banner-actions">
              {onRetry && (
                <button type="button" className="rp-btn rp-btn-subtle rp-btn-xs" onClick={onRetry}>
                  <RefreshIcon size={11} />
                  <span>Retry</span>
                </button>
              )}
              {onOpenSettings && (
                <button
                  type="button"
                  className="rp-btn rp-btn-ghost rp-btn-xs"
                  onClick={onOpenSettings}
                >
                  <GearIcon size={11} />
                  <span>Settings</span>
                </button>
              )}
            </div>
          )}
        </div>
      </div>
    );
  }

  // 4. Assistant Message: full-width inline rich GFM markdown + auto-collapse >10 lines
  const handleCopyAssistant = async () => {
    try {
      await navigator.clipboard?.writeText(text);
      setCopiedReply(true);
      setTimeout(() => setCopiedReply(false), 1400);
    } catch {
      // Ignore clipboard failures.
    }
  };

  return (
    <div className="rp-ap-row is-assistant">
      <div className="rp-ap-assistant-block">
        <div className="rp-ap-assistant-header">
          <span className="rp-ap-provider-label">{providerBadge ?? 'Assistant'}</span>
          {isStreaming && (
            <span className="rp-ap-streaming-pill">
              <span className="rp-tool-spinner" />
              <span>Streaming</span>
            </span>
          )}
          {timestampISO && <span className="rp-ap-timestamp">{formatShortTime(timestampISO)}</span>}
          <button
            type="button"
            className="rp-ap-copy-reply-btn"
            onClick={() => void handleCopyAssistant()}
            title="Copy message"
          >
            {copiedReply ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
          </button>
        </div>

        <div className={`rp-ap-assistant-body ${autoCollapse && !isExpanded ? 'is-collapsed' : ''}`}>
          <MarkdownBlocksRenderer blocks={assistantBlocks} onClickFileTag={onClickFileTag} />
        </div>

        {autoCollapse && (
          <button
            type="button"
            className="rp-ap-collapse-toggle"
            onClick={() => toggleReplyExpanded(id, false)}
          >
            {isExpanded ? (
              <span>Show less</span>
            ) : (
              <span>
                Show more ({hiddenLineCount} {hiddenLineCount === 1 ? 'line' : 'lines'} · {totalLines} total)
              </span>
            )}
          </button>
        )}
      </div>
    </div>
  );
}
