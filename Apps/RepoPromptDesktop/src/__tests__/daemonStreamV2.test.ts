import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { useAgentPaneStore } from '../components/agent/agentPaneStore';
import {
  DaemonClient,
  type DaemonAgentSessionDetail,
  type DaemonEventFrame,
  type DaemonHelloResponse,
  type DaemonInteractionRequestFrame,
  type DaemonProviderDescriptor,
  type DaemonTransport,
} from '../protocol/daemonClient';
import {
  daemonDeltaCoalescer,
  handleDaemonEventFrame,
  handleDaemonInteractionFrame,
} from '../protocol/daemonStream';
import { useWorkbenchStore } from '../store/workbenchStore';

interface RecordedRPC {
  method: string;
  params?: Record<string, unknown>;
}

interface RecordedInteractionResponse {
  interactionId: string;
  decision: unknown;
}

class FakeV2DaemonTransport implements DaemonTransport {
  readonly calls: RecordedRPC[] = [];
  readonly interactionResponses: RecordedInteractionResponse[] = [];

  providers: DaemonProviderDescriptor[] = [
    {
      id: 'pi',
      displayName: 'pi',
      kind: 'rpc',
      available: true,
      executablePath: '/opt/homebrew/bin/pi',
      permissionLevel: 'readOnly',
      supportsImages: true,
      supportsThinkingLevel: true,
      supportsSteer: true,
      supportsCompact: true,
      models: [
        {
          id: 'anthropic/claude-sonnet-4-5',
          displayName: 'Claude Sonnet 4.5 (Pi RPC)',
          description: 'anthropic',
          isDefault: true,
          supportsImages: true,
          thinkingLevels: ['low', 'medium', 'high', 'xhigh'],
          contextWindow: 200_000,
        },
        {
          id: 'openai/gpt-5.3',
          displayName: 'GPT-5.3 (Pi RPC)',
          description: 'openai',
          isDefault: false,
          supportsImages: true,
          thinkingLevels: ['medium', 'high'],
          contextWindow: 256_000,
        },
      ],
      statusDetail: null,
    },
    {
      id: 'antigravity',
      displayName: 'Google Antigravity',
      kind: 'acp',
      available: true,
      executablePath: '/usr/local/bin/agy',
      permissionLevel: 'auto_edit',
      supportsImages: true,
      supportsThinkingLevel: true,
      supportsSteer: true,
      supportsCompact: false,
      models: [
        {
          id: 'gemini-2.5-pro-high',
          displayName: 'Gemini 2.5 Pro · High (ACP)',
          description: 'Google Antigravity ACP model',
          isDefault: true,
          supportsImages: true,
          thinkingLevels: ['low', 'medium', 'high'],
          contextWindow: 1_000_000,
        },
      ],
      statusDetail: 'Signed in · agy acp ready',
    },
  ];

  permissions: Record<string, string> = {
    pi: 'readOnly',
    antigravity: 'auto_edit',
    codex: 'defaultPermission',
    claude: 'requireApproval',
    subagent: 'safeManaged',
  };

  mcpRunning = true;
  codemapPaused = false;
  sessions = new Map<string, DaemonAgentSessionDetail>();
  treeEntries = [
    { relativePath: 'README.md', name: 'README.md', isDirectory: false, sizeBytes: 400, estimatedTokens: 100 },
    { relativePath: 'src/index.ts', name: 'index.ts', isDirectory: false, sizeBytes: 800, estimatedTokens: 200 },
  ];
  vcsBranch = 'main';

  async respondInteraction(interactionId: string, decision: unknown): Promise<void> {
    this.interactionResponses.push({ interactionId, decision });
  }

  async call<T>(method: string, params?: Record<string, unknown>): Promise<T> {
    this.calls.push({ method, params });

    switch (method) {
      case 'daemon.hello': {
        const hello: DaemonHelloResponse = {
          protocolVersion: 2,
          daemonBuildVersion: '0.2.0',
          pid: 4321,
          profile: 'default',
          platform: 'macos',
          activeRunCount: 0,
          capabilities: [
            'daemon.hello',
            'events.subscribe',
            'interaction_response',
            'providers.status',
            'providers.refresh',
            'permissions.get_all',
            'permissions.set_provider',
            'permissions.reset_all',
            'codemap.status',
            'codemap.pause',
            'codemap.resume',
            'codemap.retry',
            'mcp.status',
            'mcp.start',
            'mcp.stop',
            'oracle.send',
            'agent.compact_session',
            'agent.commands.list',
          ],
          providers: this.providers,
          daemonInstanceId: 'inst-v2-test',
        };
        return hello as T;
      }

      case 'providers.status':
      case 'providers.refresh':
        return { providers: this.providers } as T;

      case 'permissions.get_all':
        return { permissions: { ...this.permissions } } as T;

      case 'permissions.set_provider':
      case 'agent.set_permission_level': {
        const providerId = String(params?.providerId ?? '');
        const level = String(params?.level ?? '');
        this.permissions[providerId] = level;
        return { permissions: { ...this.permissions } } as T;
      }

      case 'permissions.reset_all':
        this.permissions = {
          pi: 'mcpOnly',
          antigravity: 'auto_edit',
          codex: 'defaultPermission',
          claude: 'requireApproval',
          subagent: 'safeManaged',
        };
        return { permissions: { ...this.permissions } } as T;

      case 'workspace.open':
        return {
          id: 'ws-v2',
          name: 'repoprompt-ce',
          rootPaths: [String(params?.path ?? '/repo')],
          selectedPaths: [],
          promptLength: 0,
        } as T;

      case 'workspace.tree':
        return { rootPath: '/repo', entries: this.treeEntries } as T;

      case 'vcs.status':
        return { isGitRepo: true, branch: this.vcsBranch, clean: true, entries: [] } as T;

      case 'vcs.worktrees.list':
        return {
          rootPath: '/repo',
          worktrees: [{ path: '/repo', head: 'abc123', branch: this.vcsBranch, label: this.vcsBranch }],
        } as T;

      case 'codemap.status':
      case 'codemap.pause':
      case 'codemap.resume':
      case 'codemap.retry':
        if (method === 'codemap.pause') this.codemapPaused = true;
        if (method === 'codemap.resume' || method === 'codemap.retry') this.codemapPaused = false;
        return {
          roots: [
            {
              rootPath: '/repo',
              state: this.codemapPaused ? 'paused' : 'ready',
              indexedFiles: 2,
              totalSupportedFiles: 2,
              paused: this.codemapPaused,
              lastError: null,
            },
          ],
        } as T;

      case 'prompt.export':
        return {
          format: 'xml',
          selectedFileCount: 0,
          totalEstimatedTokens: 0,
          renderedText: '',
        } as T;

      case 'agent.list_sessions':
        return { sessions: Array.from(this.sessions.values()).map((s) => s.summary) } as T;

      case 'agent.create_session': {
        const id = `sess-${this.sessions.size + 1}`;
        const detail: DaemonAgentSessionDetail = {
          summary: {
            id,
            title: String(params?.title ?? `Session (${String(params?.providerId ?? 'pi')})`),
            providerId: String(params?.providerId ?? 'pi'),
            workspaceId: 'ws-v2',
            status: 'idle',
            messageCount: 0,
          },
          messages: [],
        };
        this.sessions.set(id, detail);
        return detail as T;
      }

      case 'agent.get_session': {
        const id = String(params?.sessionId ?? '');
        const found = this.sessions.get(id);
        if (!found) throw new Error(`Unknown session: ${id}`);
        return found as T;
      }

      case 'agent.compact_session': {
        const id = String(params?.sessionId ?? '');
        const found = this.sessions.get(id)!;
        return found as T;
      }

      case 'agent.commands.list':
        return {
          commands: [
            { name: 'compact', description: 'Compact conversation context', source: 'builtin' },
            { name: 'pi-review', description: 'Run Pi custom review skill', source: 'pi' },
          ],
        } as T;

      case 'oracle.send':
        return {
          laneId: String(params?.laneId ?? 'oracle-1'),
          providerId: String(params?.providerId ?? 'anthropic'),
          text: 'Oracle live reply',
        } as T;

      case 'overseer.list_links':
        return { links: [] } as T;

      case 'settings.get':
        return {
          defaultExportFormat: 'xml',
          autoApproveSafeReads: true,
          backgroundDaemonMode: false,
        } as T;

      case 'credentials.status':
        return {
          credentials: [
            { id: 'anthropic', label: 'Anthropic API Key', configured: true, source: 'keyring' },
          ],
        } as T;

      case 'mcp.status':
      case 'mcp.start':
      case 'mcp.stop':
        if (method === 'mcp.start') this.mcpRunning = true;
        if (method === 'mcp.stop') this.mcpRunning = false;
        return {
          running: this.mcpRunning,
          endpoint: 'unix:///tmp/rpce-v2.sock',
          activeClientCount: 1,
          clients: [{ pid: 9001, clientName: 'pi', runId: 'run-1' }],
          toolCount: 14,
        } as T;

      default:
        throw new Error(`Unexpected RPC in FakeV2DaemonTransport: ${method}`);
    }
  }
}

describe('Daemon v2 Duplex Streaming, Coalescing, Interactions, Rehydration & Live Providers', () => {
  let transport: FakeV2DaemonTransport;
  let client: DaemonClient;

  beforeEach(() => {
    vi.useFakeTimers();
    daemonDeltaCoalescer.discardAll();
    transport = new FakeV2DaemonTransport();
    client = new DaemonClient(transport);

    useAgentPaneStore.setState({
      toolItemsBySession: {},
      pendingInteractionsBySession: {},
      resolvedInteractions: {},
      streamingBySession: {},
      oracleStreamingByLane: {},
      daemonSlashCommands: [],
    });

    useWorkbenchStore.setState({
      client,
      connected: false,
      hello: null,
      workspace: null,
      tree: [],
      vcsStatus: null,
      agentSessions: [],
      activeAgentSession: null,
      sessionMeta: {},
      error: null,
    });
  });

  afterEach(() => {
    daemonDeltaCoalescer.discardAll();
    vi.useRealTimers();
  });

  it('coalesces rapid agent.delta and oracle.delta frames over 16ms and commits without duplicate turns', async () => {
    await useWorkbenchStore.getState().connect();
    await useWorkbenchStore.getState().createAgentSession('pi', 'Pi Streaming Test');
    const sessionId = useWorkbenchStore.getState().activeAgentSession!.summary.id;

    let storeUpdateCount = 0;
    const unsubscribe = useAgentPaneStore.subscribe(() => {
      storeUpdateCount += 1;
    });

    const baseFrame = (seq: number, topic: string, sid: string, payload: unknown): DaemonEventFrame => ({
      seq,
      topic,
      sessionId: sid,
      workspaceId: 'ws-v2',
      timestampISO8601: '2026-12-07T21:40:00Z',
      payload,
    });

    // Emit 4 rapid agent.delta chunks + 2 oracle.delta chunks within the same frame window
    await handleDaemonEventFrame(baseFrame(1, 'agent.delta', sessionId, { role: 'assistant', reasoning: 'Thinking ' }));
    await handleDaemonEventFrame(baseFrame(2, 'agent.delta', sessionId, { role: 'assistant', reasoning: 'step 1.' }));
    await handleDaemonEventFrame(baseFrame(3, 'agent.delta', sessionId, { role: 'assistant', text: 'Hello ' }));
    await handleDaemonEventFrame(baseFrame(4, 'agent.delta', sessionId, { role: 'assistant', text: 'from Pi!' }));
    await handleDaemonEventFrame(baseFrame(5, 'oracle.delta', 'oracle-lane-1', { role: 'assistant', text: 'Plan: ' }));
    await handleDaemonEventFrame(baseFrame(6, 'oracle.delta', 'oracle-lane-1', { role: 'assistant', text: 'Step 1' }));

    // Before 16ms tick, nothing flushed to Zustand yet
    expect(storeUpdateCount).toBe(0);
    expect(useAgentPaneStore.getState().streamingBySession[sessionId]).toBeUndefined();

    // Advance 16ms -> single coalesced flush for agent + single coalesced flush for oracle
    vi.advanceTimersByTime(16);
    unsubscribe();

    expect(storeUpdateCount).toBe(2);
    expect(useAgentPaneStore.getState().streamingBySession[sessionId]?.text).toBe('Hello from Pi!');
    expect(useAgentPaneStore.getState().streamingBySession[sessionId]?.thinkingText).toBe('Thinking step 1.');
    expect(useAgentPaneStore.getState().oracleStreamingByLane['oracle-lane-1']).toBe('Plan: Step 1');

    // Enqueue one more un-flushed delta, then receive terminal agent.state -> must clear buffer & overlay with zero duplicate turns
    await handleDaemonEventFrame(baseFrame(7, 'agent.delta', sessionId, { role: 'assistant', text: ' stale' }));

    const committedDetail: DaemonAgentSessionDetail = {
      summary: {
        id: sessionId,
        title: 'Pi Streaming Test',
        providerId: 'pi',
        workspaceId: 'ws-v2',
        status: 'completed',
        messageCount: 2,
      },
      messages: [
        { id: 'm-user-1', role: 'user', text: 'Say hello', timestampISO8601: '2026-12-07T21:39:59Z' },
        { id: 'm-asst-1', role: 'assistant', text: 'Hello from Pi!', timestampISO8601: '2026-12-07T21:40:01Z' },
      ],
    };
    transport.sessions.set(sessionId, committedDetail);

    await handleDaemonEventFrame(baseFrame(8, 'agent.state', sessionId, committedDetail));

    // Advancing timers must NOT resurrect the discarded streaming overlay
    vi.advanceTimersByTime(32);

    expect(useAgentPaneStore.getState().streamingBySession[sessionId]).toBeNull();
    expect(useWorkbenchStore.getState().activeAgentSession?.summary.status).toBe('completed');
    expect(useWorkbenchStore.getState().activeAgentSession?.messages).toHaveLength(2);
    expect(transport.calls.some((c) => c.method === 'agent.get_session' && c.params?.sessionId === sessionId)).toBe(true);
  });

  it('tracks live agent.tool call -> result transitions and clears streaming overlay on terminal agent.state', async () => {
    await useWorkbenchStore.getState().connect();
    await useWorkbenchStore.getState().createAgentSession('antigravity', 'Antigravity Tools');
    const sessionId = useWorkbenchStore.getState().activeAgentSession!.summary.id;

    await handleDaemonEventFrame({
      seq: 10,
      topic: 'agent.tool',
      sessionId,
      workspaceId: 'ws-v2',
      timestampISO8601: '2026-12-07T21:41:00.000Z',
      payload: {
        phase: 'call',
        toolName: 'bash',
        toolArgs: JSON.stringify({ command: 'swift test --filter DaemonTests' }),
      },
    });

    let tools = useAgentPaneStore.getState().toolItemsBySession[sessionId];
    expect(tools).toHaveLength(1);
    expect(tools[0].status).toBe('running');
    expect(tools[0].command).toBe('swift test --filter DaemonTests');

    await handleDaemonEventFrame({
      seq: 11,
      topic: 'agent.tool',
      sessionId,
      workspaceId: 'ws-v2',
      timestampISO8601: '2026-12-07T21:41:01.500Z',
      payload: {
        phase: 'result',
        toolName: 'bash',
        toolOutput: 'Executed 12 tests, with 0 failures',
        isError: false,
      },
    });

    tools = useAgentPaneStore.getState().toolItemsBySession[sessionId];
    expect(tools).toHaveLength(1);
    expect(tools[0].status).toBe('completed');
    expect(tools[0].stdout).toContain('0 failures');
    expect(tools[0].durationMs).toBe(1500);

    // Put a streaming overlay in place, then verify stopped agent.state clears it
    useAgentPaneStore.getState().setStreamingOverlay(sessionId, { text: 'partial...' });
    const stoppedDetail: DaemonAgentSessionDetail = {
      summary: {
        id: sessionId,
        title: 'Antigravity Tools',
        providerId: 'antigravity',
        workspaceId: 'ws-v2',
        status: 'stopped',
        messageCount: 1,
      },
      messages: [{ id: 'm1', role: 'user', text: 'Run tests', timestampISO8601: '2026-12-07T21:40:59Z' }],
    };
    transport.sessions.set(sessionId, stoppedDetail);

    await handleDaemonEventFrame({
      seq: 12,
      topic: 'agent.state',
      sessionId,
      workspaceId: 'ws-v2',
      timestampISO8601: '2026-12-07T21:41:02Z',
      payload: stoppedDetail,
    });

    expect(useAgentPaneStore.getState().streamingBySession[sessionId]).toBeNull();
    expect(useWorkbenchStore.getState().activeAgentSession?.summary.status).toBe('stopped');
  });

  it('handles full interaction_request -> respondInteraction -> interaction.resolved lifecycle for Pi and Antigravity', async () => {
    await useWorkbenchStore.getState().connect();
    await useWorkbenchStore.getState().createAgentSession('pi', 'Pi Gate Session');
    const piSessionId = useWorkbenchStore.getState().activeAgentSession!.summary.id;

    // 1. Pi `pi_extension_ui` .confirm approval card
    const piFrame: DaemonInteractionRequestFrame = {
      interactionId: 'pi-req-1',
      seq: 20,
      kind: 'pi_extension_ui',
      sessionId: piSessionId,
      timeoutSeconds: 60,
      payload: {
        requestId: 'pi-req-1',
        method: 'bash',
        title: 'Run shell command',
        reason: 'PiApprovalGate requires confirmation',
        command: 'rm -rf dist && npm run build',
      },
    };
    handleDaemonInteractionFrame(piFrame);

    const piPending = useAgentPaneStore.getState().pendingInteractionsBySession[piSessionId];
    expect(piPending).toHaveLength(1);
    expect(piPending[0].kind).toBe('tool_approval');
    if (piPending[0].kind === 'tool_approval') {
      expect(piPending[0].source).toBe('pi_approval_gate');
      expect(piPending[0].command).toBe('rm -rf dist && npm run build');
    }
    expect(useWorkbenchStore.getState().sessionMeta[piSessionId]?.awaitingApproval).toBe(true);

    // User clicks Allow Once
    await useWorkbenchStore
      .getState()
      .respondToAgentInteraction(piSessionId, piPending[0], { approved: true, action: 'allow_once' });

    expect(transport.interactionResponses).toHaveLength(1);
    expect(transport.interactionResponses[0]).toEqual({
      interactionId: 'pi-req-1',
      decision: {
        approved: true,
        confirmed: true,
        decision: 'allow_once',
        scope: 'one_time',
      },
    });
    expect(useAgentPaneStore.getState().pendingInteractionsBySession[piSessionId]).toHaveLength(0);
    expect(useWorkbenchStore.getState().sessionMeta[piSessionId]?.awaitingApproval).toBe(false);

    // 2. Google Antigravity `tool_approval` with strict `.oneTime` scope -> resolved from another window via `interaction.resolved`
    const agyFrame: DaemonInteractionRequestFrame = {
      interactionId: 'agy-req-2',
      seq: 21,
      kind: 'tool_approval',
      sessionId: piSessionId,
      timeoutSeconds: 45,
      payload: {
        requestId: 'agy-req-2',
        providerId: 'antigravity',
        method: 'run_terminal_command',
        title: 'Execute build command',
        command: 'cargo test',
        scope: 'one_time',
      },
    };
    handleDaemonInteractionFrame(agyFrame);

    const agyPending = useAgentPaneStore.getState().pendingInteractionsBySession[piSessionId];
    expect(agyPending).toHaveLength(1);
    expect(agyPending[0].kind).toBe('permissions_approval');
    if (agyPending[0].kind === 'permissions_approval') {
      expect(agyPending[0].providerId).toBe('antigravity');
      expect(agyPending[0].scope).toBe('oneTime');
    }
    expect(useWorkbenchStore.getState().sessionMeta[piSessionId]?.awaitingApproval).toBe(true);

    // Cross-window resolution arrives via `interaction.resolved` event
    await handleDaemonEventFrame({
      seq: 22,
      topic: 'interaction.resolved',
      sessionId: piSessionId,
      timestampISO8601: '2026-12-07T21:42:00Z',
      payload: {
        interactionId: 'agy-req-2',
        status: 'resolved',
        decision: { approved: false, decision: 'reject_once' },
      },
    });

    expect(useAgentPaneStore.getState().pendingInteractionsBySession[piSessionId]).toHaveLength(0);
    expect(useWorkbenchStore.getState().sessionMeta[piSessionId]?.awaitingApproval).toBe(false);
  });

  it('performs atomic rehydration on snapshot_required without duplicating transcript messages', async () => {
    await useWorkbenchStore.getState().connect();
    await useWorkbenchStore.getState().openWorkspace('/repo');
    await useWorkbenchStore.getState().createAgentSession('pi', 'Resync Session');
    const sessionId = useWorkbenchStore.getState().activeAgentSession!.summary.id;

    // Seed an active streaming overlay & older transcript
    useAgentPaneStore.getState().setStreamingOverlay(sessionId, { text: 'stale partial chunk' });

    // Mutate daemon authoritative state behind the scenes (simulating missed events during slow consumer overflow)
    transport.vcsBranch = 'feat/v2-duplex';
    transport.treeEntries = [
      ...transport.treeEntries,
      { relativePath: 'src/stream.ts', name: 'stream.ts', isDirectory: false, sizeBytes: 1200, estimatedTokens: 300 },
    ];
    transport.permissions.pi = 'fullAccess';
    transport.mcpRunning = false;
    transport.sessions.set(sessionId, {
      summary: {
        id: sessionId,
        title: 'Resync Session',
        providerId: 'pi',
        workspaceId: 'ws-v2',
        status: 'completed',
        messageCount: 2,
      },
      messages: [
        { id: 'u1', role: 'user', text: 'Ping', timestampISO8601: '2026-12-07T21:43:00Z' },
        { id: 'a1', role: 'assistant', text: 'Pong', timestampISO8601: '2026-12-07T21:43:01Z' },
      ],
    });

    await handleDaemonEventFrame({
      seq: 99,
      topic: 'snapshot_required',
      timestampISO8601: '2026-12-07T21:43:02Z',
      payload: { reason: 'slow_consumer', currentSeq: 99, droppedCount: 42 },
    });

    const state = useWorkbenchStore.getState();
    expect(useAgentPaneStore.getState().streamingBySession[sessionId]).toBeUndefined();
    expect(state.tree).toHaveLength(3);
    expect(state.vcsStatus?.branch).toBe('feat/v2-duplex');
    expect(state.providerPermissions.pi).toBe('fullAccess');
    expect(state.mcpState.running).toBe(false);
    expect(state.activeAgentSession?.messages).toHaveLength(2);
    expect(state.activeAgentSession?.messages.map((m) => m.id)).toEqual(['u1', 'a1']);

    // Receiving a second snapshot_required must remain idempotent with zero message duplication
    await handleDaemonEventFrame({
      seq: 100,
      topic: 'snapshot_required',
      timestampISO8601: '2026-12-07T21:43:03Z',
      payload: { reason: 'daemon_restarted', currentSeq: 100 },
    });
    expect(useWorkbenchStore.getState().activeAgentSession?.messages).toHaveLength(2);
  });

  it('hydrates live hello.providers metadata for Pi Agent and Google Antigravity and wires real v2 RPCs', async () => {
    await useWorkbenchStore.getState().connect();
    await useWorkbenchStore.getState().openWorkspace('/repo');

    const state = useWorkbenchStore.getState();
    const providers = state.getMergedProviders();

    const pi = providers.find((p) => p.id === 'pi');
    expect(pi).toBeDefined();
    expect(pi?.available).toBe(true);
    expect(pi?.executablePath).toBe('/opt/homebrew/bin/pi');
    expect(pi?.permissionLevel).toBe('readOnly');
    expect(pi?.statusDetail).toContain('/opt/homebrew/bin/pi');
    expect(pi?.supportsThinkingLevel).toBe(true);
    expect(pi?.supportsSteer).toBe(true);
    expect(pi?.supportsCompact).toBe(true);
    expect(pi?.models.map((m) => m.id)).toEqual(['anthropic/claude-sonnet-4-5', 'openai/gpt-5.3']);
    expect(state.providerPermissions.pi).toBe('readOnly');

    const agy = providers.find((p) => p.id === 'antigravity');
    expect(agy).toBeDefined();
    expect(agy?.available).toBe(true);
    expect(agy?.executablePath).toBe('/usr/local/bin/agy');
    expect(agy?.permissionLevel).toBe('autoEdit'); // normalized from daemon `auto_edit`
    expect(agy?.statusDetail).toBe('Signed in · agy acp ready');
    expect(agy?.models[0]?.id).toBe('gemini-2.5-pro-high');
    expect(state.providerPermissions.antigravity).toBe('autoEdit');

    // Setting Antigravity permission to 'autoEdit' wires 'auto_edit' to daemon permissions.set_provider
    state.setProviderPermission('antigravity', 'yolo');
    await Promise.resolve();
    expect(
      transport.calls.some(
        (c) =>
          c.method === 'permissions.set_provider' &&
          c.params?.providerId === 'antigravity' &&
          c.params?.level === 'yolo',
      ),
    ).toBe(true);

    // Reset all permissions calls permissions.reset_all
    state.resetAllPermissions();
    await Promise.resolve();
    expect(transport.calls.some((c) => c.method === 'permissions.reset_all')).toBe(true);

    // MCP toggle calls mcp.stop / mcp.start
    state.setMcpRunning(false);
    await Promise.resolve();
    expect(transport.calls.some((c) => c.method === 'mcp.stop')).toBe(true);
    state.setMcpRunning(true);
    await Promise.resolve();
    expect(transport.calls.some((c) => c.method === 'mcp.start')).toBe(true);

    // CodeMap pause/resume/retry call codemap.* RPCs
    state.toggleCodeMapPause();
    await Promise.resolve();
    expect(transport.calls.some((c) => c.method === 'codemap.pause')).toBe(true);
    state.toggleCodeMapPause();
    await Promise.resolve();
    expect(transport.calls.some((c) => c.method === 'codemap.resume')).toBe(true);
    state.retryCodeMapIndex();
    await Promise.resolve();
    expect(transport.calls.some((c) => c.method === 'codemap.retry')).toBe(true);

    // Oracle send + agent.commands.list + agent.compact_session + providers.refresh
    const oracleReply = await client.oracleSend({
      providerId: 'anthropic',
      model: 'claude-opus-4-6',
      prompt: 'Audit IPC v2',
      laneId: 'lane-1',
    });
    expect(oracleReply.text).toBe('Oracle live reply');

    const cmds = await client.agentCommandsList({ sessionId: 'sess-1', providerId: 'pi' });
    expect(cmds.commands.some((c) => c.name === 'pi-review')).toBe(true);

    await useWorkbenchStore.getState().refreshProviders();
    expect(transport.calls.some((c) => c.method === 'providers.refresh')).toBe(true);
  });
});
