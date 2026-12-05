import { useMemo, useState } from 'react';
import { DaemonVCSStatusEntry } from '../../protocol/daemonClient';
import { basenameOfPath, useWorkbenchStore } from '../../store/workbenchStore';
import { CheckIcon, CopyIcon, GitBranchIcon, RefreshIcon } from '../icons';
import {
  GitDiffScope,
  copyTextToClipboard,
  estimateGitDiffTokens,
  formatCompactTokens,
  useContextDrawerStore,
} from './contextDrawerStore';

interface GitDiffPopoverProps {
  onClose?: () => void;
}

const SCOPE_OPTIONS: { id: GitDiffScope; label: string }[] = [
  { id: 'none', label: 'None' },
  { id: 'selected', label: 'Selected' },
  { id: 'all', label: 'All' },
];

function normalizeVcsBadge(rawStatus: string): {
  code: string;
  tone: 'modified' | 'added' | 'deleted' | 'untracked' | 'renamed';
  label: string;
} {
  const trimmed = rawStatus.trim().toUpperCase();
  if (trimmed === '??' || trimmed === '?') {
    return { code: '??', tone: 'untracked', label: 'Untracked' };
  }
  if (trimmed.includes('D')) {
    return { code: 'D', tone: 'deleted', label: 'Deleted' };
  }
  if (trimmed.includes('A')) {
    return { code: 'A', tone: 'added', label: 'Added' };
  }
  if (trimmed.includes('R')) {
    return { code: 'R', tone: 'renamed', label: 'Renamed' };
  }
  return { code: trimmed || 'M', tone: 'modified', label: 'Modified' };
}

function formatDiffClipboardPayload(
  rootLabel: string,
  branch: string | null,
  compareRef: string,
  entries: readonly DaemonVCSStatusEntry[],
): string {
  const header = [
    `# Git Diff Context (${rootLabel})`,
    `# Branch: ${branch ?? 'detached'} · Compare: ${compareRef}`,
    `# Files: ${entries.length}`,
    '',
  ].join('\n');

  const body = entries
    .map((entry) => {
      const badge = normalizeVcsBadge(entry.status);
      return `${badge.code.padEnd(2, ' ')}  ${entry.path}`;
    })
    .join('\n');

  return `${header}${body}\n`;
}

export function GitDiffPopover({ onClose }: GitDiffPopoverProps) {
  const workspace = useWorkbenchStore((s) => s.workspace);
  const extraRootPaths = useWorkbenchStore((s) => s.extraRootPaths);
  const vcsStatus = useWorkbenchStore((s) => s.vcsStatus);
  const client = useWorkbenchStore((s) => s.client);

  const gitDiffScope = useContextDrawerStore((s) => s.gitDiffScope);
  const setGitDiffScope = useContextDrawerStore((s) => s.setGitDiffScope);
  const gitCompareRef = useContextDrawerStore((s) => s.gitCompareRef);
  const setGitCompareRef = useContextDrawerStore((s) => s.setGitCompareRef);
  const gitSelectedRoot = useContextDrawerStore((s) => s.gitSelectedRoot);
  const setGitSelectedRoot = useContextDrawerStore((s) => s.setGitSelectedRoot);
  const gitSelectedDiffPaths = useContextDrawerStore((s) => s.gitSelectedDiffPaths);
  const toggleGitDiffFile = useContextDrawerStore((s) => s.toggleGitDiffFile);
  const setGitSelectedDiffPaths = useContextDrawerStore((s) => s.setGitSelectedDiffPaths);

  const [refreshing, setRefreshing] = useState(false);
  const [copiedMode, setCopiedMode] = useState<'selected' | 'all' | null>(null);

  const allRootPaths = useMemo(() => {
    const base = workspace?.rootPaths ?? [];
    const extras = extraRootPaths.filter((p) => !base.includes(p));
    return [...base, ...extras];
  }, [workspace, extraRootPaths]);

  const activeRootPath = gitSelectedRoot ?? allRootPaths[0] ?? '';
  const activeRootLabel = activeRootPath ? basenameOfPath(activeRootPath) : 'Workspace';
  const entries = vcsStatus?.entries ?? [];
  const selectedSet = useMemo(() => new Set(gitSelectedDiffPaths), [gitSelectedDiffPaths]);

  const compareOptions = useMemo(() => {
    const branch = vcsStatus?.branch;
    const base = ['HEAD', 'main', 'origin/main', 'HEAD~1'];
    if (branch && !base.includes(branch)) {
      base.splice(1, 0, branch);
    }
    if (gitCompareRef && !base.includes(gitCompareRef)) {
      base.push(gitCompareRef);
    }
    return base;
  }, [vcsStatus?.branch, gitCompareRef]);

  const estimatedDiffTokens = useMemo(
    () => estimateGitDiffTokens(vcsStatus, gitDiffScope, gitSelectedDiffPaths),
    [vcsStatus, gitDiffScope, gitSelectedDiffPaths],
  );

  const handleRefreshVcs = async () => {
    if (!workspace || refreshing) return;
    setRefreshing(true);
    try {
      const nextStatus = await client.vcsStatus();
      useWorkbenchStore.setState({ vcsStatus: nextStatus });
    } catch {
      // Keep current status on refresh error.
    } finally {
      setRefreshing(false);
    }
  };

  const handleCopyDiff = async (mode: 'selected' | 'all') => {
    const targetEntries =
      mode === 'all'
        ? entries
        : entries.filter((e) => selectedSet.has(e.path));
    if (targetEntries.length === 0) return;

    const payload = formatDiffClipboardPayload(
      activeRootLabel,
      vcsStatus?.branch ?? null,
      gitCompareRef,
      targetEntries,
    );
    const ok = await copyTextToClipboard(payload);
    if (ok) {
      setCopiedMode(mode);
      setTimeout(() => setCopiedMode(null), 1500);
    }
  };

  return (
    <div
      className="rp-popover position-top align-right rp-ctx-git-popover"
      role="dialog"
      aria-label="Git Diff Context"
      data-testid="git-diff-popover"
    >
      <div className="rp-popover-header">
        <div className="rp-popover-title-row">
          <GitBranchIcon size={14} />
          <div>
            <div className="rp-popover-title">Git Diff</div>
            <div className="rp-popover-subtitle">
              {vcsStatus?.isGitRepo
                ? `${vcsStatus.branch ?? 'detached'} · ${entries.length} changed · ~${formatCompactTokens(estimatedDiffTokens)}t`
                : 'No active Git repository detected'}
            </div>
          </div>
        </div>

        <div className="rp-ctx-git-header-actions">
          <button
            type="button"
            className="rp-tiny-icon-btn"
            onClick={() => void handleRefreshVcs()}
            title="Refresh Git status"
            aria-label="Refresh Git status"
          >
            <RefreshIcon size={12} className={refreshing ? 'rp-spin' : undefined} />
          </button>
          {onClose && (
            <button
              type="button"
              className="rp-btn rp-btn-ghost rp-btn-xs"
              onClick={onClose}
            >
              Done
            </button>
          )}
        </div>
      </div>

      <div className="rp-ctx-git-controls">
        <div className="rp-ctx-git-row">
          <label className="rp-ctx-git-field">
            <span className="rp-ctx-field-label">Repository</span>
            <select
              className="rp-select rp-select-xs"
              value={activeRootPath}
              onChange={(e) => setGitSelectedRoot(e.target.value)}
              disabled={allRootPaths.length === 0}
            >
              {allRootPaths.length > 0 ? (
                allRootPaths.map((rootPath) => (
                  <option key={rootPath} value={rootPath}>
                    {basenameOfPath(rootPath)}
                  </option>
                ))
              ) : (
                <option value="">Workspace</option>
              )}
            </select>
          </label>

          <label className="rp-ctx-git-field">
            <span className="rp-ctx-field-label">Compare</span>
            <select
              className="rp-select rp-select-xs"
              value={gitCompareRef}
              onChange={(e) => setGitCompareRef(e.target.value)}
            >
              {compareOptions.map((ref) => (
                <option key={ref} value={ref}>
                  {ref === 'HEAD' ? 'HEAD (Working Tree)' : ref}
                </option>
              ))}
            </select>
          </label>
        </div>

        <div className="rp-ctx-git-scope-row">
          <span className="rp-ctx-field-label">Include Diff</span>
          <div className="rp-segmented rp-ctx-git-scope-seg" role="radiogroup" aria-label="Diff scope">
            {SCOPE_OPTIONS.map((opt) => (
              <button
                key={opt.id}
                type="button"
                role="radio"
                aria-checked={gitDiffScope === opt.id}
                className={`rp-segmented-btn ${gitDiffScope === opt.id ? 'is-active' : ''}`}
                onClick={() => setGitDiffScope(opt.id)}
              >
                {opt.label}
              </button>
            ))}
          </div>
        </div>
      </div>

      <div className="rp-ctx-git-files-section">
        <div className="rp-section-caption">
          <span>Changed Files ({entries.length})</span>
          {entries.length > 0 && (
            <div className="rp-ctx-git-bulk-btns">
              <button
                type="button"
                className="rp-btn rp-btn-ghost rp-btn-xs"
                onClick={() => setGitSelectedDiffPaths(entries.map((e) => e.path))}
              >
                Select All
              </button>
              <button
                type="button"
                className="rp-btn rp-btn-ghost rp-btn-xs"
                onClick={() => setGitSelectedDiffPaths([])}
              >
                Clear
              </button>
            </div>
          )}
        </div>

        <div className="rp-ctx-git-file-list">
          {entries.length > 0 ? (
            entries.map((entry) => {
              const badge = normalizeVcsBadge(entry.status);
              const checked =
                gitDiffScope === 'all' ? true : selectedSet.has(entry.path);
              return (
                <label
                  key={`${entry.status}:${entry.path}`}
                  className={`rp-ctx-git-file-row ${checked ? 'is-checked' : ''}`}
                >
                  <input
                    type="checkbox"
                    className="rp-ctx-checkbox"
                    checked={checked}
                    disabled={gitDiffScope === 'all'}
                    onChange={() => toggleGitDiffFile(entry.path)}
                  />
                  <span
                    className={`rp-ctx-vcs-badge is-${badge.tone} rp-mono`}
                    title={badge.label}
                  >
                    {badge.code}
                  </span>
                  <span className="rp-ctx-git-file-path rp-mono rp-truncate" title={entry.path}>
                    {entry.path}
                  </span>
                </label>
              );
            })
          ) : (
            <div className="rp-ctx-git-empty">
              {vcsStatus?.isGitRepo
                ? 'Working tree is clean — no uncommitted changes.'
                : 'Open a Git-backed workspace to inspect diffs.'}
            </div>
          )}
        </div>
      </div>

      <div className="rp-popover-footer rp-ctx-git-footer">
        <button
          type="button"
          className="rp-btn rp-btn-subtle rp-btn-xs"
          disabled={gitSelectedDiffPaths.length === 0}
          onClick={() => void handleCopyDiff('selected')}
        >
          {copiedMode === 'selected' ? <CheckIcon size={11} /> : <CopyIcon size={11} />}
          <span>
            {copiedMode === 'selected'
              ? 'Copied Selected'
              : `Copy Selected Diff (${gitSelectedDiffPaths.length})`}
          </span>
        </button>

        <button
          type="button"
          className="rp-btn rp-btn-primary rp-btn-xs"
          disabled={entries.length === 0}
          onClick={() => void handleCopyDiff('all')}
        >
          {copiedMode === 'all' ? <CheckIcon size={11} /> : <CopyIcon size={11} />}
          <span>
            {copiedMode === 'all' ? 'Copied All' : `Copy All Diff (${entries.length})`}
          </span>
        </button>
      </div>
    </div>
  );
}
