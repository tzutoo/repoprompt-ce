import { describe, expect, it } from 'vitest';
import {
  DaemonClient,
  DaemonHelloResponse,
  DaemonTransport,
  evaluateUpgradeDecision,
} from '../protocol/daemonClient';
import { extractMermaidBlocks } from '../components/MermaidPreview';
import { useWorkbenchStore } from '../store/workbenchStore';

class FakeDaemonTransport implements DaemonTransport {
  private selected: string[] = [];
  private prompt = '';
  private sessions = new Map<string, { summary: { id: string; title: string; providerId: string; workspaceId: string | null; status: string; messageCount: number }; messages: { id: string; role: string; text: string; timestampISO8601: string }[] }>();
  private links: { id: string; overseerSessionId: string; targetSessionId: string; active: boolean }[] = [];
  private settings = { defaultExportFormat: 'xml', autoApproveSafeReads: true, backgroundDaemonMode: false };
  private creds: Record<string, boolean> = { openai: false, anthropic: false };
  private seq = 0;

  async call<T>(method: string, params?: Record<string, unknown>): Promise<T> {
    switch (method) {
      case 'daemon.hello':
        return {
          protocolVersion: 1,
          daemonBuildVersion: '0.1.0',
          pid: 1234,
          profile: 'default',
          platform: 'linux',
          activeRunCount: 0,
          capabilities: ['daemon.hello', 'workspace.open', 'workspace.tree', 'prompt.export'],
          providers: [{ id: 'codex', displayName: 'Codex', kind: 'cli', available: true }],
        } as T;
      case 'workspace.open':
        return {
          id: 'ws-1',
          name: 'demo',
          rootPaths: [String(params?.path ?? '/repo')],
          selectedPaths: this.selected,
          promptLength: this.prompt.length,
        } as T;
      case 'workspace.tree':
        return {
          rootPath: '/repo',
          entries: [
            { relativePath: 'README.md', name: 'README.md', isDirectory: false, sizeBytes: 400, estimatedTokens: 100 },
            { relativePath: 'src/app.ts', name: 'app.ts', isDirectory: false, sizeBytes: 200, estimatedTokens: 50 },
          ],
        } as T;
      case 'vcs.status':
        return { isGitRepo: true, branch: 'main', clean: true, entries: [] } as T;
      case 'workspace.search':
        return {
          matches: [{ relativePath: 'src/app.ts', lineNumber: 3, preview: 'export const x = 1;' }],
        } as T;
      case 'workspace.read_file':
        return { path: `/repo/${String(params?.path)}`, content: 'export const x = 1;\n' } as T;
      case 'selection.set':
        this.selected = (params?.paths as string[]) ?? [];
        return { paths: this.selected } as T;
      case 'prompt.set':
        this.prompt = String(params?.text ?? '');
        return { text: this.prompt } as T;
      case 'prompt.export':
        return {
          format: String(params?.format ?? 'xml'),
          selectedFileCount: this.selected.length,
          totalEstimatedTokens: 120,
          renderedText: `<user_instructions>${this.prompt}</user_instructions>`,
        } as T;
      case 'agent.list_sessions':
        return { sessions: Array.from(this.sessions.values()).map((s) => s.summary) } as T;
      case 'agent.create_session': {
        this.seq += 1;
        const id = `sess-${this.seq}`;
        const detail = {
          summary: {
            id,
            title: String(params?.title ?? `Session ${this.seq}`),
            providerId: String(params?.providerId ?? 'codex'),
            workspaceId: 'ws-1',
            status: 'idle',
            messageCount: 0,
          },
          messages: [],
        };
        this.sessions.set(id, detail);
        return detail as T;
      }
      case 'agent.get_session':
        return this.sessions.get(String(params?.sessionId)) as T;
      case 'agent.send_message': {
        const s = this.sessions.get(String(params?.sessionId))!;
        s.messages.push(
          { id: 'u1', role: 'user', text: String(params?.text), timestampISO8601: '2026-12-05T00:00:00Z' },
          { id: 'a1', role: 'assistant', text: 'ack', timestampISO8601: '2026-12-05T00:00:01Z' },
        );
        s.summary.messageCount = s.messages.length;
        s.summary.status = 'completed';
        return s as T;
      }
      case 'agent.stop_session': {
        const s = this.sessions.get(String(params?.sessionId))!;
        s.summary.status = 'stopped';
        return s as T;
      }
      case 'overseer.list_links':
        return { links: this.links } as T;
      case 'overseer.create_link': {
        const link = {
          id: `link-${this.links.length + 1}`,
          overseerSessionId: String(params?.overseerSessionId),
          targetSessionId: String(params?.targetSessionId),
          active: true,
        };
        this.links.push(link);
        return link as T;
      }
      case 'overseer.revoke_link': {
        const target = this.links.find((l) => l.id === String(params?.linkId))!;
        target.active = false;
        return target as T;
      }
      case 'settings.get':
        return this.settings as T;
      case 'settings.update':
        this.settings = { ...this.settings, ...(params as typeof this.settings) };
        return this.settings as T;
      case 'credentials.status':
      case 'credentials.set':
      case 'credentials.delete': {
        if (method === 'credentials.set') this.creds[String(params?.id)] = true;
        if (method === 'credentials.delete') this.creds[String(params?.id)] = false;
        return {
          credentials: Object.entries(this.creds).map(([id, configured]) => ({
            id,
            label: id,
            configured,
            source: configured ? 'session' : 'none',
          })),
        } as T;
      }
      default:
        throw new Error(`Unexpected RPC: ${method}`);
    }
  }
}

describe('RepoPromptDesktop Context Workbench', () => {
  it('evaluates daemon upgrade policy identically to Swift and Rust', () => {
    const base: DaemonHelloResponse = {
      protocolVersion: 1,
      daemonBuildVersion: '0.1.0',
      pid: 42,
      profile: 'default',
      platform: 'windows',
      activeRunCount: 0,
      capabilities: [],
      providers: [],
    };
    expect(evaluateUpgradeDecision(base, '0.1.0')).toEqual({ kind: 'compatibleReuse' });
    expect(evaluateUpgradeDecision({ ...base, daemonBuildVersion: '0.0.9' }, '0.1.0')).toEqual({
      kind: 'restartForUpgrade',
    });
    expect(
      evaluateUpgradeDecision({ ...base, daemonBuildVersion: '0.0.9', activeRunCount: 2 }, '0.1.0'),
    ).toEqual({ kind: 'deferUpgradeActiveRuns', activeRunCount: 2 });
    expect(evaluateUpgradeDecision({ ...base, protocolVersion: 99 }, '0.1.0')).toEqual({
      kind: 'incompatibleProtocol',
      clientVersion: 2,
      daemonVersion: 99,
    });
  });

  it('extracts fenced mermaid blocks from markdown documents', () => {
    const md = '# Arch\n\n```mermaid\nflowchart LR\n  A --> B\n```\n\nText\n```mermaid\ngraph TD\n  X --> Y\n```';
    expect(extractMermaidBlocks(md)).toEqual(['flowchart LR\n  A --> B', 'graph TD\n  X --> Y']);
  });

  it('hydrates workspace, selection, search, token budget, and export via DaemonClient', async () => {
    const client = new DaemonClient(new FakeDaemonTransport());
    const store = useWorkbenchStore.getState();
    store.setClient(client);

    await useWorkbenchStore.getState().connect();
    expect(useWorkbenchStore.getState().connected).toBe(true);
    expect(useWorkbenchStore.getState().hello?.platform).toBe('linux');

    await useWorkbenchStore.getState().openWorkspace('/repo');
    expect(useWorkbenchStore.getState().tree).toHaveLength(2);
    expect(useWorkbenchStore.getState().vcsStatus?.branch).toBe('main');

    await useWorkbenchStore.getState().toggleSelectFile('src/app.ts');
    expect(useWorkbenchStore.getState().selectedPaths).toEqual(['src/app.ts']);
    expect(useWorkbenchStore.getState().selectedEstimatedTokens()).toBe(50);

    await useWorkbenchStore.getState().updatePrompt('Explain app.ts');
    expect(useWorkbenchStore.getState().lastExport?.renderedText).toContain('Explain app.ts');

    await useWorkbenchStore.getState().runSearch('export');
    expect(useWorkbenchStore.getState().searchMatches).toHaveLength(1);

    await useWorkbenchStore.getState().openFile('src/app.ts');
    expect(useWorkbenchStore.getState().activeFileContent).toContain('export const x = 1;');
  });

  it('manages Agent Mode sessions, Overseer links, Settings, and Credentials via DaemonClient', async () => {
    const client = new DaemonClient(new FakeDaemonTransport());
    useWorkbenchStore.getState().setClient(client);
    await useWorkbenchStore.getState().connect();

    await useWorkbenchStore.getState().createAgentSession('codex', 'Lead');
    const s1 = useWorkbenchStore.getState().activeAgentSession!.summary.id;
    await useWorkbenchStore.getState().sendAgentMessage('Inspect repository');
    expect(useWorkbenchStore.getState().activeAgentSession?.messages).toHaveLength(2);

    await useWorkbenchStore.getState().createAgentSession('claude', 'Worker');
    const s2 = useWorkbenchStore.getState().activeAgentSession!.summary.id;

    await useWorkbenchStore.getState().createOverseerLink(s1, s2);
    expect(useWorkbenchStore.getState().overseerLinks).toHaveLength(1);
    const linkId = useWorkbenchStore.getState().overseerLinks[0].id;
    await useWorkbenchStore.getState().revokeOverseerLink(linkId);
    expect(useWorkbenchStore.getState().overseerLinks[0].active).toBe(false);

    await useWorkbenchStore.getState().updateSettings({ defaultExportFormat: 'markdown', backgroundDaemonMode: true });
    expect(useWorkbenchStore.getState().settings.defaultExportFormat).toBe('markdown');
    expect(useWorkbenchStore.getState().settings.backgroundDaemonMode).toBe(true);

    await useWorkbenchStore.getState().setCredential('openai', 'ephemeral-test-value');
    expect(useWorkbenchStore.getState().credentials.find((c) => c.id === 'openai')?.configured).toBe(true);
    await useWorkbenchStore.getState().deleteCredential('openai');
    expect(useWorkbenchStore.getState().credentials.find((c) => c.id === 'openai')?.configured).toBe(false);
  });
});
