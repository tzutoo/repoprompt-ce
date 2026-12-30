import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { getProviderBadge, useWorkbenchStore } from '../../store/workbenchStore';
import { formatShortcut } from '../../theme/shortcuts';
import { ShieldIcon, SparklesIcon } from '../icons';
import { ArrowDownIcon } from './agentIcons';
import {
  TranscriptTimelineNode,
  compressConsecutiveNavigationTools,
} from './agentModels';
import { useAgentPaneStore } from './agentPaneStore';
import { ComposerChrome } from './ComposerChrome';
import { CompressedToolGroupCard } from './CompressedToolGroupCard';
import { LiveInteractionCard } from './InteractionCards';
import { MessageBubble } from './MessageBubble';
import { StatusPillsRow } from './StatusPillsRow';
import { ToolCardContainer } from './ToolCardContainer';
import './agentPane.css';

const PROMPT_STARTERS = [
  {
    title: 'Map architecture & key seams',
    prompt: 'Inspect the repository structure and summarize the core modules, entry points, and data flow.',
  },
  {
    title: 'Review uncommitted changes',
    prompt: 'Review my current git diff for bugs, edge cases, and missing unit tests.',
  },
  {
    title: 'Trace & fix a failing test',
    prompt: 'Run the focused test suite, diagnose any failures, and propose a minimal verified fix.',
  },
  {
    title: 'Draft implementation plan',
    prompt: 'Outline a step-by-step plan with invariants and validation commands before editing code.',
  },
] as const;

/**
 * Center Agent Pane (UI-2): Streaming Transcript, Tool Cards, Live Interactive Approval Cards,
 * Floating StatusPillsRow & ComposerChrome.
 */
export function AgentChatDetailView() {
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const providerPermissions = useWorkbenchStore((s) => s.providerPermissions);
  const sessionMeta = useWorkbenchStore((s) => s.sessionMeta);
  const agentSessions = useWorkbenchStore((s) => s.agentSessions);

  const createAgentSession = useWorkbenchStore((s) => s.createAgentSession);
  const selectAgentSession = useWorkbenchStore((s) => s.selectAgentSession);
  const sendAgentMessage = useWorkbenchStore((s) => s.sendAgentMessage);
  const respondToAgentInteraction = useWorkbenchStore((s) => s.respondToAgentInteraction);
  const openFile = useWorkbenchStore((s) => s.openFile);
  const setContextDrawerOpen = useWorkbenchStore((s) => s.setContextDrawerOpen);
  const openModal = useWorkbenchStore((s) => s.openModal);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);
  const getEffectiveSessionTitle = useWorkbenchStore((s) => s.getEffectiveSessionTitle);

  const userMessageOverlays = useAgentPaneStore((s) => s.userMessageOverlays);
  const toolItemsBySession = useAgentPaneStore((s) => s.toolItemsBySession);
  const pendingInteractionsBySession = useAgentPaneStore((s) => s.pendingInteractionsBySession);
  const streamingBySession = useAgentPaneStore((s) => s.streamingBySession);
  const setDraft = useAgentPaneStore((s) => s.setDraft);

  const viewportRef = useRef<HTMLDivElement | null>(null);
  const bottomSentinelRef = useRef<HTMLDivElement | null>(null);
  const [isPinnedToBottom, setIsPinnedToBottom] = useState(true);
  const [hasUnseenBelow, setHasUnseenBelow] = useState(false);

  const providers = getMergedProviders();
  const sessionId = activeAgentSession?.summary.id ?? null;
  const currentProviderId = activeAgentSession?.summary.providerId ?? activeProviderId;
  const providerBadge = getProviderBadge(currentProviderId);

  const sessionTools = sessionId ? (toolItemsBySession[sessionId] ?? []) : [];
  const pendingInteractions = sessionId ? (pendingInteractionsBySession[sessionId] ?? []) : [];
  const streamingOverlay = sessionId ? (streamingBySession[sessionId] ?? null) : null;

  // Build provenance label if this session was created via Handoff
  const handoffSourceTitle = useMemo(() => {
    if (!sessionId) return null;
    const creatorId = sessionMeta[sessionId]?.creatorSessionId;
    if (!creatorId) return null;
    const creator = agentSessions.find((s) => s.id === creatorId);
    return creator ? getEffectiveSessionTitle(creator) : creatorId.slice(0, 8);
  }, [sessionId, sessionMeta, agentSessions, getEffectiveSessionTitle]);

  // Assemble normalized timeline (messages + v2 tool calls + compressed consecutive read groups)
  const timelineNodes = useMemo<TranscriptTimelineNode[]>(() => {
    if (!activeAgentSession) return [];
    const nodes: TranscriptTimelineNode[] = [];

    activeAgentSession.messages.forEach((entry, idx) => {
      const normalizedRole =
        entry.role === 'user' ||
        entry.role === 'assistant' ||
        entry.role === 'thinking' ||
        entry.role === 'system' ||
        entry.role === 'error'
          ? entry.role
          : 'assistant';

      const overlay = userMessageOverlays[entry.id];
      nodes.push({
        kind: 'message',
        entry,
        role: normalizedRole,
        attachments: overlay?.attachments,
        fileTags: overlay?.fileTags,
        workflowName: overlay?.workflowName,
        handoffFrom: idx === 0 && normalizedRole === 'user' ? (overlay?.handoffFrom ?? handoffSourceTitle) : overlay?.handoffFrom,
      });
    });

    for (const tool of sessionTools) {
      nodes.push({ kind: 'tool', tool });
    }

    return compressConsecutiveNavigationTools(nodes);
  }, [activeAgentSession, sessionTools, userMessageOverlays, handoffSourceTitle]);

  // Identify latest assistant message id for >10-line auto-collapse logic
  const latestAssistantId = useMemo(() => {
    if (!activeAgentSession) return null;
    for (let i = activeAgentSession.messages.length - 1; i >= 0; i -= 1) {
      const msg = activeAgentSession.messages[i];
      if (msg.role === 'assistant') return msg.id;
    }
    return null;
  }, [activeAgentSession]);

  const scrollToBottom = useCallback((behavior: ScrollBehavior = 'smooth') => {
    bottomSentinelRef.current?.scrollIntoView({ behavior, block: 'end' });
    setIsPinnedToBottom(true);
    setHasUnseenBelow(false);
  }, []);

  const handleViewportScroll = useCallback(() => {
    const el = viewportRef.current;
    if (!el) return;
    const distanceFromBottom = el.scrollHeight - el.scrollTop - el.clientHeight;
    const nearBottom = distanceFromBottom <= 64;
    setIsPinnedToBottom(nearBottom);
    if (nearBottom) {
      setHasUnseenBelow(false);
    }
  }, []);

  // Stick to bottom when new messages/tools/interactions arrive if user hasn't scrolled up
  const contentFingerprint = `${sessionId ?? ''}:${activeAgentSession?.messages.length ?? 0}:${sessionTools.length}:${pendingInteractions.length}:${streamingOverlay?.text.length ?? 0}`;

  useEffect(() => {
    if (isPinnedToBottom) {
      bottomSentinelRef.current?.scrollIntoView({ behavior: 'auto', block: 'end' });
    } else if (activeAgentSession && activeAgentSession.messages.length > 0) {
      setHasUnseenBelow(true);
    }
  }, [contentFingerprint]);

  // Reset scroll pin on session change
  useEffect(() => {
    setIsPinnedToBottom(true);
    setHasUnseenBelow(false);
    requestAnimationFrame(() => {
      bottomSentinelRef.current?.scrollIntoView({ behavior: 'auto', block: 'end' });
    });
  }, [sessionId]);

  const handleOpenFileTag = useCallback(
    (relativePath: string) => {
      void openFile(relativePath);
      setContextDrawerOpen(true);
    },
    [openFile, setContextDrawerOpen],
  );

  const handleRetryLastPrompt = useCallback(() => {
    if (!activeAgentSession) return;
    const lastUser = [...activeAgentSession.messages].reverse().find((m) => m.role === 'user');
    if (lastUser) {
      void sendAgentMessage(lastUser.text);
    }
  }, [activeAgentSession, sendAgentMessage]);

  const handlePickStarter = useCallback(
    (prompt: string) => {
      setDraft(prompt);
    },
    [setDraft],
  );

  return (
    <section className="rp-center-pane rp-ap-pane" aria-label="Agent Chat Workspace">
      {/* Transcript viewport with auto-scroll stick-to-bottom */}
      <div className="rp-ap-viewport-wrap">
        <div
          ref={viewportRef}
          className="rp-ap-transcript-viewport"
          onScroll={handleViewportScroll}
        >
          {activeAgentSession ? (
            timelineNodes.length > 0 || streamingOverlay || pendingInteractions.length > 0 ? (
              <div className="rp-ap-transcript-stream">
                {timelineNodes.map((node) => {
                  if (node.kind === 'compressed_tools') {
                    return (
                      <CompressedToolGroupCard
                        key={node.id}
                        id={node.id}
                        summaryLabel={node.summaryLabel}
                        tools={node.tools}
                        onOpenChildSession={(id) => void selectAgentSession(id)}
                        onOpenFile={handleOpenFileTag}
                      />
                    );
                  }
                  if (node.kind === 'tool') {
                    return (
                      <ToolCardContainer
                        key={node.tool.id}
                        tool={node.tool}
                        onOpenChildSession={(id) => void selectAgentSession(id)}
                        onOpenFile={handleOpenFileTag}
                      />
                    );
                  }
                  const { entry, role } = node;
                  return (
                    <MessageBubble
                      key={entry.id}
                      id={entry.id}
                      role={role}
                      text={entry.text}
                      providerBadge={providerBadge}
                      timestampISO={entry.timestampISO8601}
                      isLatestAssistant={role === 'assistant' && entry.id === latestAssistantId && !streamingOverlay}
                      thinkingElapsedMs={node.thinkingElapsedMs}
                      attachments={node.attachments}
                      fileTags={node.fileTags}
                      workflowName={node.workflowName}
                      handoffFrom={node.handoffFrom}
                      onClickFileTag={handleOpenFileTag}
                      onRetry={role === 'error' ? handleRetryLastPrompt : undefined}
                      onOpenSettings={
                        role === 'error' ? () => openModal('settings', 'cli-providers') : undefined
                      }
                    />
                  );
                })}

                {/* Live v2 streaming thinking & assistant turn overlay */}
                {streamingOverlay?.thinkingText && (
                  <MessageBubble
                    id={`streaming-thinking-${sessionId}`}
                    role="thinking"
                    text={streamingOverlay.thinkingText}
                    thinkingElapsedMs={streamingOverlay.thinkingElapsedMs}
                  />
                )}
                {streamingOverlay?.text && (
                  <MessageBubble
                    id={`streaming-assistant-${sessionId}`}
                    role="assistant"
                    text={streamingOverlay.text}
                    providerBadge={providerBadge}
                    isLatestAssistant
                    isStreaming
                    onClickFileTag={handleOpenFileTag}
                  />
                )}

                {/* Live Tail Interactive Cards (all 8 families, anchored beneath latest turn) */}
                {pendingInteractions.length > 0 && sessionId && (
                  <div className="rp-ap-interactions-tail" aria-label="Pending Agent Actions">
                    {pendingInteractions.map((interaction) => (
                      <LiveInteractionCard
                        key={interaction.id}
                        request={interaction}
                        onResolve={(decision) =>
                          void respondToAgentInteraction(sessionId, interaction, decision)
                        }
                      />
                    ))}
                  </div>
                )}

                <div ref={bottomSentinelRef} className="rp-ap-bottom-sentinel" />
              </div>
            ) : (
              /* Empty active session: prompt starters + shortcut hints */
              <div className="rp-ap-empty-state">
                <div className="rp-ap-empty-badge">
                  <SparklesIcon size={20} />
                </div>
                <h2>Ready in {providerBadge}</h2>
                <p>
                  Start with a suggestion below, tag workspace files with{' '}
                  <code className="rp-md-inline-code rp-mono">@</code>, or run slash commands with{' '}
                  <code className="rp-md-inline-code rp-mono">/</code>.
                </p>

                <div className="rp-ap-starters-grid">
                  {PROMPT_STARTERS.map((starter) => (
                    <button
                      key={starter.title}
                      type="button"
                      className="rp-ap-starter-card"
                      onClick={() => handlePickStarter(starter.prompt)}
                    >
                      <strong>{starter.title}</strong>
                      <span>{starter.prompt}</span>
                    </button>
                  ))}
                </div>

                <div className="rp-ap-shortcut-hints">
                  <span>
                    <kbd>{formatShortcut('focusComposer')}</kbd> Focus composer
                  </span>
                  <span>
                    <kbd>{formatShortcut('toggleContextDrawer')}</kbd> Context drawer
                  </span>
                  <span>
                    <kbd>{formatShortcut('navigationHudWindow')}</kbd> Quick switch
                  </span>
                  <span>
                    <kbd>{formatShortcut('stopActiveRun')}</kbd> Stop run
                  </span>
                </div>
              </div>
            )
          ) : (
            /* No session selected: quick provider cards (Pi, Antigravity, Codex, Claude, etc.) */
            <div className="rp-ap-empty-state is-wide">
              <div className="rp-ap-empty-badge">
                <SparklesIcon size={20} />
              </div>
              <h2>Start an Agent Session</h2>
              <p>
                Choose a runtime below or type directly in the composer to spin up a new session.
              </p>

              <div className="rp-ap-provider-grid">
                {providers.map((provider) => {
                  const perm = providerPermissions[provider.id] ?? provider.defaultPermission;
                  return (
                    <button
                      key={provider.id}
                      type="button"
                      className={`rp-ap-provider-card ${
                        provider.id === activeProviderId ? 'is-selected' : ''
                      }`}
                      onClick={() => void createAgentSession(provider.id)}
                    >
                      <div className="rp-ap-provider-card-top">
                        <span
                          className={`rp-status-dot ${
                            provider.available ? 'tone-green' : 'tone-gray'
                          }`}
                        />
                        <strong>{provider.displayName}</strong>
                        <span className="rp-kind-chip">{provider.kind.toUpperCase()}</span>
                      </div>
                      <span className="rp-ap-provider-card-sub">{provider.statusDetail}</span>
                      <div className="rp-ap-provider-card-foot">
                        <ShieldIcon size={11} />
                        <span>{perm}</span>
                      </div>
                    </button>
                  );
                })}
              </div>
            </div>
          )}
        </div>

        {/* Floating "Jump to latest" pill when user scrolls up */}
        {!isPinnedToBottom && activeAgentSession && (
          <button
            type="button"
            className={`rp-ap-jump-latest ${hasUnseenBelow ? 'has-unseen' : ''}`}
            onClick={() => scrollToBottom('smooth')}
          >
            <ArrowDownIcon size={12} />
            <span>{hasUnseenBelow ? 'New activity · Jump to latest' : 'Jump to latest'}</span>
          </button>
        )}
      </div>

      {/* Floating StatusPillsRow + Elevated ComposerChrome Dock */}
      <div className="rp-ap-composer-dock">
        <StatusPillsRow />
        <ComposerChrome />
      </div>
    </section>
  );
}
