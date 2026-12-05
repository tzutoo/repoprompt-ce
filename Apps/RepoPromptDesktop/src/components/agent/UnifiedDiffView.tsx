import { useMemo, useState } from 'react';
import { CheckIcon, CopyIcon } from '../icons';
import { parseUnifiedDiff } from './agentModels';
import { FileDiffIcon } from './agentIcons';

export interface UnifiedDiffViewProps {
  filePath?: string;
  diffText: string;
  maxHeight?: number;
  compact?: boolean;
}

export function UnifiedDiffView({
  filePath,
  diffText,
  maxHeight = 320,
  compact = false,
}: UnifiedDiffViewProps) {
  const [copied, setCopied] = useState(false);
  const parsed = useMemo(() => parseUnifiedDiff(diffText), [diffText]);

  const handleCopy = async () => {
    try {
      await navigator.clipboard?.writeText(diffText);
      setCopied(true);
      setTimeout(() => setCopied(false), 1400);
    } catch {
      // Clipboard may be unavailable in non-secure test contexts.
    }
  };

  return (
    <div className={`rp-diff-view ${compact ? 'is-compact' : ''}`}>
      <div className="rp-diff-header">
        <div className="rp-diff-title-group">
          <FileDiffIcon size={13} className="rp-diff-icon" />
          <span className="rp-diff-filepath rp-mono rp-truncate">
            {filePath ?? 'Unified Diff'}
          </span>
        </div>
        <div className="rp-diff-meta">
          <span className="rp-diff-stat is-add">+{parsed.additions}</span>
          <span className="rp-diff-stat is-del">-{parsed.deletions}</span>
          <button
            type="button"
            className="rp-diff-copy-btn"
            onClick={() => void handleCopy()}
            title="Copy unified diff"
          >
            {copied ? <CheckIcon size={12} /> : <CopyIcon size={12} />}
            <span>{copied ? 'Copied' : 'Copy'}</span>
          </button>
        </div>
      </div>

      <div className="rp-diff-scroll" style={{ maxHeight }}>
        <table className="rp-diff-table" role="presentation">
          <tbody>
            {parsed.lines.map((line, index) => (
              <tr key={index} className={`rp-diff-row kind-${line.kind}`}>
                <td className="rp-diff-gutter rp-mono">
                  {line.oldLine !== null ? line.oldLine : ''}
                </td>
                <td className="rp-diff-gutter rp-mono">
                  {line.newLine !== null ? line.newLine : ''}
                </td>
                <td className="rp-diff-sign rp-mono">
                  {line.kind === 'add' ? '+' : line.kind === 'del' ? '-' : line.kind === 'hunk' ? '@@' : ' '}
                </td>
                <td className="rp-diff-code rp-mono">{line.text}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}
