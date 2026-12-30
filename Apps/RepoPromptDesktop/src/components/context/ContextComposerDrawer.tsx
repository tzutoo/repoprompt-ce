import { useMemo, useState } from 'react';
import { ContextDrawerTab, useWorkbenchStore } from '../../store/workbenchStore';
import { XMarkIcon } from '../icons';
import { ContextBuilderTab } from './ContextBuilderTab';
import { PromptTab } from './PromptTab';
import { SelectionsTab } from './SelectionsTab';
import {
  TokenBudgetBreakdown,
  computeTokenBudgetBreakdown,
  formatCompactTokens,
  getContextWindowForModel,
  useContextDrawerStore,
} from './contextDrawerStore';
import './contextDrawer.css';

const DRAWER_TABS: { id: ContextDrawerTab; label: string }[] = [
  { id: 'selections', label: 'Selections' },
  { id: 'prompt', label: 'Prompt' },
  { id: 'builder', label: 'Context Builder' },
];

function TokenBudgetRingPill({ breakdown }: { breakdown: TokenBudgetBreakdown }) {
  const [hovered, setHovered] = useState(false);

  const usedPercent = breakdown.usedPercent ?? 0;
  const clamped = Math.min(100, Math.max(0, usedPercent));
  const radius = 7.5;
  const circumference = 2 * Math.PI * radius;
  const strokeDashoffset = circumference * (1 - clamped / 100);

  const ringTone =
    usedPercent > 90 ? 'is-danger' : usedPercent > 75 ? 'is-warning' : 'is-normal';

  const summaryText =
    breakdown.contextWindowTokens && breakdown.contextWindowTokens > 0
      ? `${formatCompactTokens(breakdown.totalTokens)} / ${formatCompactTokens(
          breakdown.contextWindowTokens,
        )}`
      : `${formatCompactTokens(breakdown.totalTokens)}t`;

  return (
    <div
      className="rp-ctx-token-pill-wrap"
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      onFocus={() => setHovered(true)}
      onBlur={() => setHovered(false)}
    >
      <button
        type="button"
        className={`rp-ctx-token-pill ${ringTone}`}
        aria-label={`Estimated token budget: ${summaryText}`}
        data-testid="token-budget-pill"
      >
        <svg
          className="rp-ctx-token-ring-svg"
          width={20}
          height={20}
          viewBox="0 0 20 20"
          aria-hidden="true"
        >
          <circle
            className="rp-ctx-token-ring-track"
            cx="10"
            cy="10"
            r={radius}
            fill="none"
            strokeWidth="2.4"
          />
          <circle
            className={`rp-ctx-token-ring-arc ${ringTone}`}
            cx="10"
            cy="10"
            r={radius}
            fill="none"
            strokeWidth="2.4"
            strokeLinecap="round"
            strokeDasharray={circumference}
            strokeDashoffset={strokeDashoffset}
            transform="rotate(-90 10 10)"
          />
        </svg>

        <span className="rp-ctx-token-pill-text">
          <span className="rp-ctx-token-pill-primary rp-mono">{summaryText}</span>
          <span className="rp-ctx-token-pill-sub">
            {breakdown.usedPercent !== null
              ? `${Math.round(usedPercent)}% budget`
              : 'Token estimate'}
          </span>
        </span>
      </button>

      {hovered && (
        <div
          className="rp-popover align-left rp-ctx-token-breakdown"
          role="tooltip"
          data-testid="token-budget-breakdown"
        >
          <div className="rp-popover-header">
            <span className="rp-popover-title">Token Budget Breakdown</span>
            <span className="rp-mono rp-ctx-token-micro">
              {breakdown.usedPercent !== null ? `${Math.round(usedPercent)}%` : '—'}
            </span>
          </div>

          <div className="rp-ctx-breakdown-rows">
            <div className="rp-kv-row">
              <span className="rp-kv-label">
                Files ({breakdown.fileCount})
              </span>
              <span className="rp-kv-value rp-mono">
                ~{formatCompactTokens(breakdown.filesTokens)}
              </span>
            </div>
            <div className="rp-kv-row">
              <span className="rp-kv-label">
                CodeMaps ({breakdown.codemapCount})
              </span>
              <span className="rp-kv-value rp-mono">
                ~{formatCompactTokens(breakdown.codemapTokens)}
              </span>
            </div>
            <div className="rp-kv-row">
              <span className="rp-kv-label">Prompt & Stored</span>
              <span className="rp-kv-value rp-mono">
                ~{formatCompactTokens(breakdown.promptTokens)}
              </span>
            </div>
            <div className="rp-kv-row">
              <span className="rp-kv-label">Git Diff</span>
              <span className="rp-kv-value rp-mono">
                ~{formatCompactTokens(breakdown.gitDiffTokens)}
              </span>
            </div>
          </div>

          <div className="rp-ctx-breakdown-total">
            <span>Total Context</span>
            <span className="rp-mono">
              ~{breakdown.totalTokens.toLocaleString()} tokens
            </span>
          </div>
        </div>
      )}
    </div>
  );
}

/**
 * Right Collapsible Context Composer Inspector (UI-3).
 * Preserves `export function ContextComposerDrawer()` signature for App.tsx.
 */
export function ContextComposerDrawer() {
  const contextDrawerTab = useWorkbenchStore((s) => s.contextDrawerTab);
  const setContextDrawerTab = useWorkbenchStore((s) => s.setContextDrawerTab);
  const setContextDrawerOpen = useWorkbenchStore((s) => s.setContextDrawerOpen);

  const tree = useWorkbenchStore((s) => s.tree);
  const selectedPaths = useWorkbenchStore((s) => s.selectedPaths);
  const promptText = useWorkbenchStore((s) => s.promptText);
  const vcsStatus = useWorkbenchStore((s) => s.vcsStatus);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const activeModelId = useWorkbenchStore((s) => s.activeModelId);

  const fileModes = useContextDrawerStore((s) => s.fileModes);
  const fileSlices = useContextDrawerStore((s) => s.fileSlices);
  const storedPrompts = useContextDrawerStore((s) => s.storedPrompts);
  const activeStoredPromptIds = useContextDrawerStore((s) => s.activeStoredPromptIds);
  const gitDiffScope = useContextDrawerStore((s) => s.gitDiffScope);
  const gitSelectedDiffPaths = useContextDrawerStore((s) => s.gitSelectedDiffPaths);

  const activeStoredPrompts = useMemo(
    () => storedPrompts.filter((p) => activeStoredPromptIds.includes(p.id)),
    [storedPrompts, activeStoredPromptIds],
  );

  const contextWindowTokens = useMemo(
    () => getContextWindowForModel(activeProviderId, activeModelId),
    [activeProviderId, activeModelId],
  );

  const breakdown = useMemo(
    () =>
      computeTokenBudgetBreakdown({
        tree,
        selectedPaths,
        fileModes,
        fileSlices,
        promptText,
        activeStoredPrompts,
        vcsStatus,
        gitDiffScope,
        gitSelectedDiffPaths,
        contextWindowTokens,
      }),
    [
      tree,
      selectedPaths,
      fileModes,
      fileSlices,
      promptText,
      activeStoredPrompts,
      vcsStatus,
      gitDiffScope,
      gitSelectedDiffPaths,
      contextWindowTokens,
    ],
  );

  return (
    <aside
      className="rp-context-drawer rp-ctx-drawer"
      aria-label="Context Composer Inspector"
    >
      <div className="rp-ctx-drawer-header">
        <div className="rp-ctx-drawer-header-top">
          <TokenBudgetRingPill breakdown={breakdown} />

          <button
            type="button"
            className="rp-icon-btn rp-icon-btn-sm"
            onClick={() => setContextDrawerOpen(false)}
            aria-label="Close Context Inspector"
            title="Close Inspector (⌘P)"
          >
            <XMarkIcon size={13} />
          </button>
        </div>

        <div
          className="rp-segmented rp-ctx-drawer-tabs"
          role="tablist"
          aria-label="Context Inspector Tabs"
        >
          {DRAWER_TABS.map((tab) => (
            <button
              key={tab.id}
              type="button"
              role="tab"
              aria-selected={contextDrawerTab === tab.id}
              className={`rp-segmented-btn rp-ctx-tab-btn ${
                contextDrawerTab === tab.id ? 'is-active' : ''
              }`}
              onClick={() => setContextDrawerTab(tab.id)}
            >
              {tab.id === 'selections' && (
                <span className="rp-ctx-tab-counts rp-mono" aria-hidden="true">
                  <span>{breakdown.fileCount}</span>
                  <span className="rp-ctx-tab-count-sep">|</span>
                  <span className="is-codemap">{breakdown.codemapCount}</span>
                </span>
              )}
              <span>{tab.label}</span>
            </button>
          ))}
        </div>
      </div>

      <div className="rp-ctx-drawer-body">
        {contextDrawerTab === 'selections' && <SelectionsTab />}
        {contextDrawerTab === 'prompt' && <PromptTab />}
        {contextDrawerTab === 'builder' && <ContextBuilderTab />}
      </div>
    </aside>
  );
}
