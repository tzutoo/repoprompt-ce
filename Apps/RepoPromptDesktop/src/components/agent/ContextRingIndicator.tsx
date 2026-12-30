import { computeContextFillRatio } from './agentModels';

export interface ContextRingIndicatorProps {
  usedTokens: number;
  maxTokens: number;
  size?: number;
}

/**
 * 18px circular SVG token-budget ring matching native AgentContextIndicator (§5.4).
 */
export function ContextRingIndicator({
  usedTokens,
  maxTokens,
  size = 18,
}: ContextRingIndicatorProps) {
  const ratio = computeContextFillRatio(usedTokens, maxTokens);
  const strokeWidth = 2.2;
  const radius = (size - strokeWidth) / 2;
  const circumference = 2 * Math.PI * radius;
  const dashOffset = circumference * (1 - ratio);
  const percent = Math.round(ratio * 100);

  const strokeColor =
    ratio >= 0.92
      ? 'var(--rp-error-red)'
      : ratio >= 0.75
        ? 'var(--rp-warning-yellow)'
        : 'var(--rp-accent)';

  return (
    <svg
      width={size}
      height={size}
      viewBox={`0 0 ${size} ${size}`}
      className="rp-context-ring"
      aria-label={`Context usage ${percent}%`}
      role="img"
    >
      <circle
        cx={size / 2}
        cy={size / 2}
        r={radius}
        fill="none"
        stroke="var(--rp-border-strong)"
        strokeWidth={strokeWidth}
      />
      <circle
        cx={size / 2}
        cy={size / 2}
        r={radius}
        fill="none"
        stroke={strokeColor}
        strokeWidth={strokeWidth}
        strokeLinecap="round"
        strokeDasharray={circumference}
        strokeDashoffset={dashOffset}
        transform={`rotate(-90 ${size / 2} ${size / 2})`}
      />
    </svg>
  );
}
