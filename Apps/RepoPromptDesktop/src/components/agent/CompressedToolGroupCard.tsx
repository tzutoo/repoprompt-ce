import { useState } from 'react';
import { ChevronDownIcon, ChevronRightIcon, SearchIcon } from '../icons';
import { AgentToolCallItem } from './agentModels';
import { ToolCardContainer } from './ToolCardContainer';

export interface CompressedToolGroupCardProps {
  id: string;
  summaryLabel: string;
  tools: AgentToolCallItem[];
  onOpenChildSession?: (sessionId: string) => void;
  onOpenFile?: (relativePath: string) => void;
}

export function CompressedToolGroupCard({
  summaryLabel,
  tools,
  onOpenChildSession,
  onOpenFile,
}: CompressedToolGroupCardProps) {
  const [expanded, setExpanded] = useState(false);

  return (
    <div className={`rp-compressed-tools ${expanded ? 'is-expanded' : ''}`}>
      <button
        type="button"
        className="rp-compressed-tools-header"
        onClick={() => setExpanded((prev) => !prev)}
        aria-expanded={expanded}
      >
        <span className="rp-compressed-tools-icon">
          <SearchIcon size={13} />
        </span>
        <span className="rp-compressed-tools-label">{summaryLabel}</span>
        <span className="rp-compressed-tools-count">{tools.length} ops</span>
        <span className="rp-tool-chevron">
          {expanded ? <ChevronDownIcon size={13} /> : <ChevronRightIcon size={13} />}
        </span>
      </button>

      {expanded && (
        <div className="rp-compressed-tools-list">
          {tools.map((tool) => (
            <ToolCardContainer
              key={tool.id}
              tool={tool}
              onOpenChildSession={onOpenChildSession}
              onOpenFile={onOpenFile}
            />
          ))}
        </div>
      )}
    </div>
  );
}
