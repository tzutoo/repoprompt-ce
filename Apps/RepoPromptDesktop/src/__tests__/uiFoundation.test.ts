import { describe, expect, it } from 'vitest';
import {
  CANONICAL_AGENT_PROVIDERS,
  PROVIDER_DEFAULT_PERMISSIONS,
  useWorkbenchStore,
} from '../store/workbenchStore';
import {
  computeContextDrawerBounds,
  computeSidebarBounds,
} from '../theme/layoutSizing';
import {
  formatShortcut,
  matchDigitShortcut,
  matchesShortcut,
} from '../theme/shortcuts';
import {
  WORKSPACE_COLORS,
  normalizeWorkspaceColorId,
  resolveWorkspaceColorHex,
} from '../theme/workspaceColors';

describe('UI-1 Foundation: Design System, Sizing, Shortcuts & Store', () => {
  it('matches exact 14 WorkspaceColor swatches and light/dark hex values', () => {
    expect(WORKSPACE_COLORS).toHaveLength(14);
    expect(WORKSPACE_COLORS[0]).toEqual({
      id: 'red',
      label: 'Red',
      lightHex: '#B83A3A',
      darkHex: '#E06C6C',
    });
    expect(WORKSPACE_COLORS[13]).toEqual({
      id: 'grey',
      label: 'Gray',
      lightHex: '#70757D',
      darkHex: '#9A9FA8',
    });
    expect(normalizeWorkspaceColorId('  BLUE ')).toBe('blue');
    expect(normalizeWorkspaceColorId('unknown')).toBeNull();
    expect(resolveWorkspaceColorHex('violet', false)).toBe('#6E49B8');
    expect(resolveWorkspaceColorHex('violet', true)).toBe('#A485E4');
  });

  it('computes exact AgentSidebarSizing and AgentContextInspectorColumnSizing bounds', () => {
    // At Normal (14px) on 1360px window
    const normal = computeSidebarBounds(1360, 'normal');
    expect(normal).toEqual({ min: 300, ideal: 340, max: 425 });

    // Tight container (948px): containerWidth - 560 = 388 < 425
    const narrow = computeSidebarBounds(948, 'normal');
    expect(narrow).toEqual({ min: 300, ideal: 340, max: 388 });

    // Extra Large (18px, 1.286x) on wide window (1600px)
    const xl = computeSidebarBounds(1600, 'extraLarge');
    expect(xl.min).toBeLessThanOrEqual(390);
    expect(xl.ideal).toBeLessThanOrEqual(460);
    expect(xl.max).toBeLessThanOrEqual(560);

    // Context drawer: min 320, max = max(320, min(800, detailWidth - 360))
    expect(computeContextDrawerBounds(1020)).toEqual({
      min: 320,
      ideal: 660,
      max: 660,
    });
    expect(computeContextDrawerBounds(1400)).toEqual({
      min: 320,
      ideal: 800,
      max: 800,
    });
    expect(computeContextDrawerBounds(500)).toEqual({
      min: 320,
      ideal: 320,
      max: 320,
    });
  });

  it('matches cross-OS Mod/Alt shortcuts accurately on macOS and Linux/Windows', () => {
    // macOS Cmd+P
    expect(
      matchesShortcut(
        { key: 'p', code: 'KeyP', metaKey: true, ctrlKey: false, altKey: false, shiftKey: false },
        'toggleContextDrawer',
        true,
      ),
    ).toBe(true);

    // Linux/Windows Ctrl+P
    expect(
      matchesShortcut(
        { key: 'p', code: 'KeyP', metaKey: false, ctrlKey: true, altKey: false, shiftKey: false },
        'toggleContextDrawer',
        false,
      ),
    ).toBe(true);

    // macOS Option+Cmd+[ using physical code fallback even when key is remapped by Option
    expect(
      matchesShortcut(
        {
          key: '“',
          code: 'BracketLeft',
          metaKey: true,
          ctrlKey: false,
          altKey: true,
          shiftKey: false,
        },
        'prevRootSession',
        true,
      ),
    ).toBe(true);

    // Mod+1..9 digit shortcut
    expect(
      matchDigitShortcut(
        { key: '3', code: 'Digit3', metaKey: true, ctrlKey: false, altKey: false, shiftKey: false },
        { alt: false },
        true,
      ),
    ).toBe(2);

    expect(formatShortcut('toggleSidebar', true)).toBe('⌥⌘B');
    expect(formatShortcut('toggleSidebar', false)).toBe('Ctrl+Alt+B');
  });

  it('exposes Pi Agent and Google Antigravity with fail-closed permission defaults and sidebar state actions', () => {
    expect(PROVIDER_DEFAULT_PERMISSIONS.pi).toBe('mcpOnly');
    expect(PROVIDER_DEFAULT_PERMISSIONS.antigravity).toBe('autoEdit');
    expect(PROVIDER_DEFAULT_PERMISSIONS.muse).toBe('onRequest');
    expect(CANONICAL_AGENT_PROVIDERS.some((p) => p.id === 'pi')).toBe(true);
    expect(CANONICAL_AGENT_PROVIDERS.some((p) => p.id === 'antigravity')).toBe(true);
    expect(CANONICAL_AGENT_PROVIDERS.some((p) => p.id === 'muse')).toBe(true);

    const store = useWorkbenchStore.getState();
    store.setSidebarOpen(true);
    store.toggleSidebar();
    expect(useWorkbenchStore.getState().sidebarOpen).toBe(false);

    store.setContextDrawerOpen(false);
    store.toggleContextDrawer();
    expect(useWorkbenchStore.getState().contextDrawerOpen).toBe(true);
    store.setContextDrawerTab('prompt');
    expect(useWorkbenchStore.getState().contextDrawerTab).toBe('prompt');

    store.pinSession('sess-x', true);
    expect(useWorkbenchStore.getState().pinnedSessionIds).toContain('sess-x');
    store.stashSession('sess-x');
    expect(useWorkbenchStore.getState().stashedSessionIds).toContain('sess-x');
    expect(useWorkbenchStore.getState().pinnedSessionIds).not.toContain('sess-x');

    const groupId = store.createGroup('Sprint 1', ['sess-a']);
    expect(useWorkbenchStore.getState().sessionGroups.find((g) => g.id === groupId)?.sessionIds).toEqual([
      'sess-a',
    ]);
    store.renameSession('sess-a', 'Refactored Auth');
    expect(useWorkbenchStore.getState().customSessionTitles['sess-a']).toBe('Refactored Auth');

    store.setProviderPermission('pi', 'readOnly');
    expect(useWorkbenchStore.getState().providerPermissions.pi).toBe('readOnly');
    store.resetAllPermissions();
    expect(useWorkbenchStore.getState().providerPermissions.pi).toBe('mcpOnly');
    expect(useWorkbenchStore.getState().providerPermissions.antigravity).toBe('autoEdit');
  });
});
