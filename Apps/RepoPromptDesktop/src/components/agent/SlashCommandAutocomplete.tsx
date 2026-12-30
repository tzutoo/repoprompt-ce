import { SlashIcon } from './agentIcons';
import { SlashCommandItem } from './agentModels';

export interface SlashCommandAutocompleteProps {
  query: string;
  commands: SlashCommandItem[];
  highlightedIndex: number;
  onSelect: (command: SlashCommandItem) => void;
  onHoverIndex: (index: number) => void;
}

export function SlashCommandAutocomplete({
  query,
  commands,
  highlightedIndex,
  onSelect,
  onHoverIndex,
}: SlashCommandAutocompleteProps) {
  return (
    <div
      className="rp-autocomplete-popover"
      role="listbox"
      aria-label="Slash commands"
    >
      <div className="rp-autocomplete-header">
        <span>Commands (/{query})</span>
        <span className="rp-muted">↑↓ navigate · Enter select</span>
      </div>
      {commands.length === 0 ? (
        <div className="rp-autocomplete-empty">No matching slash commands.</div>
      ) : (
        <ul className="rp-autocomplete-list">
          {commands.map((cmd, idx) => {
            const isHighlighted = idx === highlightedIndex;
            return (
              <li key={cmd.id}>
                <button
                  type="button"
                  role="option"
                  aria-selected={isHighlighted}
                  className={`rp-autocomplete-item is-slash ${isHighlighted ? 'is-highlighted' : ''}`}
                  onMouseEnter={() => onHoverIndex(idx)}
                  onMouseDown={(e) => {
                    e.preventDefault();
                    onSelect(cmd);
                  }}
                >
                  <SlashIcon size={12} className="rp-autocomplete-icon" />
                  <div className="rp-autocomplete-slash-copy">
                    <div className="rp-autocomplete-slash-top">
                      <strong className="rp-mono">{cmd.command}</strong>
                      <span className="rp-autocomplete-slash-label">{cmd.label}</span>
                      {cmd.source === 'pi' && <span className="rp-kind-chip">PI</span>}
                    </div>
                    <span className="rp-autocomplete-slash-desc">{cmd.description}</span>
                  </div>
                </button>
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
