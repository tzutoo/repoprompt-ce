/**
 * Canonical 6-Section / 27-Tab Settings Registry matching:
 * - `Sources/RepoPrompt/Features/Settings/Views/SettingsView.swift:41-66,241-263,562-1279`
 * - Section 5.6(3) & Section 5.7(D) of the Desktop UI Parity specification.
 */

export type SettingsSectionId =
  | 'agentMode'
  | 'general'
  | 'mcp'
  | 'modelsProviders'
  | 'workspaces'
  | 'prompting';

export type SettingsTabId =
  // 1. Agent Mode (7 — exact order with Overview FIRST)
  | 'overview'
  | 'cliProviders'
  | 'agentModels'
  | 'agentPermissions'
  | 'agentWorkflows'
  | 'agentDecisions'
  | 'contextBuilder'
  // 2. General (7)
  | 'appearance'
  | 'notifications'
  | 'updates'
  | 'keyboardShortcuts'
  | 'advanced'
  | 'telemetry'
  | 'remote'
  // 3. MCP Server (4)
  | 'mcpServer'
  | 'mcpTools'
  | 'workspaceApprovals'
  | 'modelPresets'
  // 4. Models & Providers (4)
  | 'apiProviders'
  | 'openRouter'
  | 'customApi'
  | 'modelConfig'
  // 5. Workspaces (2)
  | 'manageWorkspaces'
  | 'managePresets'
  // 6. Prompting (3)
  | 'chatSettings'
  | 'workflowPresets'
  | 'copyPromptOrder';

export type SettingsIconKey =
  | 'brain'
  | 'terminal'
  | 'cpu'
  | 'lock'
  | 'workflow'
  | 'route'
  | 'sparkles'
  | 'sliders'
  | 'bell'
  | 'refresh'
  | 'code'
  | 'gear'
  | 'shield'
  | 'server'
  | 'wrench'
  | 'layers'
  | 'folder'
  | 'chat'
  | 'copy';

export interface SettingsSectionSpec {
  readonly id: SettingsSectionId;
  readonly title: string;
  readonly tabIds: readonly SettingsTabId[];
}

export interface SettingsTabSpec {
  readonly id: SettingsTabId;
  readonly sectionId: SettingsSectionId;
  readonly title: string;
  readonly description: string;
  readonly icon: SettingsIconKey;
  readonly searchTags: readonly string[];
}

export const SETTINGS_SECTIONS: readonly SettingsSectionSpec[] = [
  {
    id: 'agentMode',
    title: 'Agent Mode',
    tabIds: [
      'overview',
      'cliProviders',
      'agentModels',
      'agentPermissions',
      'agentWorkflows',
      'agentDecisions',
      'contextBuilder',
    ],
  },
  {
    id: 'general',
    title: 'General',
    tabIds: [
      'appearance',
      'notifications',
      'updates',
      'keyboardShortcuts',
      'advanced',
      'telemetry',
      'remote',
    ],
  },
  {
    id: 'mcp',
    title: 'MCP Server',
    tabIds: ['mcpServer', 'mcpTools', 'workspaceApprovals', 'modelPresets'],
  },
  {
    id: 'modelsProviders',
    title: 'Models & Providers',
    tabIds: ['apiProviders', 'openRouter', 'customApi', 'modelConfig'],
  },
  {
    id: 'workspaces',
    title: 'Workspaces',
    tabIds: ['manageWorkspaces', 'managePresets'],
  },
  {
    id: 'prompting',
    title: 'Prompting',
    tabIds: ['chatSettings', 'workflowPresets', 'copyPromptOrder'],
  },
] as const;

export const SETTINGS_TABS: readonly SettingsTabSpec[] = [
  // ---- 1. Agent Mode (7) ----
  {
    id: 'overview',
    sectionId: 'agentMode',
    title: 'Overview',
    description: 'Agent Mode entry point, connected providers, overseer links, and session behavior.',
    icon: 'brain',
    searchTags: [
      'agent mode',
      'overview',
      'behavior',
      'runtime',
      'providers',
      'direct agents',
      'sub-agents',
      'overseer',
      'session cleanup',
      'compose tabs',
    ],
  },
  {
    id: 'cliProviders',
    sectionId: 'agentMode',
    title: 'CLI Providers',
    description: 'Pi Agent (--mode rpc), Google Antigravity (agy acp), Codex, Claude, OpenCode, Devin, Grok Build, and Cursor.',
    icon: 'terminal',
    searchTags: [
      'cli',
      'cli providers',
      'pi',
      'pi agent',
      'rpc',
      'antigravity',
      'agy',
      'acp',
      'claude code',
      'codex',
      'opencode',
      'devin',
      'grok build',
      'cursor',
      'probe',
      'binary path',
      'authentication',
    ],
  },
  {
    id: 'agentModels',
    sectionId: 'agentMode',
    title: 'Agent Models',
    description: 'Discovered model catalogs across Pi, Antigravity, Codex, Claude, and ACP sub-agent roles.',
    icon: 'cpu',
    searchTags: [
      'agent models',
      'pi models',
      'antigravity models',
      'thought level',
      'oracle model',
      'sub-agent roles',
      'explore',
      'engineer',
      'pair',
      'design',
      'recommended models',
    ],
  },
  {
    id: 'agentPermissions',
    sectionId: 'agentMode',
    title: 'Agent Permissions',
    description: 'Fail-closed per-provider security matrix and sub-agent permission inheritance.',
    icon: 'lock',
    searchTags: [
      'agent permissions',
      'permissions',
      'fail-closed',
      'mcpOnly',
      'autoEdit',
      'yolo',
      'sub-agent permissions',
      'sandbox',
      'bash',
      'approval gate',
      'security',
    ],
  },
  {
    id: 'agentWorkflows',
    sectionId: 'agentMode',
    title: 'Agent Workflows',
    description: 'Featured and custom Agent Mode workflow prompts and session housekeeping guidance.',
    icon: 'workflow',
    searchTags: [
      'agent workflows',
      'workflows',
      'built-in workflows',
      'featured workflows',
      'custom workflow',
      'architect',
      'code review',
      'cleanup guidance',
    ],
  },
  {
    id: 'agentDecisions',
    sectionId: 'agentMode',
    title: 'Agent Decisions',
    description: 'Model Router, Auto Effort, routing allowlists, and automated decision policies.',
    icon: 'route',
    searchTags: [
      'agent decisions',
      'model router',
      'router',
      'auto effort',
      'automatic model selection',
      'routing backend',
      'provider allowlist',
    ],
  },
  {
    id: 'contextBuilder',
    sectionId: 'agentMode',
    title: 'Context Builder',
    description: 'Automated context discovery provider, token budget, clarifying questions, and follow-up analysis.',
    icon: 'sparkles',
    searchTags: [
      'context builder',
      'discovery',
      'token budget',
      'clarifying questions',
      'ask_user',
      'follow-up analysis',
      'prompt enhancement',
    ],
  },

  // ---- 2. General (7) ----
  {
    id: 'appearance',
    sectionId: 'general',
    title: 'Appearance',
    description: 'Theme mode (System / Light / Dark), Font Scale presets (14 / 16 / 18px), and window chrome.',
    icon: 'sliders',
    searchTags: [
      'appearance',
      'theme',
      'dark',
      'light',
      'system',
      'font',
      'font scale',
      'text size',
      'titlebar',
      'native titlebar',
      'colors',
      'display',
    ],
  },
  {
    id: 'notifications',
    sectionId: 'general',
    title: 'Notifications',
    description: 'Alerts for approval prompts, clarifying questions, turn completion, and dock badges.',
    icon: 'bell',
    searchTags: [
      'notifications',
      'alerts',
      'banner',
      'badge',
      'approval',
      'question',
      'turn complete',
      'sound',
    ],
  },
  {
    id: 'updates',
    sectionId: 'general',
    title: 'Updates',
    description: 'Daemon build version, active-run-safe upgrade deferral policy, and release channel.',
    icon: 'refresh',
    searchTags: ['updates', 'version', 'daemon', 'upgrade', 'auto update', 'channel'],
  },
  {
    id: 'keyboardShortcuts',
    sectionId: 'general',
    title: 'Keyboard Shortcuts',
    description: 'Cross-OS global, session, and composer shortcut bindings (macOS ⌘/⌥ and Linux/Windows Ctrl/Alt).',
    icon: 'code',
    searchTags: [
      'keyboard',
      'shortcut',
      'shortcuts',
      'hotkey',
      'hotkeys',
      'keybinding',
      'keybindings',
      'navigation hud',
      'remap',
    ],
  },
  {
    id: 'advanced',
    sectionId: 'general',
    title: 'Advanced',
    description: 'Background daemon mode, safe read auto-approvals, codemap indexing, and deep links.',
    icon: 'gear',
    searchTags: [
      'advanced',
      'background daemon',
      'auto approve',
      'safe reads',
      'gitignore',
      'codemap',
      'code structure',
      'deep link',
      'file paths',
    ],
  },
  {
    id: 'telemetry',
    sectionId: 'general',
    title: 'Telemetry',
    description: 'Privacy controls, local diagnostics, and opt-in crash reporting.',
    icon: 'shield',
    searchTags: ['telemetry', 'privacy', 'crash', 'diagnostics', 'analytics'],
  },
  {
    id: 'remote',
    sectionId: 'general',
    title: 'Remote',
    description: 'Local network pairing, read-only observation gateway, and remote control settings.',
    icon: 'server',
    searchTags: ['remote', 'remote control', 'pairing', 'qr code', 'local network', 'gateway', 'observe'],
  },

  // ---- 3. MCP Server (4) ----
  {
    id: 'mcpServer',
    sectionId: 'mcp',
    title: 'MCP Server',
    description: 'Local Model Context Protocol server transport, status, and CLI installation.',
    icon: 'server',
    searchTags: ['mcp', 'mcp server', 'model context protocol', 'transport', 'socket', 'stdio', 'cli'],
  },
  {
    id: 'mcpTools',
    sectionId: 'mcp',
    title: 'Tools',
    description: 'Toggle individual MCP tools exposed to external clients and agents.',
    icon: 'wrench',
    searchTags: ['mcp tools', 'tools', 'tool toggles', 'tool availability', 'read_file', 'apply_edits', 'agent_run'],
  },
  {
    id: 'workspaceApprovals',
    sectionId: 'mcp',
    title: 'Workspace Approvals',
    description: 'Approval policies for workspace-mutating MCP operations and trusted external clients.',
    icon: 'shield',
    searchTags: [
      'workspace approvals',
      'workspace permissions',
      'approvals',
      'trusted clients',
      'create workspace',
      'delete workspace',
      'add folder',
      'security',
    ],
  },
  {
    id: 'modelPresets',
    sectionId: 'mcp',
    title: 'Model Presets',
    description: 'Named model profiles for MCP `chats` and Oracle quick-switching.',
    icon: 'cpu',
    searchTags: ['model presets', 'presets', 'quick switch', 'oracle model presets', 'model profiles'],
  },

  // ---- 4. Models & Providers (4) ----
  {
    id: 'apiProviders',
    sectionId: 'modelsProviders',
    title: 'API Providers',
    description: 'Keyring-backed API credentials for all 12 HTTP providers used by Oracle and Context Builder.',
    icon: 'lock',
    searchTags: [
      'api',
      'api key',
      'api keys',
      'providers',
      'anthropic',
      'openai',
      'ollama',
      'azure',
      'openrouter',
      'gemini',
      'deepseek',
      'custom',
      'fireworks',
      'grok',
      'groq',
      'zai',
      'z.ai',
      'glm',
      'oracle',
      'keyring',
    ],
  },
  {
    id: 'openRouter',
    sectionId: 'modelsProviders',
    title: 'OpenRouter',
    description: 'OpenRouter marketplace routing, model catalog, and fallback preferences.',
    icon: 'route',
    searchTags: ['openrouter', 'open router', 'marketplace', 'llama', 'mistral', 'qwen', 'deepseek'],
  },
  {
    id: 'customApi',
    sectionId: 'modelsProviders',
    title: 'Custom API',
    description: 'Self-hosted and OpenAI-compatible custom API endpoints, base URLs, and headers.',
    icon: 'server',
    searchTags: ['custom', 'custom api', 'custom provider', 'endpoint', 'base url', 'self-hosted', 'local api'],
  },
  {
    id: 'modelConfig',
    sectionId: 'modelsProviders',
    title: 'Model Config',
    description: 'Per-model temperature, max output tokens, and context window overrides.',
    icon: 'sliders',
    searchTags: ['model config', 'model overrides', 'temperature', 'max tokens', 'context window', 'parameters'],
  },

  // ---- 5. Workspaces (2) ----
  {
    id: 'manageWorkspaces',
    sectionId: 'workspaces',
    title: 'Manage Workspaces',
    description: 'Recent workspaces, root folders, and 14-color WorkspaceColor stickers.',
    icon: 'folder',
    searchTags: ['workspace', 'workspaces', 'manage workspaces', 'recent workspaces', 'workspace color', 'folder'],
  },
  {
    id: 'managePresets',
    sectionId: 'workspaces',
    title: 'Manage Presets',
    description: 'Reusable workspace templates, root sets, and ignore-rule presets.',
    icon: 'layers',
    searchTags: ['manage presets', 'workspace presets', 'project presets', 'templates', 'ignore rules'],
  },

  // ---- 6. Prompting (3) ----
  {
    id: 'chatSettings',
    sectionId: 'prompting',
    title: 'Chat Settings',
    description: 'Oracle & built-in chat formatting, markdown rendering, and transcript behavior.',
    icon: 'chat',
    searchTags: ['chat', 'chat settings', 'messages', 'markdown', 'code blocks', 'oracle chat'],
  },
  {
    id: 'workflowPresets',
    sectionId: 'prompting',
    title: 'Workflow Presets',
    description: 'Unified Copy & Chat workflow presets (replaces legacy Copy Presets and Chat Presets).',
    icon: 'layers',
    searchTags: [
      'workflow presets',
      'copy presets',
      'chat presets',
      'copy modes',
      'chat modes',
      'architect mode',
      'review mode',
      'xml mode',
      'manual mode',
      'presets',
    ],
  },
  {
    id: 'copyPromptOrder',
    sectionId: 'prompting',
    title: 'Copy Prompt Order',
    description: 'Default export format (XML / Markdown) and section ordering for exported prompts.',
    icon: 'copy',
    searchTags: [
      'prompt order',
      'copy prompt order',
      'export format',
      'xml',
      'markdown',
      'prompt sequence',
      'copy order',
    ],
  },
] as const;

const SETTINGS_TAB_MAP = new Map<SettingsTabId, SettingsTabSpec>(
  SETTINGS_TABS.map((tab) => [tab.id, tab]),
);

const SETTINGS_TAB_ALIASES: Record<string, SettingsTabId> = {
  // Agent Mode
  overview: 'overview',
  agentmode: 'overview',
  'agent-mode': 'overview',
  cliproviders: 'cliProviders',
  'cli-providers': 'cliProviders',
  agentmodels: 'agentModels',
  'agent-models': 'agentModels',
  agentpermissions: 'agentPermissions',
  'agent-permissions': 'agentPermissions',
  agentworkflows: 'agentWorkflows',
  'agent-workflows': 'agentWorkflows',
  agentdecisions: 'agentDecisions',
  'agent-decisions': 'agentDecisions',
  modelrouter: 'agentDecisions',
  'model-router': 'agentDecisions',
  contextbuilder: 'contextBuilder',
  'context-builder': 'contextBuilder',
  // General
  appearance: 'appearance',
  notifications: 'notifications',
  updates: 'updates',
  licenseupdates: 'updates',
  'license-updates': 'updates',
  keyboardshortcuts: 'keyboardShortcuts',
  'keyboard-shortcuts': 'keyboardShortcuts',
  advanced: 'advanced',
  telemetry: 'telemetry',
  remote: 'remote',
  // MCP Server
  mcpserver: 'mcpServer',
  'mcp-server': 'mcpServer',
  mcp: 'mcpServer',
  mcptools: 'mcpTools',
  'mcp-tools': 'mcpTools',
  tools: 'mcpTools',
  workspaceapprovals: 'workspaceApprovals',
  'workspace-approvals': 'workspaceApprovals',
  permissions: 'workspaceApprovals',
  modelpresets: 'modelPresets',
  'model-presets': 'modelPresets',
  // Models & Providers
  apiproviders: 'apiProviders',
  'api-providers': 'apiProviders',
  apigeneral: 'apiProviders',
  openrouter: 'openRouter',
  'open-router': 'openRouter',
  customapi: 'customApi',
  'custom-api': 'customApi',
  customprovider: 'customApi',
  modelconfig: 'modelConfig',
  'model-config': 'modelConfig',
  modeloverrides: 'modelConfig',
  // Workspaces
  manageworkspaces: 'manageWorkspaces',
  'manage-workspaces': 'manageWorkspaces',
  managepresets: 'managePresets',
  'manage-presets': 'managePresets',
  // Prompting + Legacy Aliases
  chatsettings: 'chatSettings',
  'chat-settings': 'chatSettings',
  workflowpresets: 'workflowPresets',
  'workflow-presets': 'workflowPresets',
  copypresets: 'workflowPresets',
  'copy-presets': 'workflowPresets',
  chatpresets: 'workflowPresets',
  'chat-presets': 'workflowPresets',
  copypromptorder: 'copyPromptOrder',
  'copy-prompt-order': 'copyPromptOrder',
  promptorder: 'copyPromptOrder',
};

export function getSettingsTab(id: SettingsTabId): SettingsTabSpec {
  return SETTINGS_TAB_MAP.get(id) ?? SETTINGS_TABS[0];
}

export function resolveSettingsTabId(raw?: string | null): SettingsTabId {
  if (!raw) return 'overview';
  const trimmed = raw.trim();
  if (SETTINGS_TAB_MAP.has(trimmed as SettingsTabId)) {
    return trimmed as SettingsTabId;
  }
  const normalized = trimmed.toLowerCase();
  return SETTINGS_TAB_ALIASES[normalized] ?? 'overview';
}

export function resolveWorkflowPresetScope(raw?: string | null): 'all' | 'copy' | 'chat' {
  const lower = (raw ?? '').trim().toLowerCase();
  if (lower === 'copypresets' || lower === 'copy-presets') return 'copy';
  if (lower === 'chatpresets' || lower === 'chat-presets') return 'chat';
  return 'all';
}

/**
 * Mirrors `SettingsView.swift:54-66`: filters all 27 visible tabs across `title` and `searchTags`,
 * sorted alphabetically by title.
 */
export function searchSettingsTabs(query: string): SettingsTabSpec[] {
  const q = query.trim().toLowerCase();
  if (!q) return [];
  return SETTINGS_TABS.filter((tab) => {
    if (tab.title.toLowerCase().includes(q)) return true;
    return tab.searchTags.some((tag) => tag.toLowerCase().includes(q));
  }).sort((a, b) => a.title.localeCompare(b.title));
}

export interface ShortcutTableRow {
  readonly action: string;
  readonly macBinding: string;
  readonly nonMacBinding: string;
  readonly scope: 'Global window' | 'Active session' | 'Composer-local only';
}

/**
 * Full §5.7(D) cross-OS shortcut table matching `Shortcuts.swift:16-118` and `LocalKeyboardShortcut.swift:13-67`.
 */
export const FULL_SHORTCUT_REFERENCE_ROWS: readonly ShortcutTableRow[] = [
  {
    action: 'Toggle Context Composer Inspector',
    macBinding: '⌘P',
    nonMacBinding: 'Ctrl+P',
    scope: 'Global window',
  },
  {
    action: 'Toggle Sessions Sidebar',
    macBinding: '⌥⌘B',
    nonMacBinding: 'Ctrl+Alt+B',
    scope: 'Global window',
  },
  {
    action: 'New Agent Session',
    macBinding: '⌥⌘N / ⌘T',
    nonMacBinding: 'Ctrl+Alt+N / Ctrl+T',
    scope: 'Global window',
  },
  {
    action: 'Close / Stash Current Session',
    macBinding: '⌘W / ⇧⌘E',
    nonMacBinding: 'Ctrl+W / Ctrl+Shift+E',
    scope: 'Global window',
  },
  {
    action: 'Reopen Stashed Session',
    macBinding: '⇧⌘T',
    nonMacBinding: 'Ctrl+Shift+T',
    scope: 'Global window',
  },
  {
    action: 'Navigation HUD (Current Window / All)',
    macBinding: '⌘K / ⇧⌘K',
    nonMacBinding: 'Ctrl+K / Ctrl+Shift+K',
    scope: 'Global window',
  },
  {
    action: 'Next Attention Session',
    macBinding: '⇧⌘A',
    nonMacBinding: 'Ctrl+Shift+A',
    scope: 'Global window',
  },
  {
    action: 'Previous / Next Root Session',
    macBinding: '⌥⌘[ / ⌥⌘]',
    nonMacBinding: 'Ctrl+Alt+[ / Ctrl+Alt+]',
    scope: 'Global window',
  },
  {
    action: 'Switch Session Tab 1..9',
    macBinding: '⌘1..⌘9',
    nonMacBinding: 'Ctrl+1..Ctrl+9',
    scope: 'Global window',
  },
  {
    action: 'Switch Copy Preset 1..9',
    macBinding: '⌥⌘1..⌥⌘9',
    nonMacBinding: 'Ctrl+Alt+1..Ctrl+Alt+9',
    scope: 'Global window',
  },
  {
    action: 'Focus Agent Composer',
    macBinding: '⌘L',
    nonMacBinding: 'Ctrl+L',
    scope: 'Global window',
  },
  {
    action: 'Stop Active Agent Run',
    macBinding: '⌘.',
    nonMacBinding: 'Ctrl+.',
    scope: 'Global window',
  },
  {
    action: 'Pin / Rename / Handoff / Copy ID',
    macBinding: '⇧⌘P / ⇧⌘R / ⇧⌘H / ⌥⌘C',
    nonMacBinding: 'Ctrl+Shift+P / R / H / Ctrl+Alt+C',
    scope: 'Active session',
  },
  {
    action: 'Settings Window',
    macBinding: '⌘,',
    nonMacBinding: 'Ctrl+,',
    scope: 'Global window',
  },
  {
    action: 'New Window / Close Window',
    macBinding: '⌘N / ⇧⌘W',
    nonMacBinding: 'Ctrl+N / Ctrl+Shift+W',
    scope: 'Global window',
  },
  {
    action: 'Next / Previous Session Tab',
    macBinding: 'Ctrl+Tab / Ctrl+Shift+Tab',
    nonMacBinding: 'Ctrl+Tab / Ctrl+Shift+Tab',
    scope: 'Global window',
  },
  {
    action: 'Save / Save Copy / Search-Select (⌘S family)',
    macBinding: '⌘S / ⇧⌘S / ⌥⌘S / ⌥⌘P',
    nonMacBinding: 'Ctrl+S / Ctrl+Shift+S / Ctrl+Alt+S / Ctrl+Alt+P',
    scope: 'Global window',
  },
  {
    action: 'Re-prompt Draft / Send Original',
    macBinding: '⌘↩ / ⇧⌘O',
    nonMacBinding: 'Ctrl+Enter / Ctrl+Shift+O',
    scope: 'Composer-local only',
  },
] as const;
