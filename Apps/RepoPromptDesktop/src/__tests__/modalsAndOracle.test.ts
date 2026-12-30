import { describe, expect, it } from 'vitest';
import {
  ORACLE_HTTP_PROVIDERS,
  buildOracleLocalPreviewResponse,
  createOracleLane,
  getOracleProviderSpec,
} from '../components/agent/OracleChatPopover';
import { resolveMcpToolbarVisualState } from '../components/chrome/MCPServerTogglePopover';
import {
  type NavigationHudItem,
  rankNavigationHudItems,
  scoreHudFuzzyMatch,
} from '../components/modals/NavigationHUDModal';
import {
  extractSelectTabPayload,
  formatSettingsWindowTitle,
  parseSettingsWindowParams,
} from '../components/modals/SettingsModal';
import {
  FULL_SHORTCUT_REFERENCE_ROWS,
  SETTINGS_SECTIONS,
  SETTINGS_TABS,
  resolveSettingsTabId,
  resolveWorkflowPresetScope,
  searchSettingsTabs,
} from '../components/modals/settingsRegistry';
import { UI_SYNC_SENDER_ID, useWorkbenchStore } from '../store/workbenchStore';

describe('UI-4 Settings Registry (6 Sections / 27 Tabs), Navigation HUD, Oracle & MCP Store', () => {
  it('defines exact 6 canonical Settings sections and 27 visible tabs with Overview first in Agent Mode', () => {
    expect(SETTINGS_SECTIONS).toHaveLength(6);
    expect(SETTINGS_SECTIONS.map((s) => s.title)).toEqual([
      'Agent Mode',
      'General',
      'MCP Server',
      'Models & Providers',
      'Workspaces',
      'Prompting',
    ]);

    // Exact tab counts per section: 7 + 7 + 4 + 4 + 2 + 3 = 27
    expect(SETTINGS_SECTIONS.map((s) => s.tabIds.length)).toEqual([7, 7, 4, 4, 2, 3]);
    expect(SETTINGS_TABS).toHaveLength(27);

    // Exact Agent Mode order with Overview FIRST (SettingsView.swift:243-247)
    expect(SETTINGS_SECTIONS[0].tabIds).toEqual([
      'overview',
      'cliProviders',
      'agentModels',
      'agentPermissions',
      'agentWorkflows',
      'agentDecisions',
      'contextBuilder',
    ]);

    // Every section tabId exists in SETTINGS_TABS and has no duplicates
    const allSectionTabIds = SETTINGS_SECTIONS.flatMap((s) => s.tabIds);
    expect(new Set(allSectionTabIds).size).toBe(27);
    expect(SETTINGS_TABS.every((t) => allSectionTabIds.includes(t.id))).toBe(true);

    // Legacy alias tabs (.copyPresets / .chatPresets) are excluded from visible tabs and resolve to workflowPresets
    expect(SETTINGS_TABS.some((t) => (t.id as string) === 'copyPresets')).toBe(false);
    expect(SETTINGS_TABS.some((t) => (t.id as string) === 'chatPresets')).toBe(false);
    expect(resolveSettingsTabId('copyPresets')).toBe('workflowPresets');
    expect(resolveSettingsTabId('chatPresets')).toBe('workflowPresets');
    expect(resolveSettingsTabId('copy-presets')).toBe('workflowPresets');
    expect(resolveSettingsTabId('chat-presets')).toBe('workflowPresets');
    expect(resolveWorkflowPresetScope('copyPresets')).toBe('copy');
    expect(resolveWorkflowPresetScope('chatPresets')).toBe('chat');
    expect(resolveWorkflowPresetScope('workflowPresets')).toBe('all');

    // Kebab-case & Swift enum deep-link aliases normalize properly
    expect(resolveSettingsTabId('cli-providers')).toBe('cliProviders');
    expect(resolveSettingsTabId('agent-decisions')).toBe('agentDecisions');
    expect(resolveSettingsTabId('modelRouter')).toBe('agentDecisions');
    expect(resolveSettingsTabId('permissions')).toBe('workspaceApprovals');
    expect(resolveSettingsTabId('apiGeneral')).toBe('apiProviders');
    expect(resolveSettingsTabId('promptOrder')).toBe('copyPromptOrder');
    expect(FULL_SHORTCUT_REFERENCE_ROWS.length).toBeGreaterThanOrEqual(18);
  });

  it('filters Settings tabs across both title and searchTags alphabetically', () => {
    expect(searchSettingsTabs('')).toEqual([]);

    const piMatches = searchSettingsTabs('antigravity');
    expect(piMatches.some((t) => t.id === 'cliProviders')).toBe(true);
    expect(piMatches.some((t) => t.id === 'agentModels')).toBe(true);

    const keyringMatches = searchSettingsTabs('keyring');
    expect(keyringMatches.map((t) => t.id)).toEqual(['apiProviders']);

    const yoloMatches = searchSettingsTabs('yolo');
    expect(yoloMatches.map((t) => t.id)).toEqual(['agentPermissions']);

    const copyPresetTagMatches = searchSettingsTabs('copy presets');
    expect(copyPresetTagMatches.map((t) => t.id)).toEqual(['workflowPresets']);

    // Results are sorted alphabetically by title
    const modelMatches = searchSettingsTabs('model');
    const titles = modelMatches.map((t) => t.title);
    expect(titles).toEqual([...titles].sort((a, b) => a.localeCompare(b)));
  });

  it('ranks Navigation HUD items with attention-first empty ordering and fuzzy query matching', () => {
    const items: NavigationHudItem[] = [
      { id: 'act-1', category: 'action', title: 'Open Settings', keywords: ['preferences'] },
      { id: 'ws-1', category: 'workspace', title: 'repoprompt-ce', subtitle: '/repo/repoprompt-ce' },
      { id: 'st-1', category: 'stashed', title: 'Old refactor', providerId: 'codex' },
      { id: 'sess-1', category: 'session', title: 'Pi RPC Streaming', providerId: 'pi' },
      {
        id: 'att-1',
        category: 'attention',
        title: 'Antigravity Migration',
        attentionReason: 'Awaiting approval',
        providerId: 'antigravity',
      },
    ];

    // Empty query orders: attention -> session -> stashed -> workspace -> action
    const emptyRanked = rankNavigationHudItems(items, '');
    expect(emptyRanked.map((i) => i.id)).toEqual(['att-1', 'sess-1', 'st-1', 'ws-1', 'act-1']);

    // Exact/prefix title matches beat partial/keyword matches
    const settingsRanked = rankNavigationHudItems(items, 'Open Set');
    expect(settingsRanked[0].id).toBe('act-1');

    // Provider match surfaces matching agent session
    const agyRanked = rankNavigationHudItems(items, 'antigravity');
    expect(agyRanked[0].id).toBe('att-1');

    // Subsequence fuzzy match works (e.g. "pirpc" -> "Pi RPC Streaming")
    expect(scoreHudFuzzyMatch(items[3], 'pirpc')).not.toBeNull();
    const subseqRanked = rankNavigationHudItems(items, 'pirpc');
    expect(subseqRanked[0].id).toBe('sess-1');

    // Non-matching query returns empty list
    expect(rankNavigationHudItems(items, 'zzzz-no-match')).toEqual([]);
  });

  it('exposes all 12 canonical HTTP providers in Oracle matching AIProviderType.swift:3-15', () => {
    expect(ORACLE_HTTP_PROVIDERS).toHaveLength(12);
    expect(ORACLE_HTTP_PROVIDERS.map((p) => p.id)).toEqual([
      'anthropic',
      'openAI',
      'ollama',
      'azure',
      'openRouter',
      'gemini',
      'deepseek',
      'customProvider',
      'fireworks',
      'grok',
      'groq',
      'zAI',
    ]);

    for (const provider of ORACLE_HTTP_PROVIDERS) {
      expect(provider.models.length).toBeGreaterThan(0);
      expect(getOracleProviderSpec(provider.id).displayName).toBe(provider.displayName);
    }

    const lane = createOracleLane(2, 'gemini', 'review');
    expect(lane.title).toBe('Oracle 2');
    expect(lane.providerId).toBe('gemini');
    expect(lane.mode).toBe('review');
    expect(lane.modelId).toBe('gemini-2.5-pro');

    const preview = buildOracleLocalPreviewResponse({
      mode: 'plan',
      provider: getOracleProviderSpec('anthropic'),
      modelLabel: 'Claude Opus 4.6',
      prompt: 'Design the IPC v2 event hub',
      selectedPaths: ['Sources/RepoPromptDaemonCore/DaemonHost.swift'],
      estimatedTokens: 2450,
      workspaceName: 'repoprompt-ce',
    });
    expect(preview).toContain('Oracle Plan Handoff Preview');
    expect(preview).toContain('DaemonHost.swift');
    expect(preview).toContain('oracle.send');
  });

  it('wires MCP running toggle, live event feed, HUD scope, and native titlebar state in workbenchStore', () => {
    const store = useWorkbenchStore.getState();

    store.setMcpRunning(false);
    expect(useWorkbenchStore.getState().mcpState.running).toBe(false);
    expect(useWorkbenchStore.getState().mcpEvents[0]?.message).toContain('paused');

    store.setMcpRunning(true);
    expect(useWorkbenchStore.getState().mcpState.running).toBe(true);
    expect(useWorkbenchStore.getState().mcpEvents[0]?.message).toContain('listening');

    store.setNavigationHudScope('all');
    expect(useWorkbenchStore.getState().navigationHudScope).toBe('all');

    store.setUseNativeTitlebar(true);
    expect(useWorkbenchStore.getState().useNativeTitlebar).toBe(true);
    store.setUseNativeTitlebar(false);
    expect(useWorkbenchStore.getState().useNativeTitlebar).toBe(false);

    store.openModal('settings', 'mcpTools');
    expect(useWorkbenchStore.getState().activeModal).toBe('settings');
    expect(useWorkbenchStore.getState().settingsInitialTab).toBe('mcpTools');
    store.closeModal();
    expect(useWorkbenchStore.getState().activeModal).toBeNull();
  });

  it('parses dedicated Settings window query params, tab retarget payloads, and window titles', () => {
    expect(parseSettingsWindowParams('')).toEqual({
      isSettingsWindow: false,
      initialTab: 'overview',
    });
    expect(parseSettingsWindowParams('?window=settings')).toEqual({
      isSettingsWindow: true,
      initialTab: 'overview',
    });
    expect(parseSettingsWindowParams('?window=settings&tab=agentPermissions')).toEqual({
      isSettingsWindow: true,
      initialTab: 'agentPermissions',
    });
    expect(parseSettingsWindowParams('?window=main&tab=appearance')).toEqual({
      isSettingsWindow: false,
      initialTab: 'appearance',
    });

    expect(extractSelectTabPayload('mcpTools')).toBe('mcpTools');
    expect(extractSelectTabPayload({ tab: 'apiProviders' })).toBe('apiProviders');
    expect(extractSelectTabPayload('   ')).toBeNull();
    expect(extractSelectTabPayload(null)).toBeNull();

    expect(formatSettingsWindowTitle('Appearance')).toBe('Settings — Appearance');
    expect(formatSettingsWindowTitle('Agent Permissions')).toBe('Settings — Agent Permissions');
  });

  it('applies cross-window UI sync patches and suppresses self-echo loops', () => {
    const store = useWorkbenchStore.getState();
    const initialTheme = store.appearanceMode;
    const initialScale = store.fontScale;

    // Self-echo message from the same window must be ignored
    store.applyUiSyncPatch({
      senderId: UI_SYNC_SENDER_ID,
      patch: {
        appearanceMode: 'dark',
        fontScale: 'extraLarge',
      },
    });
    expect(useWorkbenchStore.getState().appearanceMode).toBe(initialTheme);
    expect(useWorkbenchStore.getState().fontScale).toBe(initialScale);

    // Patch from a peer window updates Theme, Font Scale, Permissions, Native Titlebar, Color, Settings, Credentials
    store.applyUiSyncPatch({
      senderId: 'peer-settings-window',
      patch: {
        appearanceMode: 'dark',
        fontScale: 'large',
        useNativeTitlebar: true,
        providerPermissions: { pi: 'readOnly', antigravity: 'autoEdit' },
        subagentPermissionPolicy: 'readOnly',
        workspaceColorId: 'indigo',
        settings: {
          defaultExportFormat: 'markdown',
          autoApproveSafeReads: false,
          backgroundDaemonMode: true,
        },
        credentials: [
          { id: 'anthropic', label: 'Anthropic API Key', configured: true, source: 'keychain' },
        ],
      },
    });

    const synced = useWorkbenchStore.getState();
    expect(synced.appearanceMode).toBe('dark');
    expect(synced.fontScale).toBe('large');
    expect(synced.useNativeTitlebar).toBe(true);
    expect(synced.providerPermissions.pi).toBe('readOnly');
    expect(synced.subagentPermissionPolicy).toBe('readOnly');
    expect(synced.workspaceColorId).toBe('indigo');
    expect(synced.settings.defaultExportFormat).toBe('markdown');
    expect(synced.exportFormat).toBe('markdown');
    expect(synced.settings.backgroundDaemonMode).toBe(true);
    expect(synced.credentials).toHaveLength(1);
    expect(synced.credentials[0]?.id).toBe('anthropic');
  });

  it('resolves MCPToolbarVisualState icon tones and persists/syncs MCP quick settings', () => {
    // Active (green) when running + connected without errors
    expect(
      resolveMcpToolbarVisualState({ connected: true, running: true, errorMessage: null }),
    ).toMatchObject({
      kind: 'active',
      tone: 'green',
      statusLabel: 'Active',
    });

    // Attention (amber) when connecting or reporting an error
    expect(
      resolveMcpToolbarVisualState({ connected: false, running: true, errorMessage: null }),
    ).toMatchObject({
      kind: 'attention',
      tone: 'amber',
      statusLabel: 'Connecting…',
    });
    expect(
      resolveMcpToolbarVisualState({
        connected: true,
        running: true,
        errorMessage: 'Listener socket unavailable',
      }),
    ).toMatchObject({
      kind: 'attention',
      tone: 'amber',
      helpText: 'Listener socket unavailable',
    });

    // Inactive (muted gray) when paused
    expect(
      resolveMcpToolbarVisualState({ connected: true, running: false, errorMessage: null }),
    ).toMatchObject({
      kind: 'inactive',
      tone: 'gray',
      statusLabel: 'Inactive',
    });

    // Store persistence & cross-window sync for MCP Quick Settings
    const store = useWorkbenchStore.getState();
    store.setMcpAutoStart(false);
    store.setMcpUseModelPresets(false);
    store.setMcpOraclePresetId('fast-review-sonnet');
    store.setMcpFallbackOracleModel('openAI::gpt-5.3');

    expect(useWorkbenchStore.getState().mcpAutoStart).toBe(false);
    expect(useWorkbenchStore.getState().mcpUseModelPresets).toBe(false);
    expect(useWorkbenchStore.getState().mcpOraclePresetId).toBe('fast-review-sonnet');
    expect(useWorkbenchStore.getState().mcpFallbackOracleModel).toBe('openAI::gpt-5.3');
    expect(useWorkbenchStore.getState().mcpEnabledToolsCount).toBe(11);

    store.applyUiSyncPatch({
      senderId: 'peer-main-window',
      patch: {
        mcpAutoStart: true,
        mcpUseModelPresets: true,
        mcpOraclePresetId: 'architect-opus',
        mcpFallbackOracleModel: 'anthropic::claude-sonnet-4-6',
      },
    });
    expect(useWorkbenchStore.getState().mcpAutoStart).toBe(true);
    expect(useWorkbenchStore.getState().mcpUseModelPresets).toBe(true);
    expect(useWorkbenchStore.getState().mcpOraclePresetId).toBe('architect-opus');
    expect(useWorkbenchStore.getState().mcpFallbackOracleModel).toBe('anthropic::claude-sonnet-4-6');
  });
});
