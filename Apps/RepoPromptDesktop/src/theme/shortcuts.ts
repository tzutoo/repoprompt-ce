import { useEffect } from 'react';

export interface ShortcutBinding {
  readonly key: string;
  /** Optional physical key code fallback (e.g. macOS Option+[ produces “) */
  readonly code?: string;
  readonly mod?: boolean;
  readonly alt?: boolean;
  readonly shift?: boolean;
  readonly ctrl?: boolean;
}

export interface ShortcutDefinition {
  readonly id: ShortcutActionId;
  readonly label: string;
  readonly bindings: readonly ShortcutBinding[];
  readonly scope: 'global' | 'session' | 'composer';
}

export type ShortcutActionId =
  | 'toggleContextDrawer'
  | 'toggleSidebar'
  | 'newSession'
  | 'closeOrStashSession'
  | 'reopenStashedSession'
  | 'navigationHudWindow'
  | 'navigationHudAll'
  | 'nextAttentionSession'
  | 'prevRootSession'
  | 'nextRootSession'
  | 'focusComposer'
  | 'stopActiveRun'
  | 'pinSession'
  | 'renameSession'
  | 'handoffSession'
  | 'copySessionId'
  | 'openSettings';

export function isMacPlatform(): boolean {
  if (typeof navigator === 'undefined') return false;
  const platform =
    (navigator as Navigator & { userAgentData?: { platform?: string } }).userAgentData?.platform ??
    navigator.platform ??
    navigator.userAgent ??
    '';
  return /mac|iphone|ipad/i.test(platform);
}

export const SHORTCUT_DEFINITIONS: Record<ShortcutActionId, ShortcutDefinition> = {
  toggleContextDrawer: {
    id: 'toggleContextDrawer',
    label: 'Toggle Context Composer Inspector',
    bindings: [{ key: 'p', code: 'KeyP', mod: true }],
    scope: 'global',
  },
  toggleSidebar: {
    id: 'toggleSidebar',
    label: 'Toggle Sessions Sidebar',
    bindings: [{ key: 'b', code: 'KeyB', mod: true, alt: true }],
    scope: 'global',
  },
  newSession: {
    id: 'newSession',
    label: 'New Agent Session',
    bindings: [
      { key: 'n', code: 'KeyN', mod: true, alt: true },
      { key: 't', code: 'KeyT', mod: true },
    ],
    scope: 'global',
  },
  closeOrStashSession: {
    id: 'closeOrStashSession',
    label: 'Close / Stash Current Session',
    bindings: [
      { key: 'w', code: 'KeyW', mod: true },
      { key: 'e', code: 'KeyE', mod: true, shift: true },
    ],
    scope: 'global',
  },
  reopenStashedSession: {
    id: 'reopenStashedSession',
    label: 'Reopen Stashed Session',
    bindings: [{ key: 't', code: 'KeyT', mod: true, shift: true }],
    scope: 'global',
  },
  navigationHudWindow: {
    id: 'navigationHudWindow',
    label: 'Navigation HUD (Current Window)',
    bindings: [{ key: 'k', code: 'KeyK', mod: true }],
    scope: 'global',
  },
  navigationHudAll: {
    id: 'navigationHudAll',
    label: 'Navigation HUD (All Workspaces)',
    bindings: [{ key: 'k', code: 'KeyK', mod: true, shift: true }],
    scope: 'global',
  },
  nextAttentionSession: {
    id: 'nextAttentionSession',
    label: 'Next Attention Session',
    bindings: [{ key: 'a', code: 'KeyA', mod: true, shift: true }],
    scope: 'global',
  },
  prevRootSession: {
    id: 'prevRootSession',
    label: 'Previous Root Session',
    bindings: [{ key: '[', code: 'BracketLeft', mod: true, alt: true }],
    scope: 'global',
  },
  nextRootSession: {
    id: 'nextRootSession',
    label: 'Next Root Session',
    bindings: [{ key: ']', code: 'BracketRight', mod: true, alt: true }],
    scope: 'global',
  },
  focusComposer: {
    id: 'focusComposer',
    label: 'Focus Agent Composer',
    bindings: [{ key: 'l', code: 'KeyL', mod: true }],
    scope: 'global',
  },
  stopActiveRun: {
    id: 'stopActiveRun',
    label: 'Stop Active Agent Run',
    bindings: [{ key: '.', code: 'Period', mod: true }],
    scope: 'global',
  },
  pinSession: {
    id: 'pinSession',
    label: 'Pin Session',
    bindings: [{ key: 'p', code: 'KeyP', mod: true, shift: true }],
    scope: 'session',
  },
  renameSession: {
    id: 'renameSession',
    label: 'Rename Session',
    bindings: [{ key: 'r', code: 'KeyR', mod: true, shift: true }],
    scope: 'session',
  },
  handoffSession: {
    id: 'handoffSession',
    label: 'Handoff Session',
    bindings: [{ key: 'h', code: 'KeyH', mod: true, shift: true }],
    scope: 'session',
  },
  copySessionId: {
    id: 'copySessionId',
    label: 'Copy Session ID',
    bindings: [{ key: 'c', code: 'KeyC', mod: true, alt: true }],
    scope: 'session',
  },
  openSettings: {
    id: 'openSettings',
    label: 'Open Settings',
    bindings: [{ key: ',', code: 'Comma', mod: true }],
    scope: 'global',
  },
};

export interface KeyboardEventLike {
  readonly key: string;
  readonly code?: string;
  readonly metaKey: boolean;
  readonly ctrlKey: boolean;
  readonly altKey: boolean;
  readonly shiftKey: boolean;
}

export function matchesBinding(
  event: KeyboardEventLike,
  binding: ShortcutBinding,
  mac = isMacPlatform(),
): boolean {
  const modPressed = mac ? event.metaKey : event.ctrlKey;
  const nonModPrimaryPressed = mac ? event.ctrlKey : event.metaKey;

  if (Boolean(binding.mod) !== modPressed) return false;
  if (Boolean(binding.ctrl) !== (!binding.mod && event.ctrlKey)) {
    // On non-Mac, `mod` uses ctrlKey, so only check explicit ctrl when mod is false.
    if (binding.ctrl && !event.ctrlKey) return false;
    if (!binding.ctrl && mac && event.ctrlKey) return false;
  }
  if (!binding.ctrl && !mac && nonModPrimaryPressed) return false;
  if (Boolean(binding.alt) !== event.altKey) return false;
  if (Boolean(binding.shift) !== event.shiftKey) return false;

  const eventKey = event.key.toLowerCase();
  const targetKey = binding.key.toLowerCase();
  if (eventKey === targetKey) return true;
  if (binding.code && event.code && event.code === binding.code) return true;
  return false;
}

export function matchesShortcut(
  event: KeyboardEventLike,
  action: ShortcutActionId,
  mac = isMacPlatform(),
): boolean {
  const def = SHORTCUT_DEFINITIONS[action];
  return def.bindings.some((binding) => matchesBinding(event, binding, mac));
}

/**
 * Matches `Mod+1..9` (returns 0..8) or `Mod+Alt+1..9` when `alt` is true.
 */
export function matchDigitShortcut(
  event: KeyboardEventLike,
  options: { alt?: boolean } = {},
  mac = isMacPlatform(),
): number | null {
  const modPressed = mac ? event.metaKey : event.ctrlKey;
  const extraMeta = mac ? event.ctrlKey : event.metaKey;
  if (!modPressed || extraMeta || event.shiftKey) return null;
  if (Boolean(options.alt) !== event.altKey) return null;

  const matchCode = event.code?.match(/^Digit([1-9])$/);
  if (matchCode) {
    return Number(matchCode[1]) - 1;
  }
  if (/^[1-9]$/.test(event.key)) {
    return Number(event.key) - 1;
  }
  return null;
}

export function formatBinding(binding: ShortcutBinding, mac = isMacPlatform()): string {
  const keyDisplay =
    binding.key === ','
      ? ','
      : binding.key === '.'
        ? '.'
        : binding.key === '[' || binding.key === ']'
          ? binding.key
          : binding.key.toUpperCase();

  if (mac) {
    const parts: string[] = [];
    if (binding.ctrl) parts.push('⌃');
    if (binding.alt) parts.push('⌥');
    if (binding.shift) parts.push('⇧');
    if (binding.mod) parts.push('⌘');
    parts.push(keyDisplay);
    return parts.join('');
  }

  const parts: string[] = [];
  if (binding.mod || binding.ctrl) parts.push('Ctrl');
  if (binding.alt) parts.push('Alt');
  if (binding.shift) parts.push('Shift');
  parts.push(keyDisplay);
  return parts.join('+');
}

export function formatShortcut(action: ShortcutActionId, mac = isMacPlatform()): string {
  const first = SHORTCUT_DEFINITIONS[action].bindings[0];
  return formatBinding(first, mac);
}

export interface GlobalShortcutHandlers {
  toggleContextDrawer?: () => void;
  toggleSidebar?: () => void;
  newSession?: () => void;
  closeOrStashSession?: () => void;
  reopenStashedSession?: () => void;
  navigationHudWindow?: () => void;
  navigationHudAll?: () => void;
  nextAttentionSession?: () => void;
  prevRootSession?: () => void;
  nextRootSession?: () => void;
  switchSessionIndex?: (index: number) => void;
  focusComposer?: () => void;
  stopActiveRun?: () => void;
  pinSession?: () => void;
  renameSession?: () => void;
  handoffSession?: () => void;
  copySessionId?: () => void;
  openSettings?: () => void;
  escape?: () => void;
}

const ORDERED_ACTIONS: readonly ShortcutActionId[] = [
  'navigationHudAll',
  'navigationHudWindow',
  'toggleSidebar',
  'reopenStashedSession',
  'newSession',
  'closeOrStashSession',
  'nextAttentionSession',
  'prevRootSession',
  'nextRootSession',
  'pinSession',
  'renameSession',
  'handoffSession',
  'copySessionId',
  'toggleContextDrawer',
  'focusComposer',
  'stopActiveRun',
  'openSettings',
];

export function useGlobalShortcuts(handlers: GlobalShortcutHandlers): void {
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && handlers.escape) {
        handlers.escape();
        return;
      }

      const mac = isMacPlatform();

      // Check digit shortcuts Mod+1..9
      const sessionIdx = matchDigitShortcut(event, { alt: false }, mac);
      if (sessionIdx !== null && handlers.switchSessionIndex) {
        event.preventDefault();
        handlers.switchSessionIndex(sessionIdx);
        return;
      }

      for (const action of ORDERED_ACTIONS) {
        const fn = handlers[action];
        if (!fn) continue;
        if (matchesShortcut(event, action, mac)) {
          event.preventDefault();
          fn();
          return;
        }
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [handlers]);
}
