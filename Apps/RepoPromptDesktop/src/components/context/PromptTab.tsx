import { useEffect, useMemo, useRef, useState } from 'react';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { usePopover } from '../chrome/usePopover';
import {
  CheckIcon,
  CopyIcon,
  FolderIcon,
  GitBranchIcon,
  LayersIcon,
  PlusIcon,
  SlidersIcon,
  SparklesIcon,
  TrashIcon,
  XMarkIcon,
} from '../icons';
import { GitDiffPopover } from './GitDiffPopover';
import {
  CodeMapOption,
  FileTreeOption,
  copyTextToClipboard,
  estimateTextTokens,
  formatCompactTokens,
  useContextDrawerStore,
} from './contextDrawerStore';

const FILE_TREE_OPTIONS: { value: FileTreeOption; label: string; description: string }[] = [
  { value: 'none', label: 'None', description: 'Omit workspace file tree from copied prompt.' },
  { value: 'selected', label: 'Selected', description: 'Include tree scoped to selected files.' },
  { value: 'full', label: 'Full', description: 'Include full workspace directory hierarchy.' },
  { value: 'compact', label: 'Compact', description: 'Condensed paths list for tight budgets.' },
];

const CODEMAP_OPTIONS: { value: CodeMapOption; label: string; description: string }[] = [
  { value: 'none', label: 'None', description: 'Do not attach symbol codemaps.' },
  { value: 'auto', label: 'Auto', description: 'Attach codemaps for related workspace files.' },
  { value: 'selected', label: 'Selected', description: 'Attach codemaps for selected items only.' },
  { value: 'all', label: 'All', description: 'Include full workspace codemap overview.' },
];

export function PromptTab() {
  const promptText = useWorkbenchStore((s) => s.promptText);
  const updatePrompt = useWorkbenchStore((s) => s.updatePrompt);
  const exportFormat = useWorkbenchStore((s) => s.exportFormat);
  const setExportFormat = useWorkbenchStore((s) => s.setExportFormat);
  const refreshExport = useWorkbenchStore((s) => s.refreshExport);
  const lastExport = useWorkbenchStore((s) => s.lastExport);
  const vcsStatus = useWorkbenchStore((s) => s.vcsStatus);
  const selectedPaths = useWorkbenchStore((s) => s.selectedPaths);

  const activePresetId = useContextDrawerStore((s) => s.activePresetId);
  const customPresets = useContextDrawerStore((s) => s.customPresets);
  const getAllPresets = useContextDrawerStore((s) => s.getAllPresets);
  const selectCopyPreset = useContextDrawerStore((s) => s.selectCopyPreset);
  const addCustomPreset = useContextDrawerStore((s) => s.addCustomPreset);
  const storedPrompts = useContextDrawerStore((s) => s.storedPrompts);
  const activeStoredPromptIds = useContextDrawerStore((s) => s.activeStoredPromptIds);
  const saveStoredPrompt = useContextDrawerStore((s) => s.saveStoredPrompt);
  const deleteStoredPrompt = useContextDrawerStore((s) => s.deleteStoredPrompt);
  const toggleActiveStoredPrompt = useContextDrawerStore((s) => s.toggleActiveStoredPrompt);
  const fileTreeOption = useContextDrawerStore((s) => s.fileTreeOption);
  const setFileTreeOption = useContextDrawerStore((s) => s.setFileTreeOption);
  const codeMapOption = useContextDrawerStore((s) => s.codeMapOption);
  const setCodeMapOption = useContextDrawerStore((s) => s.setCodeMapOption);
  const gitDiffScope = useContextDrawerStore((s) => s.gitDiffScope);
  const gitSelectedDiffPaths = useContextDrawerStore((s) => s.gitSelectedDiffPaths);
  const gitCompareRef = useContextDrawerStore((s) => s.gitCompareRef);

  const [draft, setDraft] = useState(promptText);
  const debounceRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const lastSyncedRef = useRef(promptText);

  const presetPopover = usePopover(false);
  const promptsPopover = usePopover(false);
  const fileTreePopover = usePopover(false);
  const codeMapPopover = usePopover(false);
  const gitPopover = usePopover(false);

  const [newPresetName, setNewPresetName] = useState('');
  const [newPromptTitle, setNewPromptTitle] = useState('');
  const [copyToast, setCopyToast] = useState<string | null>(null);
  const [copying, setCopying] = useState(false);

  // Keep draft synchronized when external actions (e.g. Context Builder "Use as prompt") change workbenchStore.promptText
  useEffect(() => {
    if (promptText !== lastSyncedRef.current) {
      lastSyncedRef.current = promptText;
      setDraft(promptText);
    }
  }, [promptText]);

  useEffect(() => {
    return () => {
      if (debounceRef.current) {
        clearTimeout(debounceRef.current);
      }
    };
  }, []);

  const flushPromptNow = async (value: string) => {
    if (debounceRef.current) {
      clearTimeout(debounceRef.current);
      debounceRef.current = null;
    }
    if (value !== lastSyncedRef.current) {
      lastSyncedRef.current = value;
      await updatePrompt(value);
    }
  };

  const handleDraftChange = (nextValue: string) => {
    setDraft(nextValue);
    if (debounceRef.current) {
      clearTimeout(debounceRef.current);
    }
    debounceRef.current = setTimeout(() => {
      lastSyncedRef.current = nextValue;
      void updatePrompt(nextValue);
      debounceRef.current = null;
    }, 250);
  };

  const allPresets = useMemo(
    () => getAllPresets(),
    // Recompute when customPresets changes
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [customPresets],
  );
  const activePreset =
    allPresets.find((p) => p.id === activePresetId) ?? allPresets[0];

  const activeStoredPrompts = useMemo(
    () => storedPrompts.filter((p) => activeStoredPromptIds.includes(p.id)),
    [storedPrompts, activeStoredPromptIds],
  );

  const gitValueLabel = useMemo(() => {
    if (gitDiffScope === 'none') return 'None';
    if (gitDiffScope === 'all') {
      const count = vcsStatus?.entries.length ?? 0;
      return count > 0 ? `All (${count})` : 'All';
    }
    return gitSelectedDiffPaths.length > 0
      ? `${gitSelectedDiffPaths.length} selected`
      : 'Selected';
  }, [gitDiffScope, vcsStatus?.entries.length, gitSelectedDiffPaths.length]);

  const draftTokens = estimateTextTokens(draft);

  const handleInsertStoredPrompt = (content: string) => {
    const combined = draft.trim()
      ? `${draft.trimEnd()}\n\n${content}`
      : content;
    handleDraftChange(combined);
  };

  const handleSaveCurrentAsStoredPrompt = () => {
    if (!draft.trim()) return;
    const title =
      newPromptTitle.trim() ||
      `Prompt ${new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`;
    saveStoredPrompt(title, draft);
    setNewPromptTitle('');
  };

  const handleSaveCustomPreset = () => {
    const trimmed = newPresetName.trim();
    if (!trimmed) return;
    addCustomPreset({
      label: trimmed,
      description: `Custom preset (${fileTreeOption} tree · ${codeMapOption} codemap · ${gitDiffScope} git)`,
      fileTree: fileTreeOption,
      codeMap: codeMapOption,
      gitDiff: gitDiffScope,
      exportFormat,
      defaultPromptIds: [...activeStoredPromptIds],
    });
    setNewPresetName('');
    presetPopover.setOpen(false);
  };

  const handleCopyPrompt = async () => {
    if (copying) return;
    setCopying(true);
    try {
      await flushPromptNow(draft);
      const exported = (await refreshExport()) ?? lastExport;

      const sections: string[] = [];
      if (activeStoredPrompts.length > 0) {
        const storedBlock = activeStoredPrompts
          .map((p) => `## ${p.title}\n${p.content}`)
          .join('\n\n');
        sections.push(storedBlock);
      }

      if (exported?.renderedText) {
        sections.push(exported.renderedText);
      } else {
        const fallbackHeader = `<!-- Preset: ${activePreset.label} | Format: ${exportFormat} | Tree: ${fileTreeOption} | CodeMap: ${codeMapOption} -->`;
        const filesSummary =
          selectedPaths.length > 0
            ? `\n\nSelected files (${selectedPaths.length}):\n${selectedPaths.map((p) => `- ${p}`).join('\n')}`
            : '';
        sections.push(`${fallbackHeader}\n${draft}${filesSummary}`);
      }

      if (gitDiffScope !== 'none' && vcsStatus?.entries.length) {
        const diffFiles =
          gitDiffScope === 'all'
            ? vcsStatus.entries
            : vcsStatus.entries.filter((e) => gitSelectedDiffPaths.includes(e.path));
        if (diffFiles.length > 0) {
          sections.push(
            [
              `### Git Diff (${gitCompareRef} · ${diffFiles.length} files)`,
              ...diffFiles.map((f) => `- [${f.status}] ${f.path}`),
            ].join('\n'),
          );
        }
      }

      const payload = sections.filter(Boolean).join('\n\n');
      await copyTextToClipboard(payload);
      const totalTokens =
        exported?.totalEstimatedTokens ?? estimateTextTokens(payload);
      setCopyToast(`Copied ~${formatCompactTokens(totalTokens)} tokens (${activePreset.label})`);
      setTimeout(() => setCopyToast(null), 2200);
    } finally {
      setCopying(false);
    }
  };

  return (
    <div className="rp-ctx-tab-panel rp-ctx-prompt-tab" data-testid="context-prompt-tab">
      <div className="rp-ctx-prompt-editor-card">
        <div className="rp-ctx-prompt-editor-header">
          <span className="rp-ctx-field-label">Instructions</span>
          <div className="rp-ctx-prompt-editor-meta">
            <select
              className="rp-select rp-select-xs"
              value={exportFormat}
              onChange={(e) => void setExportFormat(e.target.value as 'xml' | 'markdown')}
              aria-label="Export format"
            >
              <option value="xml">XML</option>
              <option value="markdown">Markdown</option>
            </select>
            <span className="rp-mono rp-ctx-token-micro">~{formatCompactTokens(draftTokens)}t</span>
            {draft.length > 0 && (
              <button
                type="button"
                className="rp-tiny-icon-btn"
                onClick={() => void handleDraftChange('')}
                title="Clear instructions"
                aria-label="Clear instructions"
              >
                <XMarkIcon size={11} />
              </button>
            )}
          </div>
        </div>

        <textarea
          className="rp-ctx-prompt-textarea"
          placeholder="Write instructions, architecture constraints, or review goals for your prompt…"
          value={draft}
          onChange={(e) => handleDraftChange(e.target.value)}
          onBlur={() => void flushPromptNow(draft)}
          aria-label="Prompt instructions"
        />

        {activeStoredPrompts.length > 0 && (
          <div className="rp-ctx-attached-prompts">
            {activeStoredPrompts.map((sp) => (
              <span key={sp.id} className="rp-ctx-attached-prompt-chip">
                <SparklesIcon size={10} />
                <span className="rp-truncate">{sp.title}</span>
                <button
                  type="button"
                  className="rp-ctx-slice-chip-remove"
                  onClick={() => toggleActiveStoredPrompt(sp.id)}
                  aria-label={`Detach ${sp.title}`}
                >
                  <XMarkIcon size={9} />
                </button>
              </span>
            ))}
          </div>
        )}
      </div>

      {copyToast && (
        <div className="rp-ctx-copy-toast" role="status">
          <CheckIcon size={13} />
          <span>{copyToast}</span>
        </div>
      )}

      <div className="rp-ctx-controls-panel">
        <div className="rp-ctx-control-grid" data-testid="prompt-control-grid">
          {/* 1. Copy Preset */}
          <div className="rp-popover-anchor rp-ctx-grid-anchor" ref={presetPopover.containerRef}>
            <button
              type="button"
              className={`rp-ctx-grid-cell ${presetPopover.open ? 'is-open' : ''}`}
              onClick={() => presetPopover.setOpen((o) => !o)}
              aria-expanded={presetPopover.open}
            >
              <span className="rp-ctx-grid-icon is-accent">
                <SlidersIcon size={13} />
              </span>
              <span className="rp-ctx-grid-copy">
                <span className="rp-ctx-grid-label">Copy Preset</span>
                <span className="rp-ctx-grid-value rp-truncate">{activePreset.label}</span>
              </span>
            </button>

            {presetPopover.open && (
              <div className="rp-popover position-top align-left rp-ctx-grid-popover">
                <div className="rp-popover-header">
                  <div>
                    <div className="rp-popover-title">Copy Preset</div>
                    <div className="rp-popover-subtitle">
                      Choose clipboard packaging preset
                    </div>
                  </div>
                </div>
                <div className="rp-ctx-popover-options">
                  {allPresets.map((preset) => {
                    const selected = preset.id === activePreset.id;
                    return (
                      <button
                        key={preset.id}
                        type="button"
                        className={`rp-ctx-option-row ${selected ? 'is-selected' : ''}`}
                        onClick={() => {
                          selectCopyPreset(preset.id);
                          presetPopover.setOpen(false);
                        }}
                      >
                        <div className="rp-ctx-option-text">
                          <strong>{preset.label}</strong>
                          <span>{preset.description}</span>
                        </div>
                        {selected && <CheckIcon size={13} className="rp-ctx-option-check" />}
                      </button>
                    );
                  })}
                </div>
                <div className="rp-popover-footer rp-ctx-inline-create">
                  <input
                    type="text"
                    className="rp-input rp-input-xs"
                    placeholder="Save current as preset…"
                    value={newPresetName}
                    onChange={(e) => setNewPresetName(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter') handleSaveCustomPreset();
                    }}
                  />
                  <button
                    type="button"
                    className="rp-btn rp-btn-subtle rp-btn-xs"
                    disabled={!newPresetName.trim()}
                    onClick={handleSaveCustomPreset}
                  >
                    <PlusIcon size={11} />
                    <span>Save</span>
                  </button>
                </div>
              </div>
            )}
          </div>

          {/* 2. Prompts Library */}
          <div className="rp-popover-anchor rp-ctx-grid-anchor" ref={promptsPopover.containerRef}>
            <button
              type="button"
              className={`rp-ctx-grid-cell ${promptsPopover.open ? 'is-open' : ''}`}
              onClick={() => promptsPopover.setOpen((o) => !o)}
              aria-expanded={promptsPopover.open}
            >
              <span className="rp-ctx-grid-icon is-comm">
                <SparklesIcon size={13} />
              </span>
              <span className="rp-ctx-grid-copy">
                <span className="rp-ctx-grid-label">Prompts</span>
                <span className="rp-ctx-grid-value rp-truncate">
                  {activeStoredPrompts.length > 0
                    ? `${activeStoredPrompts.length} attached`
                    : `${storedPrompts.length} saved`}
                </span>
              </span>
            </button>

            {promptsPopover.open && (
              <div className="rp-popover position-top align-right rp-ctx-prompts-popover">
                <div className="rp-popover-header">
                  <div>
                    <div className="rp-popover-title">Saved Prompts</div>
                    <div className="rp-popover-subtitle">
                      Attach reusable prompts or insert into instructions
                    </div>
                  </div>
                </div>

                <div className="rp-ctx-popover-options rp-ctx-prompts-list">
                  {storedPrompts.map((prompt) => {
                    const attached = activeStoredPromptIds.includes(prompt.id);
                    return (
                      <div
                        key={prompt.id}
                        className={`rp-ctx-stored-prompt-row ${attached ? 'is-selected' : ''}`}
                      >
                        <label className="rp-ctx-stored-prompt-main">
                          <input
                            type="checkbox"
                            className="rp-ctx-checkbox"
                            checked={attached}
                            onChange={() => toggleActiveStoredPrompt(prompt.id)}
                          />
                          <div className="rp-ctx-option-text">
                            <strong>
                              {prompt.title}
                              {prompt.builtIn && (
                                <span className="rp-kind-chip">Built-in</span>
                              )}
                            </strong>
                            <span className="rp-truncate">{prompt.content}</span>
                          </div>
                        </label>
                        <div className="rp-ctx-stored-prompt-actions">
                          <button
                            type="button"
                            className="rp-btn rp-btn-ghost rp-btn-xs"
                            onClick={() => {
                              handleInsertStoredPrompt(prompt.content);
                              promptsPopover.setOpen(false);
                            }}
                          >
                            Insert
                          </button>
                          {!prompt.builtIn && (
                            <button
                              type="button"
                              className="rp-tiny-icon-btn is-danger"
                              onClick={() => deleteStoredPrompt(prompt.id)}
                              title="Delete saved prompt"
                              aria-label={`Delete ${prompt.title}`}
                            >
                              <TrashIcon size={11} />
                            </button>
                          )}
                        </div>
                      </div>
                    );
                  })}
                </div>

                <div className="rp-popover-footer rp-ctx-inline-create">
                  <input
                    type="text"
                    className="rp-input rp-input-xs"
                    placeholder="Title for current prompt…"
                    value={newPromptTitle}
                    onChange={(e) => setNewPromptTitle(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter') handleSaveCurrentAsStoredPrompt();
                    }}
                  />
                  <button
                    type="button"
                    className="rp-btn rp-btn-subtle rp-btn-xs"
                    disabled={!draft.trim()}
                    onClick={handleSaveCurrentAsStoredPrompt}
                  >
                    <PlusIcon size={11} />
                    <span>Save Current</span>
                  </button>
                </div>
              </div>
            )}
          </div>

          {/* 3. File Tree */}
          <div className="rp-popover-anchor rp-ctx-grid-anchor" ref={fileTreePopover.containerRef}>
            <button
              type="button"
              className={`rp-ctx-grid-cell ${fileTreePopover.open ? 'is-open' : ''}`}
              onClick={() => fileTreePopover.setOpen((o) => !o)}
              aria-expanded={fileTreePopover.open}
            >
              <span className="rp-ctx-grid-icon is-nav">
                <FolderIcon size={13} />
              </span>
              <span className="rp-ctx-grid-copy">
                <span className="rp-ctx-grid-label">File Tree</span>
                <span className="rp-ctx-grid-value rp-truncate">
                  {FILE_TREE_OPTIONS.find((o) => o.value === fileTreeOption)?.label ?? 'Selected'}
                </span>
              </span>
            </button>

            {fileTreePopover.open && (
              <div className="rp-popover position-top align-left rp-ctx-grid-popover">
                <div className="rp-popover-header">
                  <div>
                    <div className="rp-popover-title">File Tree</div>
                    <div className="rp-popover-subtitle">Directory map included in export</div>
                  </div>
                </div>
                <div className="rp-ctx-popover-options">
                  {FILE_TREE_OPTIONS.map((opt) => (
                    <button
                      key={opt.value}
                      type="button"
                      className={`rp-ctx-option-row ${fileTreeOption === opt.value ? 'is-selected' : ''}`}
                      onClick={() => {
                        setFileTreeOption(opt.value);
                        fileTreePopover.setOpen(false);
                      }}
                    >
                      <div className="rp-ctx-option-text">
                        <strong>{opt.label}</strong>
                        <span>{opt.description}</span>
                      </div>
                      {fileTreeOption === opt.value && (
                        <CheckIcon size={13} className="rp-ctx-option-check" />
                      )}
                    </button>
                  ))}
                </div>
              </div>
            )}
          </div>

          {/* 4. Code Map */}
          <div className="rp-popover-anchor rp-ctx-grid-anchor" ref={codeMapPopover.containerRef}>
            <button
              type="button"
              className={`rp-ctx-grid-cell ${codeMapPopover.open ? 'is-open' : ''}`}
              onClick={() => codeMapPopover.setOpen((o) => !o)}
              aria-expanded={codeMapPopover.open}
            >
              <span className="rp-ctx-grid-icon is-config">
                <LayersIcon size={13} />
              </span>
              <span className="rp-ctx-grid-copy">
                <span className="rp-ctx-grid-label">Code Map</span>
                <span className="rp-ctx-grid-value rp-truncate">
                  {CODEMAP_OPTIONS.find((o) => o.value === codeMapOption)?.label ?? 'Auto'}
                </span>
              </span>
            </button>

            {codeMapPopover.open && (
              <div className="rp-popover position-top align-right rp-ctx-grid-popover">
                <div className="rp-popover-header">
                  <div>
                    <div className="rp-popover-title">Code Map</div>
                    <div className="rp-popover-subtitle">Symbol outline extraction scope</div>
                  </div>
                </div>
                <div className="rp-ctx-popover-options">
                  {CODEMAP_OPTIONS.map((opt) => (
                    <button
                      key={opt.value}
                      type="button"
                      className={`rp-ctx-option-row ${codeMapOption === opt.value ? 'is-selected' : ''}`}
                      onClick={() => {
                        setCodeMapOption(opt.value);
                        codeMapPopover.setOpen(false);
                      }}
                    >
                      <div className="rp-ctx-option-text">
                        <strong>{opt.label}</strong>
                        <span>{opt.description}</span>
                      </div>
                      {codeMapOption === opt.value && (
                        <CheckIcon size={13} className="rp-ctx-option-check" />
                      )}
                    </button>
                  ))}
                </div>
              </div>
            )}
          </div>

          {/* 5. Git Diff Popover (460px) */}
          <div className="rp-popover-anchor rp-ctx-grid-anchor" ref={gitPopover.containerRef}>
            <button
              type="button"
              className={`rp-ctx-grid-cell ${gitPopover.open ? 'is-open' : ''} ${
                gitDiffScope !== 'none' ? 'is-tinted' : ''
              }`}
              onClick={() => gitPopover.setOpen((o) => !o)}
              aria-expanded={gitPopover.open}
            >
              <span className="rp-ctx-grid-icon is-edit">
                <GitBranchIcon size={13} />
              </span>
              <span className="rp-ctx-grid-copy">
                <span className="rp-ctx-grid-label">Git</span>
                <span className="rp-ctx-grid-value rp-truncate">{gitValueLabel}</span>
              </span>
            </button>

            {gitPopover.open && (
              <GitDiffPopover onClose={() => gitPopover.setOpen(false)} />
            )}
          </div>

          {/* 6. Copy Primary Button */}
          <button
            type="button"
            className="rp-ctx-grid-cell is-primary-copy"
            onClick={() => void handleCopyPrompt()}
            disabled={copying}
          >
            <span className="rp-ctx-grid-icon is-on-accent">
              {copyToast ? <CheckIcon size={14} /> : <CopyIcon size={14} />}
            </span>
            <span className="rp-ctx-grid-copy">
              <span className="rp-ctx-grid-label">
                {copying ? 'Exporting…' : copyToast ? 'Copied' : 'Copy'}
              </span>
              <span className="rp-ctx-grid-value rp-mono">
                {lastExport
                  ? `~${formatCompactTokens(lastExport.totalEstimatedTokens)}t · ${exportFormat.toUpperCase()}`
                  : `${exportFormat.toUpperCase()} prompt`}
              </span>
            </span>
          </button>
        </div>
      </div>
    </div>
  );
}
