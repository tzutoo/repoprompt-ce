import { useWorkbenchStore } from '../../store/workbenchStore';
import {
  WORKSPACE_COLORS,
  getWorkspaceColor,
  resolveWorkspaceColorCssVar,
} from '../../theme/workspaceColors';
import { CheckIcon, XMarkIcon } from '../icons';
import { usePopover } from './usePopover';

interface WorkspaceStickerPopoverProps {
  compact?: boolean;
  align?: 'left' | 'right';
}

export function WorkspaceStickerPopover({
  compact = false,
  align = 'left',
}: WorkspaceStickerPopoverProps) {
  const workspace = useWorkbenchStore((s) => s.workspace);
  const workspaceColorId = useWorkbenchStore((s) => s.workspaceColorId);
  const setWorkspaceColor = useWorkbenchStore((s) => s.setWorkspaceColor);

  const { open, setOpen, containerRef } = usePopover(false);
  const activeSwatch = getWorkspaceColor(workspaceColorId);
  const dotColor = resolveWorkspaceColorCssVar(workspaceColorId);
  const label = workspace?.name ?? 'Workspace';

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-sticker-btn ${compact ? 'is-compact' : ''} ${open ? 'is-open' : ''}`}
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
        aria-haspopup="dialog"
        title={`Workspace: ${label}${activeSwatch ? ` (${activeSwatch.label})` : ''}`}
      >
        <span
          className={`rp-ws-dot ${dotColor ? '' : 'is-none'}`}
          style={dotColor ? { backgroundColor: dotColor } : undefined}
        />
        <span className="rp-sticker-label">{label}</span>
      </button>

      {open && (
        <div
          className={`rp-popover rp-sticker-popover ${align === 'right' ? 'align-right' : 'align-left'}`}
          role="dialog"
          aria-label="Workspace Color"
        >
          <div className="rp-popover-header">
            <span className="rp-popover-title">Workspace Color</span>
            <span className="rp-popover-subtitle">
              {activeSwatch ? activeSwatch.label : 'None'}
            </span>
          </div>

          <div className="rp-swatch-grid" role="listbox" aria-label="Workspace color palette">
            <button
              type="button"
              role="option"
              aria-selected={workspaceColorId === null}
              className={`rp-swatch-btn is-none ${workspaceColorId === null ? 'is-selected' : ''}`}
              onClick={() => {
                setWorkspaceColor(null);
                setOpen(false);
              }}
              title="None"
            >
              <XMarkIcon size={11} />
            </button>

            {WORKSPACE_COLORS.map((swatch) => {
              const selected = workspaceColorId === swatch.id;
              return (
                <button
                  key={swatch.id}
                  type="button"
                  role="option"
                  aria-selected={selected}
                  className={`rp-swatch-btn ${selected ? 'is-selected' : ''}`}
                  style={{ backgroundColor: `var(--rp-ws-color-${swatch.id})` }}
                  onClick={() => {
                    setWorkspaceColor(swatch.id);
                    setOpen(false);
                  }}
                  title={swatch.label}
                  aria-label={`Workspace color: ${swatch.label}`}
                >
                  {selected && <CheckIcon size={11} strokeWidth={2.3} />}
                </button>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
}
