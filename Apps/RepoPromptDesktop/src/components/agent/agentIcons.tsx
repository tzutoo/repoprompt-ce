import type { IconProps } from '../icons';

function AgentSvg({ size = 15, children, className, ...rest }: IconProps) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 18 18"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.55}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={className}
      {...rest}
    >
      {children}
    </svg>
  );
}

export function BrainIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M6.75 3.25a2.5 2.5 0 0 0-2.4 3.2A2.5 2.5 0 0 0 3.75 11a2.5 2.5 0 0 0 2.5 2.5h1.5V3.25h-1Z" />
      <path d="M11.25 3.25a2.5 2.5 0 0 1 2.4 3.2A2.5 2.5 0 0 1 14.25 11a2.5 2.5 0 0 1-2.5 2.5h-1.5V3.25h1Z" />
      <line x1="9" y1="3.25" x2="9" y2="14.75" />
    </AgentSvg>
  );
}

export function WandIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M3.25 14.75 11.75 6.25" />
      <path d="M11.75 3v2M11.75 7.5v2M9.5 5.25h2M14 5.25h2" strokeWidth={1.3} />
    </AgentSvg>
  );
}

export function RouteIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <circle cx="4.5" cy="4.5" r="1.75" />
      <circle cx="13.5" cy="13.5" r="1.75" />
      <path d="M6.25 4.5h3.5a2.5 2.5 0 0 1 0 5h-1.5a2.5 2.5 0 0 0 0 5h3.5" />
    </AgentSvg>
  );
}

export function GaugeIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M3 13a6 6 0 1 1 12 0" />
      <path d="M9 11.5 12 7.5" />
      <circle cx="9" cy="12" r="1" fill="currentColor" stroke="none" />
    </AgentSvg>
  );
}

export function DesktopMonitorIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <rect x="2.25" y="3" width="13.5" height="9.25" rx="1.6" />
      <line x1="6.25" y1="15" x2="11.75" y2="15" />
      <line x1="9" y1="12.25" x2="9" y2="15" />
    </AgentSvg>
  );
}

export function ChatQuestionIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M3 4.75A1.75 1.75 0 0 1 4.75 3h8.5A1.75 1.75 0 0 1 15 4.75v6.5A1.75 1.75 0 0 1 13.25 13H7l-3 2.5V13h-.25A1.75 1.75 0 0 1 3 11.25v-6.5Z" />
      <path d="M7.6 6.8a1.4 1.4 0 1 1 2.2 1.15c-.55.35-.8.65-.8 1.2" />
      <circle cx="9" cy="11" r="0.6" fill="currentColor" stroke="none" />
    </AgentSvg>
  );
}

export function WorkflowIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <rect x="2.5" y="3" width="5" height="4" rx="1" />
      <rect x="10.5" y="3" width="5" height="4" rx="1" />
      <rect x="6.5" y="11" width="5" height="4" rx="1" />
      <path d="M5 7v2h8V7M9 9v2" />
    </AgentSvg>
  );
}

export function FileTextIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M4.5 2.75h6l3.5 3.5v9a1.25 1.25 0 0 1-1.25 1.25h-8.25A1.25 1.25 0 0 1 3.25 15.25V4A1.25 1.25 0 0 1 4.5 2.75Z" />
      <path d="M10.5 2.75v3.5H14" />
      <line x1="6" y1="9.25" x2="11.5" y2="9.25" />
      <line x1="6" y1="12" x2="10" y2="12" />
    </AgentSvg>
  );
}

export function FileDiffIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M4.5 2.75h6l3.5 3.5v9a1.25 1.25 0 0 1-1.25 1.25h-8.25A1.25 1.25 0 0 1 3.25 15.25V4A1.25 1.25 0 0 1 4.5 2.75Z" />
      <line x1="8.75" y1="7.5" x2="8.75" y2="10.5" />
      <line x1="7.25" y1="9" x2="10.25" y2="9" />
      <line x1="7.25" y1="12.5" x2="10.25" y2="12.5" />
    </AgentSvg>
  );
}

export function WrenchIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M11.6 3.1a3.25 3.25 0 0 0-3.7 4.4L3.4 12a1.4 1.4 0 1 0 2 2l4.5-4.5a3.25 3.25 0 0 0 4.4-3.7l-1.9 1.9-1.7-.4-.4-1.7 1.3-2.5Z" />
    </AgentSvg>
  );
}

export function BotIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <rect x="3.25" y="5.25" width="11.5" height="9" rx="2.2" />
      <line x1="9" y1="2.75" x2="9" y2="5.25" />
      <circle cx="6.75" cy="9.5" r="0.9" fill="currentColor" stroke="none" />
      <circle cx="11.25" cy="9.5" r="0.9" fill="currentColor" stroke="none" />
      <line x1="6.75" y1="12" x2="11.25" y2="12" />
    </AgentSvg>
  );
}

export function ClockIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <circle cx="9" cy="9" r="6" />
      <path d="M9 5.75V9l2.25 1.5" />
    </AgentSvg>
  );
}

export function ArrowDownIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M9 3.75V14" />
      <path d="M4.75 10 9 14.25 13.25 10" />
    </AgentSvg>
  );
}

export function CheckCircleIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <circle cx="9" cy="9" r="6" />
      <path d="M6.25 9.25 8.15 11.15 12 7.25" />
    </AgentSvg>
  );
}

export function XCircleIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <circle cx="9" cy="9" r="6" />
      <line x1="6.75" y1="6.75" x2="11.25" y2="11.25" />
      <line x1="11.25" y1="6.75" x2="6.75" y2="11.25" />
    </AgentSvg>
  );
}

export function ImageIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <rect x="2.75" y="3.5" width="12.5" height="11" rx="1.8" />
      <circle cx="6.5" cy="7.25" r="1.15" />
      <path d="M3.25 13l3.4-3.4a1 1 0 0 1 1.4 0l2.2 2.2 1.8-1.8a1 1 0 0 1 1.4 0l1.8 1.8" />
    </AgentSvg>
  );
}

export function SlashIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <line x1="11.75" y1="3.25" x2="6.25" y2="14.75" />
    </AgentSvg>
  );
}

export function LaptopIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <rect x="3.25" y="3.75" width="11.5" height="8" rx="1.3" />
      <path d="M2 13.75h14" />
    </AgentSvg>
  );
}

export function ZapIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M10.25 2.5 4.25 10h4.5l-1 5.5 6-7.5h-4.5l1-5.5Z" />
    </AgentSvg>
  );
}

export function BellOffIcon(props: IconProps) {
  return (
    <AgentSvg {...props}>
      <path d="M5.25 8a3.75 3.75 0 0 1 7.5 0v2.75l1.25 1.5H4l1.25-1.5V8Z" />
      <line x1="3" y1="3" x2="15" y2="15" />
    </AgentSvg>
  );
}
