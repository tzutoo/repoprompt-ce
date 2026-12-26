import { useMemo, useState } from 'react';
import { ProviderCatalogEntry, useWorkbenchStore } from '../../store/workbenchStore';
import {
  AlertTriangleIcon,
  CheckIcon,
  CopyIcon,
  CpuIcon,
  EyeIcon,
  LayersIcon,
  PlayIcon,
  RefreshIcon,
  SparklesIcon,
  StopIcon,
} from '../icons';
import { FilePreviewModal } from './FilePreviewModal';
import {
  applyBatchSelection,
  copyTextToClipboard,
  formatCompactTokens,
  useContextDrawerStore,
} from './contextDrawerStore';

const HTTP_DISCOVERY_PROVIDERS: readonly ProviderCatalogEntry[] = [
  {
    id: 'openai',
    displayName: 'OpenAI (HTTP)',
    shortBadge: 'OpenAI',
    kind: 'http',
    available: true,
    statusDetail: 'HTTP API discovery provider',
    defaultPermission: 'default',
    permissionOptions: [],
    models: [
      { id: 'gpt-5', displayName: 'GPT-5' },
      { id: 'o4-mini', displayName: 'o4-mini (Fast Discovery)' },
    ],
  },
  {
    id: 'anthropic',
    displayName: 'Anthropic (HTTP)',
    shortBadge: 'Anthropic',
    kind: 'http',
    available: true,
    statusDetail: 'HTTP API discovery provider',
    defaultPermission: 'default',
    permissionOptions: [],
    models: [
      { id: 'claude-sonnet-4-6', displayName: 'Claude Sonnet 4.6' },
      { id: 'claude-haiku-4-5', displayName: 'Claude Haiku 4.5 (Fast)' },
    ],
  },
  {
    id: 'gemini',
    displayName: 'Google Gemini (HTTP)',
    shortBadge: 'Gemini',
    kind: 'http',
    available: true,
    statusDetail: 'HTTP API discovery provider',
    defaultPermission: 'default',
    permissionOptions: [],
    models: [
      { id: 'gemini-2.5-pro', displayName: 'Gemini 2.5 Pro' },
      { id: 'gemini-2.5-flash', displayName: 'Gemini 2.5 Flash' },
    ],
  },
];

export function ContextBuilderTab() {
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);
  const hello = useWorkbenchStore((s) => s.hello);
  const updatePrompt = useWorkbenchStore((s) => s.updatePrompt);
  const setContextDrawerTab = useWorkbenchStore((s) => s.setContextDrawerTab);
  const setOraclePopoverOpen = useWorkbenchStore((s) => s.setOraclePopoverOpen);
  const selectedPaths = useWorkbenchStore((s) => s.selectedPaths);

  const builder = useContextDrawerStore((s) => s.builder);
  const setBuilderProvider = useContextDrawerStore((s) => s.setBuilderProvider);
  const setBuilderModel = useContextDrawerStore((s) => s.setBuilderModel);
  const setBuilderInstructions = useContextDrawerStore((s) => s.setBuilderInstructions);
  const setBuilderAutoFollowUp = useContextDrawerStore((s) => s.setBuilderAutoFollowUp);
  const startBuilderRun = useContextDrawerStore((s) => s.startBuilderRun);
  const stopBuilderRun = useContextDrawerStore((s) => s.stopBuilderRun);
  const answerBuilderClarification = useContextDrawerStore((s) => s.answerBuilderClarification);
  const skipBuilderClarification = useContextDrawerStore((s) => s.skipBuilderClarification);
  const resetBuilderRun = useContextDrawerStore((s) => s.resetBuilderRun);

  const [clarifyOption, setClarifyOption] = useState<string | null>(null);
  const [clarifyCustom, setClarifyCustom] = useState('');
  const [previewOpen, setPreviewOpen] = useState(false);
  const [copiedPlan, setCopiedPlan] = useState(false);
  const [appliedSelection, setAppliedSelection] = useState(false);

  const providers = useMemo(() => {
    const merged = getMergedProviders();
    const result = [...merged];
    for (const httpProv of HTTP_DISCOVERY_PROVIDERS) {
      if (!result.some((p) => p.id === httpProv.id)) {
        result.push(httpProv);
      }
    }
    return result;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [hello]);

  const activeProvider =
    providers.find((p) => p.id === builder.providerId) ?? providers[0];

  const isRunning = builder.status === 'running';
  const isClarifying = builder.status === 'clarifying' && builder.clarification?.status === 'pending';
  const isReady = builder.status === 'ready' && builder.generatedPlan.length > 0;

  const scanPercent =
    builder.totalFiles > 0
      ? Math.min(100, Math.round((builder.filesScanned / builder.totalFiles) * 100))
      : 0;
  const budgetPercent =
    builder.tokenBudgetLimit > 0
      ? Math.min(100, Math.round((builder.tokenBudgetUsed / builder.tokenBudgetLimit) * 100))
      : 0;

  const handleUseAsPrompt = async () => {
    if (!builder.generatedPlan) return;
    await updatePrompt(builder.generatedPlan);
    setContextDrawerTab('prompt');
  };

  const handleCopyPlan = async () => {
    if (!builder.generatedPlan) return;
    const ok = await copyTextToClipboard(builder.generatedPlan);
    if (ok) {
      setCopiedPlan(true);
      setTimeout(() => setCopiedPlan(false), 1500);
    }
  };

  const handleApplyMatchedFiles = async () => {
    if (builder.matchedPaths.length === 0) return;
    const mergedPaths = Array.from(new Set([...selectedPaths, ...builder.matchedPaths]));
    await applyBatchSelection(mergedPaths);
    setAppliedSelection(true);
    setTimeout(() => setAppliedSelection(false), 1600);
  };

  const selectedClarifyOption =
    clarifyOption ?? builder.clarification?.selectedOption ?? null;

  return (
    <div className="rp-ctx-tab-panel rp-ctx-builder-tab" data-testid="context-builder-tab">
      {/* Provider & Model Selector */}
      <div className="rp-ctx-builder-card">
        <div className="rp-ctx-builder-card-header">
          <div className="rp-ctx-builder-title-row">
            <SparklesIcon size={14} className="rp-ctx-builder-accent-icon" />
            <span className="rp-ctx-builder-title">Discovery Engine</span>
          </div>
          {activeProvider && (
            <span className="rp-ctx-provider-status-pill">
              <span
                className={`rp-status-dot ${activeProvider.available ? 'tone-green' : 'tone-amber'}`}
              />
              <span>{activeProvider.kind.toUpperCase()}</span>
            </span>
          )}
        </div>

        <div className="rp-ctx-builder-select-grid">
          <label className="rp-ctx-git-field">
            <span className="rp-ctx-field-label">Provider</span>
            <select
              className="rp-select rp-select-xs"
              value={activeProvider?.id ?? builder.providerId}
              disabled={isRunning}
              onChange={(e) => {
                const nextProv = providers.find((p) => p.id === e.target.value);
                setBuilderProvider(e.target.value, nextProv?.models[0]?.id);
              }}
              aria-label="Context Builder provider"
            >
              {providers.map((provider) => (
                <option key={provider.id} value={provider.id}>
                  {provider.displayName} ({provider.kind.toUpperCase()})
                </option>
              ))}
            </select>
          </label>

          <label className="rp-ctx-git-field">
            <span className="rp-ctx-field-label">Model</span>
            <select
              className="rp-select rp-select-xs"
              value={builder.modelId}
              disabled={isRunning}
              onChange={(e) => setBuilderModel(e.target.value)}
              aria-label="Context Builder model"
            >
              {(activeProvider?.models ?? []).map((model) => (
                <option key={model.id} value={model.id}>
                  {model.displayName}
                </option>
              ))}
            </select>
          </label>
        </div>
      </div>

      {/* Discovery Instructions & Controls */}
      <div className="rp-ctx-builder-card">
        <div className="rp-ctx-builder-card-header">
          <span className="rp-ctx-field-label">Discovery Instructions</span>
          <button
            type="button"
            className={`rp-ctx-followup-toggle ${builder.autoFollowUp ? 'is-enabled' : ''}`}
            onClick={() => setBuilderAutoFollowUp(!builder.autoFollowUp)}
            disabled={isRunning}
            title="Automatically run a follow-up analysis pass after file discovery"
            aria-pressed={builder.autoFollowUp}
          >
            <CpuIcon size={11} />
            <span>Analysis follow-up</span>
            <strong className="rp-ctx-followup-badge">
              {builder.autoFollowUp ? 'Auto' : 'Off'}
            </strong>
          </button>
        </div>

        <textarea
          className="rp-ctx-builder-textarea"
          placeholder="Describe what you want to investigate, refactor, or plan. Context Builder will scan workspace files within your token budget…"
          value={builder.instructions}
          disabled={isRunning}
          onChange={(e) => setBuilderInstructions(e.target.value)}
          aria-label="Context Builder discovery instructions"
        />

        {builder.errorMessage && (
          <div className="rp-ctx-builder-error" role="alert">
            <AlertTriangleIcon size={13} />
            <span>{builder.errorMessage}</span>
          </div>
        )}

        <div className="rp-ctx-builder-run-row">
          {isRunning ? (
            <button
              type="button"
              className="rp-btn rp-btn-danger rp-btn-sm"
              onClick={stopBuilderRun}
            >
              <StopIcon size={12} />
              <span>Stop Discovery</span>
            </button>
          ) : (
            <button
              type="button"
              className="rp-btn rp-btn-primary rp-btn-sm"
              onClick={() => {
                setClarifyOption(null);
                setClarifyCustom('');
                void startBuilderRun();
              }}
              disabled={!builder.instructions.trim()}
            >
              <PlayIcon size={12} />
              <span>Run Discovery</span>
            </button>
          )}

          {builder.logs.length > 0 && !isRunning && (
            <button
              type="button"
              className="rp-btn rp-btn-ghost rp-btn-sm"
              onClick={resetBuilderRun}
            >
              <RefreshIcon size={12} />
              <span>Reset</span>
            </button>
          )}

          {builder.matchedPaths.length > 0 && !isRunning && (
            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-sm rp-ctx-apply-files-btn"
              onClick={() => void handleApplyMatchedFiles()}
            >
              {appliedSelection ? <CheckIcon size={12} /> : <LayersIcon size={12} />}
              <span>
                {appliedSelection
                  ? 'Added to Selections'
                  : `Add ${builder.matchedPaths.length} Files`}
              </span>
            </button>
          )}
        </div>
      </div>

      {/* Inline Clarification Slot (AgentAskUserWizardCard style) */}
      {isClarifying && builder.clarification && (
        <div className="rp-ctx-clarify-card" data-testid="builder-clarification-card">
          <div className="rp-ctx-clarify-header">
            <SparklesIcon size={13} />
            <span>Clarification Needed</span>
          </div>
          <p className="rp-ctx-clarify-question">{builder.clarification.question}</p>

          <div className="rp-ctx-clarify-options">
            {builder.clarification.options.map((opt) => (
              <button
                key={opt}
                type="button"
                className={`rp-ctx-clarify-option ${
                  selectedClarifyOption === opt ? 'is-selected' : ''
                }`}
                onClick={() => setClarifyOption(opt)}
              >
                {opt}
              </button>
            ))}
          </div>

          <input
            type="text"
            className="rp-input rp-input-xs"
            placeholder="Optional extra guidance…"
            value={clarifyCustom}
            onChange={(e) => setClarifyCustom(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter') {
                void answerBuilderClarification(selectedClarifyOption, clarifyCustom);
              }
            }}
          />

          <div className="rp-ctx-clarify-actions">
            <button
              type="button"
              className="rp-btn rp-btn-ghost rp-btn-xs"
              onClick={() => void skipBuilderClarification()}
            >
              Skip
            </button>
            <button
              type="button"
              className="rp-btn rp-btn-primary rp-btn-xs"
              onClick={() =>
                void answerBuilderClarification(selectedClarifyOption, clarifyCustom)
              }
            >
              Continue Discovery
            </button>
          </div>
        </div>
      )}

      {/* Discovery Progress & Log Rows */}
      {(builder.logs.length > 0 || isRunning) && (
        <div className="rp-ctx-builder-card rp-ctx-builder-progress-card">
          <div className="rp-ctx-progress-metrics">
            <div className="rp-ctx-progress-row">
              <div className="rp-ctx-progress-label-row">
                <span>Files Scanned</span>
                <span className="rp-mono">
                  {builder.filesScanned} / {builder.totalFiles}
                </span>
              </div>
              <div className="rp-ctx-progress-track">
                <div
                  className="rp-ctx-progress-fill is-files"
                  style={{ width: `${scanPercent}%` }}
                />
              </div>
            </div>

            <div className="rp-ctx-progress-row">
              <div className="rp-ctx-progress-label-row">
                <span>Token Budget</span>
                <span className="rp-mono">
                  {formatCompactTokens(builder.tokenBudgetUsed)} /{' '}
                  {formatCompactTokens(builder.tokenBudgetLimit)}
                </span>
              </div>
              <div className="rp-ctx-progress-track">
                <div
                  className={`rp-ctx-progress-fill is-budget ${
                    budgetPercent > 85 ? 'is-warn' : ''
                  }`}
                  style={{ width: `${budgetPercent}%` }}
                />
              </div>
            </div>
          </div>

          <ul className="rp-ctx-builder-logs" aria-label="Discovery progress log">
            {builder.logs.map((row) => (
              <li key={row.id} className={`rp-ctx-log-row kind-${row.kind}`}>
                <span className={`rp-ctx-log-dot kind-${row.kind}`} />
                <div className="rp-ctx-log-body">
                  <div className="rp-ctx-log-title">{row.title}</div>
                  {row.detail && <div className="rp-ctx-log-detail">{row.detail}</div>}
                </div>
              </li>
            ))}
          </ul>
        </div>
      )}

      {/* Ready Plan Action Footer */}
      {isReady && (
        <div className="rp-ctx-ready-plan-card" data-testid="builder-ready-plan-footer">
          <div className="rp-ctx-ready-plan-header">
            <span className="rp-ctx-ready-badge">
              <CheckIcon size={11} />
              <span>Plan Ready</span>
            </span>
            <span className="rp-mono rp-ctx-token-micro">
              {builder.matchedPaths.length} files · ~{formatCompactTokens(builder.tokenBudgetUsed)}t
            </span>
          </div>

          <p className="rp-ctx-ready-plan-excerpt">
            {builder.generatedPlan.split('\n').slice(0, 4).join(' ')}
          </p>

          <div className="rp-ctx-ready-plan-actions">
            <button
              type="button"
              className="rp-btn rp-btn-primary rp-btn-xs"
              onClick={() => void handleUseAsPrompt()}
              title="Use the generated answer as your prompt"
            >
              Use as prompt
            </button>

            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-xs"
              onClick={() => void handleCopyPlan()}
              title="Copy answer to clipboard"
            >
              {copiedPlan ? <CheckIcon size={11} /> : <CopyIcon size={11} />}
              <span>{copiedPlan ? 'Copied' : 'Copy'}</span>
            </button>

            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-xs"
              onClick={() => setPreviewOpen(true)}
              title="Preview the generated answer"
            >
              <EyeIcon size={11} />
              <span>Preview</span>
            </button>

            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-xs"
              onClick={() => setOraclePopoverOpen(true)}
              title="Open answer in Oracle chat view"
            >
              <SparklesIcon size={11} />
              <span>View in Chat</span>
            </button>
          </div>
        </div>
      )}

      {previewOpen && (
        <FilePreviewModal
          documentTitle="Context Builder Plan"
          documentSubtitle={`${activeProvider?.displayName ?? builder.providerId} · ${builder.modelId}`}
          documentContent={builder.generatedPlan}
          documentFilePath="context-builder-plan.md"
          onClose={() => setPreviewOpen(false)}
        />
      )}
    </div>
  );
}
