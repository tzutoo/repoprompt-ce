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
      clientVersion: 1,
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
});
