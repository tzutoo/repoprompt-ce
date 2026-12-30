import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { useEffect, useMemo, useRef, useState } from 'react';
import { daemonDeltaCoalescer } from '../../protocol/daemonStream';
import { useWorkbenchStore } from '../../store/workbenchStore';
import { useContextDrawerStore } from '../context/contextDrawerStore';
import {
  CheckIcon,
  CopyIcon,
  LayersIcon,
  MaximizeIcon,
  PlusIcon,
  SendIcon,
  SparklesIcon,
  XMarkIcon,
} from '../icons';
import { BrainIcon, FileTextIcon } from './agentIcons';
import { formatTokensCompact } from './agentModels';
import { useAgentPaneStore } from './agentPaneStore';
import { MessageBubble } from './MessageBubble';

/**
 * Exact 12 HTTP AI providers matching `Sources/RepoPromptAIContracts/AIProviderType.swift:3-15`.
 */
export type OracleHttpProviderId =
  | 'anthropic'
  | 'openAI'
  | 'ollama'
  | 'azure'
  | 'openRouter'
  | 'gemini'
  | 'deepseek'
  | 'customProvider'
  | 'fireworks'
  | 'grok'
  | 'groq'
  | 'zAI';

export type OracleMode = 'chat' | 'plan' | 'review';

export interface OracleModelOption {
  readonly id: string;
  readonly label: string;
  readonly contextWindow: number;
}

export interface OracleHttpProviderSpec {
  readonly id: OracleHttpProviderId;
  readonly displayName: string;
  readonly shortBadge: string;
  readonly credentialId: string;
  readonly requiresApiKey: boolean;
  readonly defaultEndpoint: string;
  readonly models: readonly OracleModelOption[];
}

export const ORACLE_HTTP_PROVIDERS: readonly OracleHttpProviderSpec[] = [
  {
    id: 'anthropic',
    displayName: 'Anthropic',
    shortBadge: 'Anthropic',
    credentialId: 'anthropic',
    requiresApiKey: true,
    defaultEndpoint: 'https://api.anthropic.com/v1',
    models: [
      { id: 'claude-opus-4-6', label: 'Claude Opus 4.6', contextWindow: 200_000 },
      { id: 'claude-sonnet-4-6', label: 'Claude Sonnet 4.6', contextWindow: 200_000 },
      { id: 'claude-haiku-4-5', label: 'Claude Haiku 4.5', contextWindow: 200_000 },
    ],
  },
  {
    id: 'openAI',
    displayName: 'OpenAI',
    shortBadge: 'OpenAI',
    credentialId: 'openai',
    requiresApiKey: true,
    defaultEndpoint: 'https://api.openai.com/v1',
    models: [
      { id: 'gpt-5.3', label: 'GPT-5.3', contextWindow: 256_000 },
      { id: 'o3', label: 'o3 Reasoning', contextWindow: 200_000 },
      { id: 'gpt-4.1', label: 'GPT-4.1', contextWindow: 1_000_000 },
    ],
  },
  {
    id: 'ollama',
    displayName: 'Ollama',
    shortBadge: 'Ollama',
    credentialId: 'ollama',
    requiresApiKey: false,
    defaultEndpoint: 'http://localhost:11434',
    models: [
      { id: 'qwen3-coder:32b', label: 'Qwen3 Coder 32B (Local)', contextWindow: 128_000 },
      { id: 'deepseek-r1:32b', label: 'DeepSeek R1 32B (Local)', contextWindow: 128_000 },
      { id: 'llama3.3:70b', label: 'Llama 3.3 70B (Local)', contextWindow: 128_000 },
    ],
  },
  {
    id: 'azure',
    displayName: 'Azure OpenAI',
    shortBadge: 'Azure',
    credentialId: 'azure',
    requiresApiKey: true,
    defaultEndpoint: 'https://<resource>.openai.azure.com',
    models: [
      { id: 'azure/gpt-5', label: 'Azure GPT-5 Deployment', contextWindow: 256_000 },
      { id: 'azure/o3', label: 'Azure o3 Deployment', contextWindow: 200_000 },
    ],
  },
  {
    id: 'openRouter',
    displayName: 'OpenRouter',
    shortBadge: 'OpenRouter',
    credentialId: 'openrouter',
    requiresApiKey: true,
    defaultEndpoint: 'https://openrouter.ai/api/v1',
    models: [
      { id: 'anthropic/claude-sonnet-4.6', label: 'Claude Sonnet 4.6 (OR)', contextWindow: 200_000 },
      { id: 'google/gemini-2.5-pro', label: 'Gemini 2.5 Pro (OR)', contextWindow: 1_000_000 },
      { id: 'deepseek/deepseek-r1', label: 'DeepSeek R1 (OR)', contextWindow: 128_000 },
    ],
  },
  {
    id: 'gemini',
    displayName: 'Google Gemini',
    shortBadge: 'Gemini',
    credentialId: 'gemini',
    requiresApiKey: true,
    defaultEndpoint: 'https://generativelanguage.googleapis.com/v1beta',
    models: [
      { id: 'gemini-2.5-pro', label: 'Gemini 2.5 Pro', contextWindow: 1_000_000 },
      { id: 'gemini-2.5-flash', label: 'Gemini 2.5 Flash', contextWindow: 1_000_000 },
    ],
  },
  {
    id: 'deepseek',
    displayName: 'DeepSeek',
    shortBadge: 'DeepSeek',
    credentialId: 'deepseek',
    requiresApiKey: true,
    defaultEndpoint: 'https://api.deepseek.com/v1',
    models: [
      { id: 'deepseek-reasoner', label: 'DeepSeek Reasoner (R1)', contextWindow: 128_000 },
      { id: 'deepseek-chat', label: 'DeepSeek Chat (V3)', contextWindow: 128_000 },
    ],
  },
  {
    id: 'customProvider',
    displayName: 'Custom API',
    shortBadge: 'Custom',
    credentialId: 'custom_provider',
    requiresApiKey: false,
    defaultEndpoint: 'http://localhost:8080/v1',
    models: [
      { id: 'custom/default', label: 'Custom OpenAI-Compatible Model', contextWindow: 128_000 },
    ],
  },
  {
    id: 'fireworks',
    displayName: 'Fireworks AI',
    shortBadge: 'Fireworks',
    credentialId: 'fireworks',
    requiresApiKey: true,
    defaultEndpoint: 'https://api.fireworks.ai/inference/v1',
    models: [
      { id: 'accounts/fireworks/models/deepseek-r1', label: 'DeepSeek R1 (Fireworks)', contextWindow: 128_000 },
      { id: 'accounts/fireworks/models/qwen3-235b', label: 'Qwen3 235B (Fireworks)', contextWindow: 128_000 },
    ],
  },
  {
    id: 'grok',
    displayName: 'xAI Grok',
    shortBadge: 'Grok',
    credentialId: 'grok',
    requiresApiKey: true,
    defaultEndpoint: 'https://api.x.ai/v1',
    models: [
      { id: 'grok-4', label: 'Grok 4', contextWindow: 256_000 },
      { id: 'grok-code-fast-1', label: 'Grok Code Fast', contextWindow: 256_000 },
    ],
  },
  {
    id: 'groq',
    displayName: 'Groq',
    shortBadge: 'Groq',
    credentialId: 'groq',
    requiresApiKey: true,
    defaultEndpoint: 'https://api.groq.com/openai/v1',
    models: [
      { id: 'llama-3.3-70b-versatile', label: 'Llama 3.3 70B Versatile', contextWindow: 128_000 },
      { id: 'qwen-qwq-32b', label: 'Qwen QwQ 32B', contextWindow: 128_000 },
    ],
  },
  {
    id: 'zAI',
    displayName: 'Z.AI (GLM)',
    shortBadge: 'Z.AI',
    credentialId: 'zai',
    requiresApiKey: true,
    defaultEndpoint: 'https://api.z.ai/api/paas/v4',
    models: [
      { id: 'glm-4.5', label: 'GLM-4.5', contextWindow: 128_000 },
      { id: 'glm-4.5-air', label: 'GLM-4.5 Air', contextWindow: 128_000 },
    ],
  },
] as const;

export const ORACLE_MODES: readonly { id: OracleMode; label: string; description: string }[] = [
  { id: 'chat', label: 'Chat', description: 'Interactive Q&A grounded in selected files' },
  { id: 'plan', label: 'Plan', description: 'Architectural design & step-by-step plan handoff' },
  { id: 'review', label: 'Review', description: 'Critical code & diff review for regressions' },
];

export interface OracleMessage {
  id: string;
  role: 'user' | 'assistant' | 'system';
  text: string;
  timestampISO: string;
  providerBadge?: string;
}

export interface OracleLane {
  id: string;
  title: string;
  providerId: OracleHttpProviderId;
  modelId: string;
  mode: OracleMode;
  messages: OracleMessage[];
}

export function getOracleProviderSpec(providerId: OracleHttpProviderId): OracleHttpProviderSpec {
  return (
    ORACLE_HTTP_PROVIDERS.find((p) => p.id === providerId) ?? ORACLE_HTTP_PROVIDERS[0]
  );
}

export function createOracleLane(
  index: number,
  providerId: OracleHttpProviderId = 'anthropic',
  mode: OracleMode = 'plan',
): OracleLane {
  const provider = getOracleProviderSpec(providerId);
  return {
    id: `oracle-lane-${Date.now()}-${index}-${Math.random().toString(36).slice(2, 6)}`,
    title: `Oracle ${index}`,
    providerId: provider.id,
    modelId: provider.models[0].id,
    mode,
    messages: [],
  };
}

export function buildOracleLocalPreviewResponse(params: {
  mode: OracleMode;
  provider: OracleHttpProviderSpec;
  modelLabel: string;
  prompt: string;
  selectedPaths: readonly string[];
  estimatedTokens: number;
  workspaceName: string | null;
}): string {
  const { mode, provider, modelLabel, prompt, selectedPaths, estimatedTokens, workspaceName } =
    params;
  const contextLine =
    selectedPaths.length > 0
      ? `Attached **${selectedPaths.length} workspace file${selectedPaths.length === 1 ? '' : 's'}** (~${formatTokensCompact(estimatedTokens)} tokens)`
      : 'No workspace files currently selected in Context Composer';
  const fileBullets =
    selectedPaths.length > 0
      ? selectedPaths
          .slice(0, 8)
          .map((p) => `- \`${p}\``)
          .join('\n') +
        (selectedPaths.length > 8 ? `\n- _…and ${selectedPaths.length - 8} more_` : '')
      : '- _(Open Context Composer to attach files for grounded Oracle reasoning)_';

  const modeHeading =
    mode === 'plan'
      ? 'Oracle Plan Handoff Preview'
      : mode === 'review'
        ? 'Oracle Code Review Preview'
        : 'Oracle Chat Preview';

  return [
    `### ${modeHeading} · ${provider.displayName} (\`${modelLabel}\`)`,
    '',
    `> **Local preview mode:** Live HTTP streaming requires daemon v2 \`oracle.send\` RPC. Your prompt and selected context are packaged below for immediate handoff to your active Agent session or clipboard.`,
    '',
    `**Workspace:** ${workspaceName ?? 'Active Window'}  `,
    `**Context:** ${contextLine}`,
    '',
    '#### Request',
    prompt,
    '',
    '#### Grounded Context Files',
    fileBullets,
    '',
    mode === 'plan'
      ? '#### Suggested Execution Steps\n1. Verify contracts & invariants across the attached files.\n2. Implement focused edits with minimal blast radius.\n3. Run typecheck, unit tests, and build verification before handoff.'
      : mode === 'review'
        ? '#### Review Checklist\n- [ ] Verify edge cases, cancellation, and error propagation\n- [ ] Check permission boundaries and fail-closed defaults\n- [ ] Confirm test coverage for changed modules'
        : 'Use **Use as Prompt** or **Send to Active Agent** below to hand this context directly into the active Agent Mode turn.',
  ].join('\n');
}

export function OracleChatPopover() {
  const client = useWorkbenchStore((s) => s.client);
  const connected = useWorkbenchStore((s) => s.connected);
  const oraclePopoverOpen = useWorkbenchStore((s) => s.oraclePopoverOpen);
  const setOraclePopoverOpen = useWorkbenchStore((s) => s.setOraclePopoverOpen);
  const workspace = useWorkbenchStore((s) => s.workspace);
  const selectedPaths = useWorkbenchStore((s) => s.selectedPaths);
  const lastExport = useWorkbenchStore((s) => s.lastExport);
  const selectedEstimatedTokens = useWorkbenchStore((s) => s.selectedEstimatedTokens);
  const credentials = useWorkbenchStore((s) => s.credentials);
  const toggleContextDrawer = useWorkbenchStore((s) => s.toggleContextDrawer);
  const updatePrompt = useWorkbenchStore((s) => s.updatePrompt);
  const sendAgentMessage = useWorkbenchStore((s) => s.sendAgentMessage);
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const createAgentSession = useWorkbenchStore((s) => s.createAgentSession);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const openModal = useWorkbenchStore((s) => s.openModal);

  const generatedPlan = useContextDrawerStore((s) => s.builder.generatedPlan);
  const oracleStreamingByLane = useAgentPaneStore((s) => s.oracleStreamingByLane);
  const clearOracleStreaming = useAgentPaneStore((s) => s.clearOracleStreaming);

  const [lanes, setLanes] = useState<OracleLane[]>(() => [createOracleLane(1, 'anthropic', 'plan')]);
  const [activeLaneId, setActiveLaneId] = useState<string>(() => lanes[0].id);
  const [streamingLaneIds, setStreamingLaneIds] = useState<Record<string, boolean>>({});
  const [wideMode, setWideMode] = useState(false);
  const [draft, setDraft] = useState('');
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [handoffNotice, setHandoffNotice] = useState<string | null>(null);

  const transcriptRef = useRef<HTMLDivElement | null>(null);
  const composerRef = useRef<HTMLTextAreaElement | null>(null);

  const activeLane = useMemo(
    () => lanes.find((l) => l.id === activeLaneId) ?? lanes[0],
    [lanes, activeLaneId],
  );
  const activeProvider = useMemo(
    () => getOracleProviderSpec(activeLane.providerId),
    [activeLane.providerId],
  );
  const activeModel = useMemo(
    () =>
      activeProvider.models.find((m) => m.id === activeLane.modelId) ?? activeProvider.models[0],
    [activeProvider, activeLane.modelId],
  );

  const configuredCredIds = useMemo(
    () =>
      new Set(
        credentials
          .filter((c) => c.configured)
          .map((c) => c.id.toLowerCase()),
      ),
    [credentials],
  );

  const estimatedTokens = selectedEstimatedTokens();

  useEffect(() => {
    if (oraclePopoverOpen) {
      requestAnimationFrame(() => composerRef.current?.focus());
    }
  }, [oraclePopoverOpen, activeLaneId]);

  const activeStreamingText = oracleStreamingByLane[activeLane.id] ?? '';
  const isLaneStreaming = Boolean(streamingLaneIds[activeLane.id]);

  useEffect(() => {
    if (transcriptRef.current) {
      transcriptRef.current.scrollTop = transcriptRef.current.scrollHeight;
    }
  }, [activeLane.messages.length, activeLaneId, activeStreamingText.length]);

  if (!oraclePopoverOpen) return null;

  const updateActiveLane = (updater: (lane: OracleLane) => OracleLane) => {
    setLanes((prev) => prev.map((l) => (l.id === activeLane.id ? updater(l) : l)));
  };

  const handleAddLane = () => {
    const nextIdx = lanes.length + 1;
    const created = createOracleLane(nextIdx, activeLane.providerId, activeLane.mode);
    setLanes((prev) => [...prev, created]);
    setActiveLaneId(created.id);
  };

  const handleRemoveLane = (laneId: string) => {
    if (lanes.length <= 1) return;
    const remaining = lanes.filter((l) => l.id !== laneId);
    setLanes(remaining);
    if (activeLaneId === laneId) {
      setActiveLaneId(remaining[remaining.length - 1].id);
    }
  };

  const handleSelectModelComposite = (composite: string) => {
    const sep = composite.indexOf('::');
    if (sep < 0) return;
    const providerId = composite.slice(0, sep) as OracleHttpProviderId;
    const modelId = composite.slice(sep + 2);
    updateActiveLane((lane) => ({
      ...lane,
      providerId,
      modelId,
    }));
  };

  const handleSend = async () => {
    const trimmed = draft.trim();
    if (!trimmed || isLaneStreaming) return;
    const laneId = activeLane.id;
    const laneMode = activeLane.mode;
    const laneModelId = activeLane.modelId;
    const providerSpec = activeProvider;
    const modelSpec = activeModel;
    const badge = `${providerSpec.shortBadge} · ${modelSpec.label}`;
    const now = new Date().toISOString();

    const userMsg: OracleMessage = {
      id: `oracle-u-${Date.now()}`,
      role: 'user',
      text: trimmed,
      timestampISO: now,
    };

    setLanes((prev) =>
      prev.map((l) => (l.id === laneId ? { ...l, messages: [...l.messages, userMsg] } : l)),
    );
    setDraft('');

    const daemonProviderId =
      providerSpec.credentialId === 'custom_provider' ? 'custom-openai' : providerSpec.credentialId;
    const canLiveSend =
      connected &&
      (!providerSpec.requiresApiKey ||
        configuredCredIds.has(providerSpec.credentialId) ||
        configuredCredIds.has(daemonProviderId));

    if (!canLiveSend) {
      const replyText = buildOracleLocalPreviewResponse({
        mode: laneMode,
        provider: providerSpec,
        modelLabel: modelSpec.label,
        prompt: trimmed,
        selectedPaths,
        estimatedTokens,
        workspaceName: workspace?.name ?? null,
      });
      const assistantMsg: OracleMessage = {
        id: `oracle-a-${Date.now() + 1}`,
        role: 'assistant',
        text: replyText,
        timestampISO: new Date().toISOString(),
        providerBadge: badge,
      };
      setLanes((prev) =>
        prev.map((l) => (l.id === laneId ? { ...l, messages: [...l.messages, assistantMsg] } : l)),
      );
      return;
    }

    const modeSystemPrompt =
      laneMode === 'plan'
        ? 'You are RepoPrompt Oracle in Plan mode. Produce a concise, concrete architectural implementation plan with invariants and verification steps.'
        : laneMode === 'review'
          ? 'You are RepoPrompt Oracle in Review mode. Audit the provided code and request for bugs, edge cases, concurrency hazards, and missing tests.'
          : 'You are RepoPrompt Oracle, an expert software engineering assistant grounded in the user workspace context.';

    const composedPrompt =
      lastExport?.renderedText && selectedPaths.length > 0
        ? `${lastExport.renderedText}\n\n---\n\n${trimmed}`
        : trimmed;

    daemonDeltaCoalescer.discardOracleLane(laneId);
    clearOracleStreaming(laneId);
    setStreamingLaneIds((prev) => ({ ...prev, [laneId]: true }));

    try {
      const response = await client.oracleSend({
        providerId: daemonProviderId,
        model: laneModelId,
        prompt: composedPrompt,
        systemPrompt: modeSystemPrompt,
        laneId,
      });
      daemonDeltaCoalescer.flushNow();
      const streamedFallback = useAgentPaneStore.getState().oracleStreamingByLane[laneId] ?? '';
      const finalText = response.text?.trim().length ? response.text : streamedFallback;
      daemonDeltaCoalescer.discardOracleLane(laneId);
      clearOracleStreaming(laneId);
      const assistantMsg: OracleMessage = {
        id: `oracle-a-${Date.now() + 1}`,
        role: 'assistant',
        text: finalText || '(Empty response)',
        timestampISO: new Date().toISOString(),
        providerBadge: badge,
      };
      setLanes((prev) =>
        prev.map((l) => (l.id === laneId ? { ...l, messages: [...l.messages, assistantMsg] } : l)),
      );
    } catch (err) {
      daemonDeltaCoalescer.discardOracleLane(laneId);
      clearOracleStreaming(laneId);
      const errMessage = err instanceof Error ? err.message : String(err);
      const fallbackPreview = buildOracleLocalPreviewResponse({
        mode: laneMode,
        provider: providerSpec,
        modelLabel: modelSpec.label,
        prompt: trimmed,
        selectedPaths,
        estimatedTokens,
        workspaceName: workspace?.name ?? null,
      });
      const assistantMsg: OracleMessage = {
        id: `oracle-a-${Date.now() + 1}`,
        role: 'assistant',
        text: `> **Live Oracle error:** ${errMessage}\n\n${fallbackPreview}`,
        timestampISO: new Date().toISOString(),
        providerBadge: badge,
      };
      setLanes((prev) =>
        prev.map((l) => (l.id === laneId ? { ...l, messages: [...l.messages, assistantMsg] } : l)),
      );
    } finally {
      setStreamingLaneIds((prev) => {
        const next = { ...prev };
        delete next[laneId];
        return next;
      });
    }
  };

  const handleImportBuilderPlan = () => {
    if (!generatedPlan.trim()) return;
    const importedMsg: OracleMessage = {
      id: `oracle-plan-${Date.now()}`,
      role: 'assistant',
      text: generatedPlan,
      timestampISO: new Date().toISOString(),
      providerBadge: 'Context Builder Plan',
    };
    updateActiveLane((lane) => ({
      ...lane,
      mode: 'plan',
      messages: [...lane.messages, importedMsg],
    }));
  };

  const handleCopyMessage = async (msg: OracleMessage) => {
    try {
      await writeText(msg.text);
    } catch {
      await navigator.clipboard?.writeText(msg.text);
    }
    setCopiedId(msg.id);
    setTimeout(() => setCopiedId((prev) => (prev === msg.id ? null : prev)), 1400);
  };

  const handleUseAsPrompt = async (text: string) => {
    await updatePrompt(text);
    setHandoffNotice('Saved to Context Composer prompt');
    setTimeout(() => setHandoffNotice(null), 1800);
  };

  const handleSendToActiveAgent = async (text: string) => {
    if (!activeAgentSession) {
      await createAgentSession(activeProviderId);
    }
    await sendAgentMessage(text);
    setOraclePopoverOpen(false);
  };

  const providerConfigured =
    !activeProvider.requiresApiKey ||
    configuredCredIds.has(activeProvider.credentialId) ||
    (activeProvider.credentialId === 'custom_provider' && configuredCredIds.has('custom-openai'));

  return (
    <div
      className="rp-oracle-scrim"
      onClick={() => setOraclePopoverOpen(false)}
      role="presentation"
    >
      <div
        className={`rp-oracle-popover ${wideMode ? 'is-wide' : ''}`}
        role="dialog"
        aria-modal="true"
        aria-label="Oracle Chat"
        onClick={(e) => e.stopPropagation()}
      >
        {/* Top Lane Tab Bar */}
        <div className="rp-oracle-header">
          <div className="rp-oracle-brand">
            <BrainIcon size={15} className="rp-oracle-brand-icon" />
            <span className="rp-oracle-title">Oracle</span>
          </div>

          <div className="rp-oracle-lanes" role="tablist" aria-label="Oracle lanes">
            {lanes.map((lane) => {
              const isSelected = lane.id === activeLane.id;
              const laneProvider = getOracleProviderSpec(lane.providerId);
              return (
                <div
                  key={lane.id}
                  className={`rp-oracle-lane-tab ${isSelected ? 'is-active' : ''}`}
                  role="tab"
                  aria-selected={isSelected}
                >
                  <button
                    type="button"
                    className="rp-oracle-lane-tab-btn"
                    onClick={() => setActiveLaneId(lane.id)}
                  >
                    <span className="rp-truncate">{lane.title}</span>
                    <span className="rp-oracle-lane-badge">{laneProvider.shortBadge}</span>
                  </button>
                  {lanes.length > 1 && (
                    <button
                      type="button"
                      className="rp-oracle-lane-close"
                      onClick={() => handleRemoveLane(lane.id)}
                      aria-label={`Close ${lane.title}`}
                      title={`Close ${lane.title}`}
                    >
                      <XMarkIcon size={10} />
                    </button>
                  )}
                </div>
              );
            })}
            <button
              type="button"
              className="rp-icon-btn rp-icon-btn-sm rp-oracle-add-lane"
              onClick={handleAddLane}
              aria-label="New Oracle lane"
              title="New Oracle lane"
            >
              <PlusIcon size={12} />
            </button>
          </div>

          <div className="rp-oracle-window-actions">
            <button
              type="button"
              className={`rp-icon-btn rp-icon-btn-sm ${wideMode ? 'is-open' : ''}`}
              onClick={() => setWideMode((v) => !v)}
              title={wideMode ? 'Restore 800px width' : 'Expand to 1040px width'}
              aria-label={wideMode ? 'Restore 800px width' : 'Expand to 1040px width'}
            >
              <MaximizeIcon size={12} />
            </button>
            <button
              type="button"
              className="rp-icon-btn rp-icon-btn-sm"
              onClick={() => setOraclePopoverOpen(false)}
              title="Close Oracle (Esc)"
              aria-label="Close Oracle"
            >
              <XMarkIcon size={13} />
            </button>
          </div>
        </div>

        {/* Model Selector (All 12 HTTP Providers) + Mode Toggle + Context Chip */}
        <div className="rp-oracle-toolbar">
          <div className="rp-oracle-toolbar-left">
            <label className="rp-oracle-model-picker">
              <span className="rp-sr-only">Oracle Provider and Model</span>
              <select
                className="rp-select rp-select-xs rp-oracle-model-select"
                value={`${activeLane.providerId}::${activeLane.modelId}`}
                onChange={(e) => handleSelectModelComposite(e.target.value)}
                aria-label="Oracle provider and model"
              >
                {ORACLE_HTTP_PROVIDERS.map((prov) => {
                  const hasKey = !prov.requiresApiKey || configuredCredIds.has(prov.credentialId);
                  return (
                    <optgroup
                      key={prov.id}
                      label={`${prov.displayName}${hasKey ? '' : ' (No API Key)'}`}
                    >
                      {prov.models.map((m) => (
                        <option key={`${prov.id}::${m.id}`} value={`${prov.id}::${m.id}`}>
                          {prov.shortBadge} · {m.label}
                        </option>
                      ))}
                    </optgroup>
                  );
                })}
              </select>
            </label>

            <div className="rp-segmented-control rp-oracle-mode-switch" role="group" aria-label="Oracle mode">
              {ORACLE_MODES.map((m) => (
                <button
                  key={m.id}
                  type="button"
                  className={`rp-segmented-btn ${activeLane.mode === m.id ? 'is-active' : ''}`}
                  onClick={() => updateActiveLane((lane) => ({ ...lane, mode: m.id }))}
                  title={m.description}
                >
                  {m.label}
                </button>
              ))}
            </div>
          </div>

          <div className="rp-oracle-toolbar-right">
            {generatedPlan.trim().length > 0 && (
              <button
                type="button"
                className="rp-oracle-context-chip is-accent"
                onClick={handleImportBuilderPlan}
                title="Load generated Context Builder plan into this lane"
              >
                <SparklesIcon size={12} />
                <span>Import Builder Plan</span>
              </button>
            )}

            <button
              type="button"
              className="rp-oracle-context-chip"
              onClick={() => toggleContextDrawer()}
              title="Open Context Composer to adjust attached workspace files"
            >
              <LayersIcon size={12} />
              <span>
                {selectedPaths.length} file{selectedPaths.length === 1 ? '' : 's'} ·{' '}
                {formatTokensCompact(estimatedTokens)} tok
              </span>
            </button>
          </div>
        </div>

        {/* Daemon v2 HTTP Streaming Notice / Missing Key Quick Link */}
        <div className="rp-oracle-status-strip">
          <span className="rp-oracle-status-text">
            {providerConfigured
              ? connected
                ? `${activeProvider.displayName} ready (${activeModel.label}) · Live HTTP streaming active via daemon oracle.send.`
                : `${activeProvider.displayName} ready (${activeModel.label}) · Offline preview & plan handoff active.`
              : `${activeProvider.displayName} API key not configured yet — preview mode active.`}
          </span>
          {!providerConfigured && (
            <button
              type="button"
              className="rp-btn rp-btn-ghost rp-btn-xs"
              onClick={() => {
                setOraclePopoverOpen(false);
                openModal('settings', 'apiProviders');
              }}
            >
              Configure Key…
            </button>
          )}
          {handoffNotice && <span className="rp-oracle-handoff-toast">{handoffNotice}</span>}
        </div>

        {/* Transcript Viewport (ChatMessagesView) */}
        <div className="rp-oracle-transcript" ref={transcriptRef}>
          {activeLane.messages.length === 0 ? (
            <div className="rp-oracle-empty">
              <div className="rp-oracle-empty-icon">
                <BrainIcon size={24} />
              </div>
              <h4>
                {activeLane.mode === 'plan'
                  ? 'Architect a Plan with Oracle'
                  : activeLane.mode === 'review'
                    ? 'Review Changes with Oracle'
                    : 'Ask Oracle about Selected Context'}
              </h4>
              <p className="rp-muted-note">
                Query across all 12 HTTP providers with your{' '}
                <strong>
                  {selectedPaths.length} selected file{selectedPaths.length === 1 ? '' : 's'}
                </strong>{' '}
                (~{formatTokensCompact(estimatedTokens)} tokens), compare lanes side-by-side, and
                hand off plans directly into Agent Mode.
              </p>
              {selectedPaths.length > 0 && (
                <div className="rp-oracle-attached-preview">
                  {selectedPaths.slice(0, 5).map((path) => (
                    <span key={path} className="rp-inline-file-pill rp-mono">
                      <FileTextIcon size={11} />
                      <span className="rp-truncate">{path}</span>
                    </span>
                  ))}
                  {selectedPaths.length > 5 && (
                    <span className="rp-muted-note">+{selectedPaths.length - 5} more</span>
                  )}
                </div>
              )}
            </div>
          ) : (
            <div className="rp-oracle-messages">
              {activeLane.messages.map((msg, idx) => (
                <div key={msg.id} className="rp-oracle-msg-wrap">
                  <MessageBubble
                    id={msg.id}
                    role={msg.role}
                    text={msg.text}
                    providerBadge={msg.providerBadge}
                    timestampISO={msg.timestampISO}
                    isLatestAssistant={idx === activeLane.messages.length - 1 && !activeStreamingText}
                  />
                  {msg.role === 'assistant' && (
                    <div className="rp-oracle-msg-actions">
                      <button
                        type="button"
                        className="rp-btn rp-btn-ghost rp-btn-xs"
                        onClick={() => void handleCopyMessage(msg)}
                      >
                        {copiedId === msg.id ? <CheckIcon size={11} /> : <CopyIcon size={11} />}
                        <span>{copiedId === msg.id ? 'Copied' : 'Copy'}</span>
                      </button>
                      <button
                        type="button"
                        className="rp-btn rp-btn-ghost rp-btn-xs"
                        onClick={() => void handleUseAsPrompt(msg.text)}
                      >
                        <span>Use as Prompt</span>
                      </button>
                      <button
                        type="button"
                        className="rp-btn rp-btn-subtle rp-btn-xs"
                        onClick={() => void handleSendToActiveAgent(msg.text)}
                      >
                        <SparklesIcon size={11} />
                        <span>Send to Active Agent</span>
                      </button>
                    </div>
                  )}
                </div>
              ))}
              {(isLaneStreaming || activeStreamingText) && (
                <div className="rp-oracle-msg-wrap">
                  <MessageBubble
                    id={`oracle-streaming-${activeLane.id}`}
                    role="assistant"
                    text={activeStreamingText || 'Thinking…'}
                    providerBadge={`${activeProvider.shortBadge} · ${activeModel.label}`}
                    isLatestAssistant
                    isStreaming
                  />
                </div>
              )}
            </div>
          )}
        </div>

        {/* Inline Oracle Composer */}
        <div className="rp-oracle-composer">
          <textarea
            ref={composerRef}
            className="rp-oracle-textarea"
            rows={2}
            placeholder={
              activeLane.mode === 'plan'
                ? 'Describe the architecture or feature plan… (Enter to send, Shift+Enter newline)'
                : activeLane.mode === 'review'
                  ? 'Describe what to audit or review… (Enter to send, Shift+Enter newline)'
                  : 'Ask Oracle a question about the selected context… (Enter to send, Shift+Enter newline)'
            }
            value={draft}
            onChange={(e) => setDraft(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.shiftKey) {
                e.preventDefault();
                void handleSend();
              }
            }}
          />
          <div className="rp-oracle-composer-footer">
            <span className="rp-muted-note rp-mono">
              {activeProvider.shortBadge} · {activeModel.label} ·{' '}
              {formatTokensCompact(activeModel.contextWindow)} ctx
            </span>
            <div className="rp-oracle-composer-btns">
              {activeLane.messages.length > 0 && (
                <button
                  type="button"
                  className="rp-btn rp-btn-ghost rp-btn-xs"
                  onClick={() => updateActiveLane((lane) => ({ ...lane, messages: [] }))}
                >
                  Clear Lane
                </button>
              )}
              <button
                type="button"
                className="rp-btn rp-btn-primary rp-btn-sm"
                onClick={() => void handleSend()}
                disabled={!draft.trim() || isLaneStreaming}
              >
                <SendIcon size={12} />
                <span>{isLaneStreaming ? 'Streaming…' : 'Send'}</span>
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}
