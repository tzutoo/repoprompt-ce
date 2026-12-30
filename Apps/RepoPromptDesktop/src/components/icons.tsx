import type { SVGProps } from 'react';

export interface IconProps extends SVGProps<SVGSVGElement> {
  size?: number;
}

function BaseIcon({
  size = 15,
  children,
  className,
  ...rest
}: IconProps) {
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

export function SidebarLeftIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="2.25" y="3" width="13.5" height="12" rx="2.4" />
      <line x1="6.75" y1="3.2" x2="6.75" y2="14.8" />
    </BaseIcon>
  );
}

export function SquareAndPencilIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M10.5 3.25H4.75A1.75 1.75 0 0 0 3 5v8.25A1.75 1.75 0 0 0 4.75 15h8.25a1.75 1.75 0 0 0 1.75-1.75V7.5" />
      <path d="M13.6 2.85a1.25 1.25 0 0 1 1.77 1.77L9.3 10.7l-2.45.65.65-2.45 6.1-6.05Z" />
    </BaseIcon>
  );
}

export function EllipsisIcon(props: IconProps) {
  return (
    <BaseIcon {...props} fill="currentColor" stroke="none">
      <circle cx="4" cy="9" r="1.25" />
      <circle cx="9" cy="9" r="1.25" />
      <circle cx="14" cy="9" r="1.25" />
    </BaseIcon>
  );
}

export function ServerRackIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="2.75" y="2.75" width="12.5" height="5" rx="1.4" />
      <rect x="2.75" y="10.25" width="12.5" height="5" rx="1.4" />
      <circle cx="5.5" cy="5.25" r="0.7" fill="currentColor" stroke="none" />
      <circle cx="5.5" cy="12.75" r="0.7" fill="currentColor" stroke="none" />
      <line x1="8.5" y1="5.25" x2="12.75" y2="5.25" />
      <line x1="8.5" y1="12.75" x2="12.75" y2="12.75" />
    </BaseIcon>
  );
}

export function GearIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <circle cx="9" cy="9" r="2.5" />
      <path d="M9 2.4v1.5M9 14.1v1.5M2.4 9h1.5M14.1 9h1.5M4.3 4.3l1.1 1.1M12.6 12.6l1.1 1.1M13.7 4.3l-1.1 1.1M5.4 12.6l-1.1 1.1" />
    </BaseIcon>
  );
}

export function FolderIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M2.5 5.25A1.75 1.75 0 0 1 4.25 3.5h2.6l1.5 1.5h5.4A1.75 1.75 0 0 1 15.5 6.75v6A1.75 1.75 0 0 1 13.75 14.5h-9.5A1.75 1.75 0 0 1 2.5 12.75v-7.5Z" />
    </BaseIcon>
  );
}

export function FolderPlusIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M2.5 5.25A1.75 1.75 0 0 1 4.25 3.5h2.6l1.5 1.5h5.4A1.75 1.75 0 0 1 15.5 6.75v6A1.75 1.75 0 0 1 13.75 14.5h-9.5A1.75 1.75 0 0 1 2.5 12.75v-7.5Z" />
      <line x1="9" y1="7.75" x2="9" y2="11.75" />
      <line x1="7" y1="9.75" x2="11" y2="9.75" />
    </BaseIcon>
  );
}

export function GitBranchIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <circle cx="5.25" cy="4.25" r="1.75" />
      <circle cx="12.75" cy="6.25" r="1.75" />
      <circle cx="5.25" cy="13.75" r="1.75" />
      <line x1="5.25" y1="6" x2="5.25" y2="12" />
      <path d="M12.75 8c0 2.5-2.5 3.25-7.5 3.75" />
    </BaseIcon>
  );
}

export function GitMergeIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <circle cx="5.25" cy="4.25" r="1.75" />
      <circle cx="5.25" cy="13.75" r="1.75" />
      <circle cx="12.75" cy="11.25" r="1.75" />
      <line x1="5.25" y1="6" x2="5.25" y2="12" />
      <path d="M5.25 6c0 2.8 2.2 5.25 5.75 5.25" />
    </BaseIcon>
  );
}

export function PlusIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <line x1="9" y1="3.5" x2="9" y2="14.5" />
      <line x1="3.5" y1="9" x2="14.5" y2="9" />
    </BaseIcon>
  );
}

export function MinusIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <line x1="3.5" y1="9" x2="14.5" y2="9" />
    </BaseIcon>
  );
}

export function MaximizeIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="3.5" y="3.5" width="11" height="11" rx="1.6" />
    </BaseIcon>
  );
}

export function XMarkIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <line x1="4.5" y1="4.5" x2="13.5" y2="13.5" />
      <line x1="13.5" y1="4.5" x2="4.5" y2="13.5" />
    </BaseIcon>
  );
}

export function SearchIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <circle cx="8" cy="8" r="4.75" />
      <line x1="11.5" y1="11.5" x2="15" y2="15" />
    </BaseIcon>
  );
}

export function PinIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M11 3.25 14.75 7l-1.5 1.5-.75-.25-2.75 2.75.25 1.5-1.25 1.25-2.5-2.5L3.25 14.25l3-3-2.5-2.5L5 7.5l1.5.25L9.25 5 9 4.25 11 3.25Z" />
    </BaseIcon>
  );
}

export function ArchiveIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="2.5" y="3.25" width="13" height="3.25" rx="1" />
      <path d="M3.75 6.5v7A1.5 1.5 0 0 0 5.25 15h7.5a1.5 1.5 0 0 0 1.5-1.5v-7" />
      <line x1="7.25" y1="9.75" x2="10.75" y2="9.75" />
    </BaseIcon>
  );
}

export function ShieldIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M9 2.5 14.5 4.75v4.25c0 3.3-2.3 5.5-5.5 6.75-3.2-1.25-5.5-3.45-5.5-6.75V4.75L9 2.5Z" />
    </BaseIcon>
  );
}

export function LockIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="4" y="8" width="10" height="7" rx="1.6" />
      <path d="M6.25 8V5.75a2.75 2.75 0 0 1 5.5 0V8" />
    </BaseIcon>
  );
}

export function SparklesIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M9 2.5 10.4 6.6 14.5 8 10.4 9.4 9 13.5 7.6 9.4 3.5 8 7.6 6.6 9 2.5Z" />
      <path d="M14 12.25 14.6 13.9 16.25 14.5 14.6 15.1 14 16.75 13.4 15.1 11.75 14.5 13.4 13.9 14 12.25Z" strokeWidth={1.2} />
    </BaseIcon>
  );
}

export function ChevronRightIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M6.75 4.25 11.5 9l-4.75 4.75" />
    </BaseIcon>
  );
}

export function ChevronDownIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M4.25 6.75 9 11.5l4.75-4.75" />
    </BaseIcon>
  );
}

export function ChevronUpIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M4.25 11.25 9 6.5l4.75 4.75" />
    </BaseIcon>
  );
}

export function CheckIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M3.75 9.5 7.25 13l7-7.5" />
    </BaseIcon>
  );
}

export function PlayIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M5.5 3.75 14 9l-8.5 5.25V3.75Z" fill="currentColor" stroke="none" />
    </BaseIcon>
  );
}

export function PauseIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="4.75" y="3.75" width="3" height="10.5" rx="0.9" fill="currentColor" stroke="none" />
      <rect x="10.25" y="3.75" width="3" height="10.5" rx="0.9" fill="currentColor" stroke="none" />
    </BaseIcon>
  );
}

export function StopIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="4.5" y="4.5" width="9" height="9" rx="1.8" fill="currentColor" stroke="none" />
    </BaseIcon>
  );
}

export function RefreshIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M14.5 9A5.5 5.5 0 1 1 12.9 5.1" />
      <path d="M14.5 3.25v3h-3" />
    </BaseIcon>
  );
}

export function PaperclipIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M13.25 7.5 7.8 12.95a2.5 2.5 0 0 1-3.54-3.54l6.2-6.2a1.65 1.65 0 0 1 2.34 2.34L6.8 11.55a.8.8 0 0 1-1.14-1.14l5.3-5.3" />
    </BaseIcon>
  );
}

export function SendIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M9 14V4.25" />
      <path d="M4.75 8.25 9 4l4.25 4.25" />
    </BaseIcon>
  );
}

export function CopyIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="6" y="6" width="8.75" height="8.75" rx="1.6" />
      <path d="M4.75 12H4a1.5 1.5 0 0 1-1.5-1.5V4A1.5 1.5 0 0 1 4 2.5h6.5A1.5 1.5 0 0 1 12 4v.75" />
    </BaseIcon>
  );
}

export function EyeIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M2.25 9s2.5-4.5 6.75-4.5S15.75 9 15.75 9s-2.5 4.5-6.75 4.5S2.25 9 2.25 9Z" />
      <circle cx="9" cy="9" r="2" />
    </BaseIcon>
  );
}

export function TrashIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M3.5 5h11" />
      <path d="M6.75 5V3.75A1.25 1.25 0 0 1 8 2.5h2a1.25 1.25 0 0 1 1.25 1.25V5" />
      <path d="M5 5l.65 9.25A1.5 1.5 0 0 0 7.15 15.5h3.7a1.5 1.5 0 0 0 1.5-1.25L13 5" />
    </BaseIcon>
  );
}

export function LayersIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M9 2.75 15.5 6.25 9 9.75 2.5 6.25 9 2.75Z" />
      <path d="M2.5 9.75 9 13.25l6.5-3.5" />
      <path d="M2.5 12.75 9 16.25l6.5-3.5" />
    </BaseIcon>
  );
}

export function TerminalIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="2.25" y="3.25" width="13.5" height="11.5" rx="2" />
      <path d="M5.5 7.25 8 9.25l-2.5 2" />
      <line x1="9.5" y1="11.25" x2="12.5" y2="11.25" />
    </BaseIcon>
  );
}

export function CodeIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M6 5.5 2.75 9 6 12.5" />
      <path d="M12 5.5 15.25 9 12 12.5" />
      <line x1="10.25" y1="4" x2="7.75" y2="14" />
    </BaseIcon>
  );
}

export function SlidersIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <line x1="3" y1="5.25" x2="15" y2="5.25" />
      <circle cx="6.5" cy="5.25" r="1.5" fill="var(--rp-elevated-card-bg, #fff)" />
      <line x1="3" y1="9" x2="15" y2="9" />
      <circle cx="11.5" cy="9" r="1.5" fill="var(--rp-elevated-card-bg, #fff)" />
      <line x1="3" y1="12.75" x2="15" y2="12.75" />
      <circle cx="7.5" cy="12.75" r="1.5" fill="var(--rp-elevated-card-bg, #fff)" />
    </BaseIcon>
  );
}

export function ExitIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M7.5 3.25H4.75A1.75 1.75 0 0 0 3 5v8a1.75 1.75 0 0 0 1.75 1.75H7.5" />
      <path d="M11.25 6 14.5 9l-3.25 3" />
      <line x1="7" y1="9" x2="14" y2="9" />
    </BaseIcon>
  );
}

export function CollapseAllIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M5.5 4.5 9 7.75 12.5 4.5" />
      <path d="M5.5 13.5 9 10.25 12.5 13.5" />
    </BaseIcon>
  );
}

export function AlertTriangleIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M9 2.75 15.5 14.5H2.5L9 2.75Z" />
      <line x1="9" y1="7.25" x2="9" y2="10.5" />
      <circle cx="9" cy="12.5" r="0.65" fill="currentColor" stroke="none" />
    </BaseIcon>
  );
}

export function ArrowRightLeftIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <path d="M12.5 4.25 15.25 7 12.5 9.75" />
      <line x1="3.25" y1="7" x2="15" y2="7" />
      <path d="M5.5 8.25 2.75 11 5.5 13.75" />
      <line x1="14.75" y1="11" x2="3" y2="11" />
    </BaseIcon>
  );
}

export function CpuIcon(props: IconProps) {
  return (
    <BaseIcon {...props}>
      <rect x="4.75" y="4.75" width="8.5" height="8.5" rx="1.6" />
      <rect x="7.25" y="7.25" width="3.5" height="3.5" rx="0.6" />
      <line x1="7" y1="2.25" x2="7" y2="4.5" />
      <line x1="11" y1="2.25" x2="11" y2="4.5" />
      <line x1="7" y1="13.5" x2="7" y2="15.75" />
      <line x1="11" y1="13.5" x2="11" y2="15.75" />
      <line x1="2.25" y1="7" x2="4.5" y2="7" />
      <line x1="2.25" y1="11" x2="4.5" y2="11" />
      <line x1="13.5" y1="7" x2="15.75" y2="7" />
      <line x1="13.5" y1="11" x2="15.75" y2="11" />
    </BaseIcon>
  );
}
