import { useEffect, useMemo, useRef, useState } from 'react';
import type { DaemonTreeEntry } from '../../protocol/daemonClient';
import { getProviderBadge, useWorkbenchStore } from '../../store/workbenchStore';
import { formatShortcut } from '../../theme/shortcuts';
import { usePopover } from '../chrome/usePopover';
import {
  AlertTriangleIcon,
  CheckIcon,
  ChevronDownIcon,
  LockIcon,
  PaperclipIcon,
  SendIcon,
  ShieldIcon,
  StopIcon,
  XMarkIcon,
} from '../icons';
import {
  BrainIcon,
  FileTextIcon,
  ImageIcon,
  ZapIcon,
} from './agentIcons';
import {
  ComposerAttachment,
  SlashCommandItem,
  WORKFLOW_PRESETS,
  detectAtTrigger,
  detectSlashTrigger,
  filterSlashCommands,
  formatBytesCompact,
  fuzzyMatchFiles,
  getSlashCommandsForProvider,
  getThinkingLevelsForProvider,
} from './agentModels';
import { useAgentPaneStore } from './agentPaneStore';
import { AtFileAutocomplete } from './AtFileAutocomplete';
import { ProviderModelPickerPopover } from './ProviderModelPickerPopover';
import { SlashCommandAutocomplete } from './SlashCommandAutocomplete';

function ThinkingEffortPicker({ providerId }: { providerId: string }) {
  const { open, setOpen, containerRef } = usePopover(false);
  const thinkingLevelByProvider = useAgentPaneStore((s) => s.thinkingLevelByProvider);
  const setThinkingLevelForProvider = useAgentPaneStore((s) => s.setThinkingLevelForProvider);
  const getThinkingLevelForProvider = useAgentPaneStore((s) => s.getThinkingLevelForProvider);

  const levels = getThinkingLevelsForProvider(providerId);
  const currentId = thinkingLevelByProvider[providerId] ?? getThinkingLevelForProvider(providerId);
  const currentOption = levels.find((l) => l.id === currentId) ?? levels[0];

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-composer-chip ${open ? 'is-open' : ''}`}
        onClick={() => setOpen(!open)}
        title="Thinking / Reasoning Effort"
        aria-expanded={open}
      >
        <BrainIcon size={12} />
        <span>{currentOption?.label ?? currentId}</span>
        <ChevronDownIcon size={11} />
      </button>

      {open && (
        <div className="rp-popover position-top align-left rp-menu-popover rp-thinking-popover">
          <div className="rp-menu-section-label">
            {providerId === 'pi'
              ? 'Pi Thinking Level'
              : providerId === 'antigravity'
                ? 'Antigravity Thought Level'
                : 'Reasoning Effort'}
          </div>
          {levels.map((lvl) => {
            const selected = lvl.id === currentId;
            return (
              <button
                key={lvl.id}
                type="button"
                className={`rp-menu-item ${selected ? 'is-current' : ''}`}
                onClick={() => {
                  setThinkingLevelForProvider(providerId, lvl.id);
                  setOpen(false);
                }}
              >
                <span>{lvl.label}</span>
                {selected && <CheckIcon size={12} className="rp-menu-check" />}
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}

function PermissionsChipPopover({ providerId }: { providerId: string }) {
  const { open, setOpen, containerRef } = usePopover(false);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);
  const providerPermissions = useWorkbenchStore((s) => s.providerPermissions);
  const setProviderPermission = useWorkbenchStore((s) => s.setProviderPermission);

  const provider = getMergedProviders().find((p) => p.id === providerId);
  const options = provider?.permissionOptions ?? [
    { id: 'default', label: 'Default', description: 'Standard permission checks' },
  ];
  const currentLevel =
    providerPermissions[providerId] ?? provider?.defaultPermission ?? options[0].id;
  const currentOpt = options.find((o) => o.id === currentLevel) ?? options[0];

  const isElevated = Boolean(currentOpt?.elevated);
  const isLocked = currentLevel === 'mcpOnly' || currentLevel === 'readOnly';

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-composer-chip rp-perm-chip ${
          isElevated ? 'is-elevated' : isLocked ? 'is-locked' : ''
        } ${open ? 'is-open' : ''}`}
        onClick={() => setOpen(!open)}
        title={`Tools & Permissions: ${currentOpt?.label ?? currentLevel}`}
        aria-expanded={open}
      >
        {isElevated ? (
          <AlertTriangleIcon size={12} />
        ) : isLocked ? (
          <LockIcon size={12} />
        ) : (
          <ShieldIcon size={12} />
        )}
        <span>{currentOpt?.label ?? currentLevel}</span>
        <ChevronDownIcon size={11} />
      </button>

      {open && (
        <div className="rp-popover position-top align-left rp-perm-inline-popover">
          <div className="rp-popover-header">
            <span className="rp-popover-title">
              {getProviderBadge(providerId)} Permissions
            </span>
            <span className="rp-kind-chip">FAIL-CLOSED</span>
          </div>
          <div className="rp-popover-body">
            {options.map((opt) => {
              const selected = opt.id === currentLevel;
              return (
                <button
                  key={opt.id}
                  type="button"
                  className={`rp-perm-option-btn ${selected ? 'is-selected' : ''} ${
                    opt.elevated ? 'is-elevated' : ''
                  }`}
                  onClick={() => {
                    setProviderPermission(providerId, opt.id);
                    setOpen(false);
                  }}
                >
                  <div className="rp-perm-option-top">
                    <strong>{opt.label}</strong>
                    {opt.elevated && <span className="rp-kind-chip">ELEVATED</span>}
                    {selected && <CheckIcon size={12} className="rp-menu-check" />}
                  </div>
                  <span className="rp-muted-note">{opt.description}</span>
                </button>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
}

function filesToComposerAttachments(files: FileList | File[]): ComposerAttachment[] {
  const list = Array.from(files);
  return list.map((file, idx) => {
    const isImage = file.type.startsWith('image/');
    let previewUrl: string | undefined;
    if (isImage && typeof URL !== 'undefined' && typeof URL.createObjectURL === 'function') {
      try {
        previewUrl = URL.createObjectURL(file);
      } catch {
        previewUrl = undefined;
      }
    }
    const maybePath = (file as File & { path?: unknown }).path;
    return {
      id: `att-${Date.now()}-${idx}-${Math.random().toString(36).slice(2, 6)}`,
      name: file.name || (isImage ? `pasted-image-${idx + 1}.png` : `attachment-${idx + 1}`),
      mimeType: file.type || 'application/octet-stream',
      sizeBytes: file.size,
      kind: isImage ? 'image' : 'file',
      previewUrl,
      localPath: typeof maybePath === 'string' && maybePath.length > 0 ? maybePath : undefined,
    };
  });
}

export function ComposerChrome() {
  const client = useWorkbenchStore((s) => s.client);
  const connected = useWorkbenchStore((s) => s.connected);
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const activeModelId = useWorkbenchStore((s) => s.activeModelId);
  const tree = useWorkbenchStore((s) => s.tree);
  const composerFocusNonce = useWorkbenchStore((s) => s.composerFocusNonce);
  const createAgentSession = useWorkbenchStore((s) => s.createAgentSession);
  const sendAgentMessage = useWorkbenchStore((s) => s.sendAgentMessage);
  const compactActiveAgentSession = useWorkbenchStore((s) => s.compactActiveAgentSession);
  const stopActiveAgentSession = useWorkbenchStore((s) => s.stopActiveAgentSession);
  const handoffSession = useWorkbenchStore((s) => s.handoffSession);
  const refreshProviders = useWorkbenchStore((s) => s.refreshProviders);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);

  const draft = useAgentPaneStore((s) => s.draft);
  const attachments = useAgentPaneStore((s) => s.attachments);
  const attachmentNotice = useAgentPaneStore((s) => s.attachmentNotice);
  const fileTags = useAgentPaneStore((s) => s.fileTags);
  const stagedSlashCommand = useAgentPaneStore((s) => s.stagedSlashCommand);
  const daemonSlashCommands = useAgentPaneStore((s) => s.daemonSlashCommands);
  const activeModelByProvider = useAgentPaneStore((s) => s.activeModelByProvider);
  const thinkingLevelByProvider = useAgentPaneStore((s) => s.thinkingLevelByProvider);
  const selectedWorkflowId = useAgentPaneStore((s) => s.selectedWorkflowId);
  const setDraft = useAgentPaneStore((s) => s.setDraft);
  const addAttachments = useAgentPaneStore((s) => s.addAttachments);
  const removeAttachment = useAgentPaneStore((s) => s.removeAttachment);
  const clearAttachmentNotice = useAgentPaneStore((s) => s.clearAttachmentNotice);
  const addFileTag = useAgentPaneStore((s) => s.addFileTag);
  const removeFileTag = useAgentPaneStore((s) => s.removeFileTag);
  const setStagedSlashCommand = useAgentPaneStore((s) => s.setStagedSlashCommand);
  const setDaemonSlashCommands = useAgentPaneStore((s) => s.setDaemonSlashCommands);
  const clearComposer = useAgentPaneStore((s) => s.clearComposer);
  const recordUserMessageOverlay = useAgentPaneStore((s) => s.recordUserMessageOverlay);

  const textareaRef = useRef<HTMLTextAreaElement | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  const [cursorPos, setCursorPos] = useState(0);
  const [highlightedIdx, setHighlightedIdx] = useState(0);
  const [dismissedTriggerKey, setDismissedTriggerKey] = useState<string | null>(null);
  const [isDragOver, setIsDragOver] = useState(false);

  const currentProviderId = activeAgentSession?.summary.providerId ?? activeProviderId;
  const currentProvider = getMergedProviders().find((p) => p.id === currentProviderId);
  const isRunning = activeAgentSession?.summary.status === 'running';
  const supportsSteer = Boolean(currentProvider?.supportsSteer);

  // Focus composer on Mod+L nonce bump
  useEffect(() => {
    if (composerFocusNonce > 0) {
      textareaRef.current?.focus();
    }
  }, [composerFocusNonce]);

  // Auto-resize textarea cleanly
  useEffect(() => {
    const el = textareaRef.current;
    if (!el) return;
    el.style.height = 'auto';
    const nextHeight = Math.max(44, Math.min(200, el.scrollHeight));
    el.style.height = `${nextHeight}px`;
  }, [draft]);

  // Detect @ or / triggers
  const slashTrigger = useMemo(() => detectSlashTrigger(draft, cursorPos), [draft, cursorPos]);
  const atTrigger = useMemo(
    () => (slashTrigger ? null : detectAtTrigger(draft, cursorPos)),
    [slashTrigger, draft, cursorPos],
  );
  const activeTrigger = slashTrigger ?? atTrigger;
  const triggerKey = activeTrigger
    ? `${activeTrigger.kind}:${activeTrigger.startIndex}:${activeTrigger.query}`
    : null;
  const showAutocomplete = Boolean(activeTrigger && triggerKey !== dismissedTriggerKey);

  // Hydrate live Pi / daemon slash commands from agent.commands.list
  const activeSessionId = activeAgentSession?.summary.id;
  useEffect(() => {
    if (!connected) return;
    let cancelled = false;
    void client
      .agentCommandsList({ sessionId: activeSessionId, providerId: currentProviderId })
      .then((res) => {
        if (cancelled || !Array.isArray(res?.commands)) return;
        const mapped: SlashCommandItem[] = res.commands
          .filter((c) => c && typeof c.name === 'string' && c.name.trim().length > 0)
          .map((c) => {
            const cleanName = c.name.replace(/^\/+/, '');
            const source: 'builtin' | 'pi' = c.source === 'builtin' ? 'builtin' : 'pi';
            return {
              id: `daemon-${cleanName}`,
              command: `/${cleanName}`,
              label: cleanName,
              description: c.description?.trim() || `Run /${cleanName}`,
              source,
              stageable: true,
            };
          });
        setDaemonSlashCommands(mapped);
      })
      .catch(() => {
        // Gracefully ignore when connected to a v1 daemon without agent.commands.list.
      });
    return () => {
      cancelled = true;
    };
  }, [connected, client, activeSessionId, currentProviderId, setDaemonSlashCommands]);

  const atMatches = useMemo(
    () => (atTrigger ? fuzzyMatchFiles(tree, atTrigger.query, 10) : []),
    [atTrigger, tree],
  );
  const slashMatches = useMemo(() => {
    if (!slashTrigger) return [];
    const base = getSlashCommandsForProvider(currentProviderId);
    const seen = new Set(base.map((c) => c.command.toLowerCase()));
    const merged = [...base];
    for (const cmd of daemonSlashCommands) {
      if (cmd.source === 'pi' && currentProviderId.toLowerCase() !== 'pi') continue;
      if (!seen.has(cmd.command.toLowerCase())) {
        seen.add(cmd.command.toLowerCase());
        merged.push(cmd);
      }
    }
    return filterSlashCommands(merged, slashTrigger.query);
  }, [slashTrigger, currentProviderId, daemonSlashCommands]);

  useEffect(() => {
    setHighlightedIdx(0);
  }, [triggerKey]);

  const handleSelectAtFile = (entry: DaemonTreeEntry) => {
    if (!atTrigger) return;
    const before = draft.slice(0, atTrigger.startIndex);
    const after = draft.slice(atTrigger.endIndex);
    const insertion = `@${entry.relativePath} `;
    const nextDraft = `${before}${insertion}${after}`;
    setDraft(nextDraft);
    addFileTag(entry.relativePath);
    const nextPos = before.length + insertion.length;
    setCursorPos(nextPos);
    requestAnimationFrame(() => {
      if (textareaRef.current) {
        textareaRef.current.focus();
        textareaRef.current.setSelectionRange(nextPos, nextPos);
      }
    });
  };

  const handleSelectSlashCommand = (cmd: SlashCommandItem) => {
    if (!slashTrigger) return;
    if (cmd.id === 'clear') {
      clearComposer();
      setCursorPos(0);
      return;
    }
    if (cmd.id === 'handoff' && activeAgentSession) {
      clearComposer();
      void handoffSession(activeAgentSession.summary.id);
      return;
    }
    if ((cmd.id === 'compact' || cmd.id === 'pi-compact' || cmd.command === '/compact') && activeAgentSession) {
      const remaining = draft.slice(slashTrigger.endIndex).trim();
      clearComposer();
      setCursorPos(0);
      void compactActiveAgentSession(remaining || undefined);
      return;
    }
    if (cmd.id === 'pi-models') {
      clearComposer();
      setCursorPos(0);
      void refreshProviders();
      return;
    }
    if (cmd.stageable) {
      setStagedSlashCommand(cmd);
      const remaining = draft.slice(slashTrigger.endIndex).trimStart();
      setDraft(remaining);
      setCursorPos(0);
    } else {
      const next = `${cmd.command} `;
      setDraft(next);
      setCursorPos(next.length);
    }
    requestAnimationFrame(() => textareaRef.current?.focus());
  };

  const handleSend = async () => {
    const trimmed = draft.trim();
    const hasPayload = Boolean(trimmed || stagedSlashCommand || attachments.length > 0);
    if (!hasPayload) return;

    // Intercept explicit /compact or /pi-compact commands for active sessions
    const isStagedCompact =
      stagedSlashCommand &&
      (stagedSlashCommand.command === '/compact' || stagedSlashCommand.command === '/pi-compact');
    const inlineCompactMatch = !stagedSlashCommand
      ? trimmed.match(/^\/(?:compact|pi-compact)(?:\s+([\s\S]*))?$/i)
      : null;
    if ((isStagedCompact || inlineCompactMatch) && activeAgentSession) {
      const instructions = (isStagedCompact ? trimmed : inlineCompactMatch?.[1] ?? '').trim();
      clearComposer();
      setCursorPos(0);
      await compactActiveAgentSession(instructions || undefined);
      return;
    }

    const workflow = WORKFLOW_PRESETS.find((w) => w.id === selectedWorkflowId) ?? null;

    // Compose clean text payload compatible with v1 DaemonClient while preserving metadata overlay
    const parts: string[] = [];
    if (stagedSlashCommand) {
      parts.push(stagedSlashCommand.command);
    }
    if (trimmed) {
      parts.push(trimmed);
    }
    const finalText = parts.join(' ').trim() || `[${attachments.length} attachment(s)]`;

    const snapshotAttachments = [...attachments];
    const snapshotTags = [...fileTags];

    if (!activeAgentSession) {
      await createAgentSession(activeProviderId);
    }

    const sessionBefore = useWorkbenchStore.getState().activeAgentSession;
    const resolvedProviderId = sessionBefore?.summary.providerId ?? currentProviderId;
    const nextMsgIndex = sessionBefore?.messages.length ?? 0;

    const selectedModel = activeModelByProvider[resolvedProviderId] ?? activeModelId;
    const selectedThinking = thinkingLevelByProvider[resolvedProviderId];
    const attachmentPaths = snapshotAttachments
      .map((a) => a.localPath)
      .filter((p): p is string => Boolean(p));
    const shouldSteer = Boolean(isRunning && supportsSteer);

    clearComposer();
    setCursorPos(0);

    await sendAgentMessage(finalText, {
      ...(selectedModel ? { model: selectedModel } : {}),
      ...(selectedThinking ? { thinkingLevel: selectedThinking } : {}),
      ...(attachmentPaths.length > 0 ? { attachments: attachmentPaths } : {}),
      ...(shouldSteer ? { steer: true } : {}),
    });

    const sessionAfter = useWorkbenchStore.getState().activeAgentSession;
    const sentMsg =
      sessionAfter?.messages[nextMsgIndex] ??
      [...(sessionAfter?.messages ?? [])].reverse().find((m) => m.role === 'user');
    if (sentMsg && (snapshotAttachments.length > 0 || snapshotTags.length > 0 || workflow)) {
      recordUserMessageOverlay(sentMsg.id, {
        attachments: snapshotAttachments.length > 0 ? snapshotAttachments : undefined,
        fileTags: snapshotTags.length > 0 ? snapshotTags : undefined,
        workflowName: workflow?.name ?? null,
      });
    }
  };

  const handleKeyDown = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if (showAutocomplete && activeTrigger) {
      const listLen = activeTrigger.kind === 'at' ? atMatches.length : slashMatches.length;
      if (e.key === 'Escape') {
        e.preventDefault();
        setDismissedTriggerKey(triggerKey);
        return;
      }
      if (e.key === 'ArrowDown' && listLen > 0) {
        e.preventDefault();
        setHighlightedIdx((prev) => (prev + 1) % listLen);
        return;
      }
      if (e.key === 'ArrowUp' && listLen > 0) {
        e.preventDefault();
        setHighlightedIdx((prev) => (prev - 1 + listLen) % listLen);
        return;
      }
      if ((e.key === 'Enter' || e.key === 'Tab') && listLen > 0) {
        e.preventDefault();
        if (activeTrigger.kind === 'at') {
          const picked = atMatches[highlightedIdx];
          if (picked) handleSelectAtFile(picked.entry);
        } else {
          const picked = slashMatches[highlightedIdx];
          if (picked) handleSelectSlashCommand(picked);
        }
        return;
      }
    }

    if (e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault();
      void handleSend();
    }
  };

  const handlePaste = (e: React.ClipboardEvent<HTMLTextAreaElement>) => {
    const items = e.clipboardData?.files;
    if (items && items.length > 0) {
      const incoming = filesToComposerAttachments(items);
      if (incoming.length > 0) {
        addAttachments(incoming, currentProviderId);
      }
    }
  };

  const handleDrop = (e: React.DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setIsDragOver(false);
    if (e.dataTransfer?.files && e.dataTransfer.files.length > 0) {
      const incoming = filesToComposerAttachments(e.dataTransfer.files);
      addAttachments(incoming, currentProviderId);
    }
  };

  const canSend = Boolean(draft.trim() || stagedSlashCommand || attachments.length > 0);

  return (
    <div
      className={`rp-ap-composer-chrome ${isDragOver ? 'is-drag-over' : ''}`}
      onDragOver={(e) => {
        e.preventDefault();
        if (!isDragOver) setIsDragOver(true);
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node)) {
          setIsDragOver(false);
        }
      }}
      onDrop={handleDrop}
    >
      {/* Autocomplete popovers anchored cleanly above the composer */}
      {showAutocomplete && atTrigger && (
        <AtFileAutocomplete
          query={atTrigger.query}
          matches={atMatches}
          highlightedIndex={highlightedIdx}
          onSelect={handleSelectAtFile}
          onHoverIndex={setHighlightedIdx}
        />
      )}
      {showAutocomplete && slashTrigger && (
        <SlashCommandAutocomplete
          query={slashTrigger.query}
          commands={slashMatches}
          highlightedIndex={highlightedIdx}
          onSelect={handleSelectSlashCommand}
          onHoverIndex={setHighlightedIdx}
        />
      )}

      {/* Drag overlay */}
      {isDragOver && (
        <div className="rp-ap-drop-overlay" aria-hidden="true">
          <PaperclipIcon size={16} />
          <span>Drop images or files to attach to {getProviderBadge(currentProviderId)}</span>
        </div>
      )}

      {/* Pi 8-image / 8 MiB validation notice */}
      {attachmentNotice && (
        <div className="rp-inline-warn-banner rp-ap-att-notice" role="status">
          <AlertTriangleIcon size={13} />
          <span>{attachmentNotice}</span>
          <button
            type="button"
            className="rp-tiny-icon-btn"
            onClick={clearAttachmentNotice}
            aria-label="Dismiss attachment notice"
          >
            <XMarkIcon size={11} />
          </button>
        </div>
      )}

      {/* Attachment tray & @ file tags */}
      {(attachments.length > 0 || fileTags.length > 0) && (
        <div className="rp-ap-composer-tray">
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
              <button
                type="button"
                className="rp-ap-chip-remove"
                onClick={() => removeAttachment(att.id)}
                aria-label={`Remove ${att.name}`}
              >
                <XMarkIcon size={10} />
              </button>
            </div>
          ))}

          {fileTags.map((path) => (
            <div key={path} className="rp-inline-file-pill rp-mono">
              <FileTextIcon size={11} />
              <span className="rp-truncate">@{path}</span>
              <button
                type="button"
                className="rp-ap-chip-remove"
                onClick={() => removeFileTag(path)}
                aria-label={`Remove @${path}`}
              >
                <XMarkIcon size={10} />
              </button>
            </div>
          ))}
        </div>
      )}

      {/* Auto-resizing multiline textarea */}
      <textarea
        ref={textareaRef}
        className="rp-ap-composer-textarea"
        rows={2}
        placeholder={
          isRunning && supportsSteer
            ? `Steer ${getProviderBadge(currentProviderId)} mid-turn… (@ to tag files, / for commands)`
            : `Message ${getProviderBadge(currentProviderId)}… (@ to tag files, / for commands, Shift+Return newline)`
        }
        value={draft}
        onChange={(e) => {
          setDraft(e.target.value);
          setCursorPos(e.target.selectionStart ?? e.target.value.length);
          setDismissedTriggerKey(null);
        }}
        onSelect={(e) => {
          const target = e.target as HTMLTextAreaElement;
          setCursorPos(target.selectionStart ?? draft.length);
        }}
        onKeyDown={handleKeyDown}
        onPaste={handlePaste}
      />

      {/* Hidden native file input */}
      <input
        ref={fileInputRef}
        type="file"
        multiple
        className="rp-sr-only"
        onChange={(e) => {
          if (e.target.files && e.target.files.length > 0) {
            addAttachments(filesToComposerAttachments(e.target.files), currentProviderId);
            e.target.value = '';
          }
        }}
      />

      {/* Bottom control strip */}
      <div className="rp-ap-composer-controls">
        <div className="rp-ap-composer-left">
          <ProviderModelPickerPopover />
          <ThinkingEffortPicker providerId={currentProviderId} />
          <PermissionsChipPopover providerId={currentProviderId} />
        </div>

        <div className="rp-ap-composer-right">
          <button
            type="button"
            className="rp-icon-btn rp-icon-btn-sm"
            onClick={() => fileInputRef.current?.click()}
            title={
              currentProviderId === 'pi'
                ? 'Attach images or files (Pi limit: 8 images / 8 MiB)'
                : 'Attach images or files'
            }
            aria-label="Attach files"
          >
            <PaperclipIcon size={14} />
          </button>

          {isRunning && (
            <button
              type="button"
              className="rp-btn rp-btn-danger rp-btn-sm rp-ap-stop-btn"
              onClick={() => void stopActiveAgentSession()}
              title={`Stop active run (${formatShortcut('stopActiveRun')})`}
            >
              <StopIcon size={11} />
              <span>Stop</span>
            </button>
          )}

          {(!isRunning || supportsSteer) && (
            <button
              type="button"
              className={`rp-ap-send-btn ${isRunning && supportsSteer ? 'is-steer' : ''}`}
              onClick={() => void handleSend()}
              disabled={!canSend}
              aria-label={isRunning && supportsSteer ? 'Steer agent' : 'Send message'}
              title={
                isRunning && supportsSteer
                  ? 'Send steering input (Return)'
                  : 'Send message (Return)'
              }
            >
              {isRunning && supportsSteer ? <ZapIcon size={13} /> : <SendIcon size={14} />}
            </button>
          )}
        </div>
      </div>
    </div>
  );
}
