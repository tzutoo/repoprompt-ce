import { describe, expect, it } from 'vitest';
import type { DaemonTreeEntry } from '../protocol/daemonClient';
import {
  ASSISTANT_COLLAPSE_LINE_THRESHOLD,
  PI_MAX_IMAGES,
  PI_MAX_TOTAL_IMAGE_BYTES,
  type AgentToolCallItem,
  type ComposerAttachment,
  type TranscriptTimelineNode,
  compressConsecutiveNavigationTools,
  countTextLines,
  detectAtTrigger,
  detectAutoEditPermissionConflict,
  detectSlashTrigger,
  filterSlashCommands,
  fuzzyMatchFiles,
  getSlashCommandsForProvider,
  isSafeLinkHref,
  normalizeToolName,
  parseInlineMarkdown,
  parseMarkdownBlocks,
  parseUnifiedDiff,
  resolveSpecializedToolKind,
  resolveToolFamily,
  resolveToolFamilyAccentVar,
  shouldAutoCollapseAssistantReply,
  slicePreviewLines,
  validateAttachmentsForProvider,
} from '../components/agent/agentModels';

describe('UI-2 Agent Pane Pure Helpers (Markdown, Collapse, Autocomplete, Pi Guard, Tools)', () => {
  it('parses GFM markdown blocks including fenced code, mermaid diagrams, tables, and task lists', () => {
    const md = [
      '# Architecture Overview',
      '',
      'Intro paragraph with **bold**, *italic*, ~~strike~~, `inlineCode`, [safe](https://example.com), [unsafe](javascript:alert(1)), and @src/App.tsx today',
      '',
      '```ts',
      'export const answer = 42;',
      '```',
      '',
      '```mermaid',
      'flowchart LR',
      '  A[UI] --> B[Daemon]',
      '```',
      '',
      '| Provider | Mode |',
      '| :--- | :--- |',
      '| Pi | RPC |',
      '| Antigravity | ACP |',
      '',
      '- [x] Completed step',
      '- [ ] Remaining step',
    ].join('\n');

    const blocks = parseMarkdownBlocks(md);
    expect(blocks.map((b) => b.type)).toEqual([
      'heading',
      'paragraph',
      'code',
      'code',
      'table',
      'list',
    ]);

    const tsBlock = blocks[2];
    expect(tsBlock.type === 'code' && tsBlock.language).toBe('ts');
    expect(tsBlock.type === 'code' && tsBlock.isMermaid).toBe(false);

    const mermaidBlock = blocks[3];
    expect(mermaidBlock.type === 'code' && mermaidBlock.language).toBe('mermaid');
    expect(mermaidBlock.type === 'code' && mermaidBlock.isMermaid).toBe(true);

    const tableBlock = blocks[4];
    expect(tableBlock.type === 'table' && tableBlock.headers).toEqual(['Provider', 'Mode']);
    expect(tableBlock.type === 'table' && tableBlock.rows).toHaveLength(2);

    const listBlock = blocks[5];
    expect(listBlock.type === 'list' && listBlock.items).toEqual([
      { checked: true, text: 'Completed step' },
      { checked: false, text: 'Remaining step' },
    ]);

    const para = blocks[1];
    expect(para.type).toBe('paragraph');
    const inline = parseInlineMarkdown(para.type === 'paragraph' ? para.text : '');
    expect(inline.some((t) => t.type === 'bold' && t.value === 'bold')).toBe(true);
    expect(inline.some((t) => t.type === 'italic' && t.value === 'italic')).toBe(true);
    expect(inline.some((t) => t.type === 'strike' && t.value === 'strike')).toBe(true);
    expect(inline.some((t) => t.type === 'code' && t.value === 'inlineCode')).toBe(true);
    expect(inline.some((t) => t.type === 'link' && t.href === 'https://example.com')).toBe(true);
    expect(inline.some((t) => t.type === 'link' && t.href.startsWith('javascript:'))).toBe(false);
    expect(inline.some((t) => t.type === 'fileTag' && t.path === 'src/App.tsx')).toBe(true);
    expect(isSafeLinkHref('javascript:void(0)')).toBe(false);
    expect(isSafeLinkHref('https://repoprompt.dev')).toBe(true);
  });

  it('auto-collapses older assistant replies over 10 lines while keeping latest expanded', () => {
    const tenLines = Array.from({ length: ASSISTANT_COLLAPSE_LINE_THRESHOLD }, (_, i) => `L${i + 1}`).join('\n');
    const fourteenLines = Array.from({ length: 14 }, (_, i) => `Line ${i + 1}`).join('\n');

    expect(countTextLines(tenLines)).toBe(10);
    expect(countTextLines(fourteenLines)).toBe(14);
    expect(shouldAutoCollapseAssistantReply(tenLines, false)).toBe(false);
    expect(shouldAutoCollapseAssistantReply(fourteenLines, false)).toBe(true);
    expect(shouldAutoCollapseAssistantReply(fourteenLines, true)).toBe(false);

    const sliced = slicePreviewLines(fourteenLines);
    expect(countTextLines(sliced.preview)).toBe(10);
    expect(sliced.hiddenLineCount).toBe(4);
  });

  it('detects @ file triggers and ranks fuzzy file matches accurately', () => {
    const tree: DaemonTreeEntry[] = [
      { relativePath: 'src', name: 'src', isDirectory: true, sizeBytes: 0, estimatedTokens: 0 },
      { relativePath: 'src/App.tsx', name: 'App.tsx', isDirectory: false, sizeBytes: 1200, estimatedTokens: 300 },
      { relativePath: 'src/components/modals/SettingsModal.tsx', name: 'SettingsModal.tsx', isDirectory: false, sizeBytes: 4200, estimatedTokens: 1050 },
      { relativePath: 'src/components/agent/OracleChatPopover.tsx', name: 'OracleChatPopover.tsx', isDirectory: false, sizeBytes: 3100, estimatedTokens: 780 },
      { relativePath: 'src/store/workbenchStore.ts', name: 'workbenchStore.ts', isDirectory: false, sizeBytes: 5100, estimatedTokens: 1275 },
    ];

    const trigger = detectAtTrigger('Inspect @SetMod', 'Inspect @SetMod'.length);
    expect(trigger).toEqual({
      kind: 'at',
      startIndex: 8,
      endIndex: 15,
      query: 'SetMod',
    });

    const matches = fuzzyMatchFiles(tree, 'SetMod');
    expect(matches.length).toBeGreaterThan(0);
    expect(matches[0].entry.relativePath).toBe('src/components/modals/SettingsModal.tsx');
    expect(matches.every((m) => !m.entry.isDirectory)).toBe(true);
  });

  it('detects / slash triggers, merges Pi commands for Pi provider, and filters cleanly', () => {
    expect(detectSlashTrigger('/comp', 5)).toEqual({
      kind: 'slash',
      startIndex: 0,
      endIndex: 5,
      query: 'comp',
    });
    expect(detectSlashTrigger('middle /comp', 12)).toBeNull();

    const piCommands = getSlashCommandsForProvider('pi');
    const claudeCommands = getSlashCommandsForProvider('claude');
    expect(piCommands.some((c) => c.source === 'pi' && c.command === '/pi-compact')).toBe(true);
    expect(claudeCommands.some((c) => c.source === 'pi')).toBe(false);

    const filtered = filterSlashCommands(piCommands, 'compact');
    expect(filtered.map((c) => c.command)).toEqual(['/compact', '/pi-compact']);
  });

  it('enforces Pi 8-image and 8 MiB client-side attachment limits while allowing non-image files', () => {
    const makeImage = (idx: number, sizeBytes: number): ComposerAttachment => ({
      id: `img-${idx}`,
      name: `shot-${idx}.png`,
      mimeType: 'image/png',
      sizeBytes,
      kind: 'image',
    });

    // Exceeds 8-image count limit
    const tenSmallImages = Array.from({ length: 10 }, (_, i) => makeImage(i, 50_000));
    const countRes = validateAttachmentsForProvider([], tenSmallImages, 'pi');
    expect(countRes.accepted).toHaveLength(PI_MAX_IMAGES);
    expect(countRes.rejectedCount).toBe(2);
    expect(countRes.notice).toContain('at most 8 images');

    // Exceeds 8 MiB total byte limit
    const largeImages = [
      makeImage(1, 5 * 1024 * 1024),
      makeImage(2, 4 * 1024 * 1024),
    ];
    const byteRes = validateAttachmentsForProvider([], largeImages, 'pi');
    expect(byteRes.accepted).toHaveLength(1);
    expect(byteRes.rejectedCount).toBe(1);
    expect(byteRes.notice).toContain('8 MiB total image payload');
    expect(byteRes.accepted[0].sizeBytes).toBeLessThanOrEqual(PI_MAX_TOTAL_IMAGE_BYTES);

    // Non-Pi providers are not blocked by Pi limits
    const otherRes = validateAttachmentsForProvider([], tenSmallImages, 'claude');
    expect(otherRes.accepted).toHaveLength(10);
    expect(otherRes.rejectedCount).toBe(0);
    expect(otherRes.notice).toBeNull();
  });

  it('maps tool families, BubbleColors CSS accent vars, specialized kinds, and compresses consecutive navigation tools', () => {
    expect(normalizeToolName('mcp__repoprompt__read_file')).toBe('read_file');
    expect(resolveToolFamily('mcp__repoprompt__read_file')).toBe('navigation');
    expect(resolveToolFamilyAccentVar('navigation')).toBe('var(--rp-tool-nav-accent)');
    expect(resolveToolFamily('apply_edits')).toBe('edit');
    expect(resolveToolFamilyAccentVar('edit')).toBe('var(--rp-tool-edit-accent)');
    expect(resolveToolFamily('bash')).toBe('execution');
    expect(resolveToolFamilyAccentVar('execution')).toBe('var(--rp-tool-exec-accent)');
    expect(resolveToolFamily('agent_run')).toBe('communication');
    expect(resolveToolFamilyAccentVar('communication')).toBe('var(--rp-tool-comm-accent)');
    expect(resolveToolFamily('app_settings')).toBe('config');
    expect(resolveToolFamilyAccentVar('config')).toBe('var(--rp-tool-config-accent)');

    expect(resolveSpecializedToolKind('apply_edits')).toBe('edit');
    expect(resolveSpecializedToolKind('file_search')).toBe('search');
    expect(resolveSpecializedToolKind('get_code_structure')).toBe('codemap');

    const navTool = (id: string, toolName: string): AgentToolCallItem => ({
      id,
      toolName,
      status: 'completed',
    });

    const nodes: TranscriptTimelineNode[] = [
      { kind: 'tool', tool: navTool('t1', 'read_file') },
      { kind: 'tool', tool: navTool('t2', 'file_search') },
      { kind: 'tool', tool: navTool('t3', 'read_file') },
      { kind: 'tool', tool: { id: 't4', toolName: 'apply_edits', status: 'completed' } },
      { kind: 'tool', tool: navTool('t5', 'read_file') },
    ];

    const compressed = compressConsecutiveNavigationTools(nodes);
    expect(compressed).toHaveLength(3);
    expect(compressed[0].kind).toBe('compressed_tools');
    if (compressed[0].kind === 'compressed_tools') {
      expect(compressed[0].fileReadCount).toBe(2);
      expect(compressed[0].searchCount).toBe(1);
      expect(compressed[0].summaryLabel).toBe('Explored 2 files, 1 search');
    }
    expect(compressed[1].kind).toBe('tool');
    expect(compressed[2].kind).toBe('tool');
  });

  it('parses unified diffs and detects Auto Edit permission conflicts', () => {
    const diff = [
      '--- a/foo.ts',
      '+++ b/foo.ts',
      '@@ -10,3 +10,4 @@',
      ' const a = 1;',
      '-const b = 2;',
      '+const b = 3;',
      '+const c = 4;',
    ].join('\n');
    const parsed = parseUnifiedDiff(diff);
    expect(parsed.additions).toBe(2);
    expect(parsed.deletions).toBe(1);

    const piConflict = detectAutoEditPermissionConflict(true, 'pi', 'mcpOnly');
    expect(piConflict?.severity).toBe('restricted');
    expect(piConflict?.recommendedLevel).toBe('fullAccess');

    const agyYolo = detectAutoEditPermissionConflict(true, 'antigravity', 'yolo');
    expect(agyYolo?.severity).toBe('elevated');
    expect(agyYolo?.recommendedLevel).toBe('autoEdit');
  });
});
