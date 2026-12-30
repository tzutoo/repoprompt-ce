import { DaemonTreeEntry } from '../../protocol/daemonClient';
import { FileTextIcon } from './agentIcons';
import { FuzzyFileMatch, formatTokensCompact } from './agentModels';

export interface AtFileAutocompleteProps {
  query: string;
  matches: FuzzyFileMatch[];
  highlightedIndex: number;
  onSelect: (entry: DaemonTreeEntry) => void;
  onHoverIndex: (index: number) => void;
}

export function AtFileAutocomplete({
  query,
  matches,
  highlightedIndex,
  onSelect,
  onHoverIndex,
}: AtFileAutocompleteProps) {
  return (
    <div
      className="rp-autocomplete-popover"
      role="listbox"
      aria-label="Tag workspace file"
    >
      <div className="rp-autocomplete-header">
        <span>Tag file (@{query})</span>
        <span className="rp-muted">↑↓ navigate · Enter insert · Esc close</span>
      </div>
      {matches.length === 0 ? (
        <div className="rp-autocomplete-empty">No matching files in workspace tree.</div>
      ) : (
        <ul className="rp-autocomplete-list">
          {matches.map((match, idx) => {
            const isHighlighted = idx === highlightedIndex;
            return (
              <li key={match.entry.relativePath}>
                <button
                  type="button"
                  role="option"
                  aria-selected={isHighlighted}
                  className={`rp-autocomplete-item ${isHighlighted ? 'is-highlighted' : ''}`}
                  onMouseEnter={() => onHoverIndex(idx)}
                  onMouseDown={(e) => {
                    e.preventDefault();
                    onSelect(match.entry);
                  }}
                >
                  <FileTextIcon size={13} className="rp-autocomplete-icon" />
                  <span className="rp-autocomplete-path rp-mono rp-truncate">
                    {match.entry.relativePath}
                  </span>
                  <span className="rp-autocomplete-meta rp-mono">
                    ~{formatTokensCompact(match.entry.estimatedTokens)}t
                  </span>
                </button>
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
