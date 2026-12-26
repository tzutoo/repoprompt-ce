import {
  SubagentPermissionPolicy,
  useWorkbenchStore,
} from '../../store/workbenchStore';
import { AlertTriangleIcon, ShieldIcon } from '../icons';
import { usePopover } from '../chrome/usePopover';

export function PermissionsQuickPopover() {
  const providerPermissions = useWorkbenchStore((s) => s.providerPermissions);
  const subagentPermissionPolicy = useWorkbenchStore((s) => s.subagentPermissionPolicy);
  const setProviderPermission = useWorkbenchStore((s) => s.setProviderPermission);
  const setSubagentPermissionPolicy = useWorkbenchStore((s) => s.setSubagentPermissionPolicy);
  const resetAllPermissions = useWorkbenchStore((s) => s.resetAllPermissions);
  const openModal = useWorkbenchStore((s) => s.openModal);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);

  const { open, setOpen, containerRef } = usePopover(false);
  const providers = getMergedProviders();

  const hasElevated = providers.some((p) => {
    const cur = providerPermissions[p.id] ?? p.defaultPermission;
    return p.permissionOptions.find((o) => o.id === cur)?.elevated;
  });

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-roots-action-btn ${open ? 'is-open' : ''} ${hasElevated ? 'has-warning' : ''}`}
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
        aria-haspopup="dialog"
        title="Provider Tool Permissions (Fail-Closed)"
      >
        <ShieldIcon size={13} />
        <span>Permissions</span>
      </button>

      {open && (
        <div
          className="rp-popover rp-permissions-popover align-left position-top"
          role="dialog"
          aria-label="Agent Permissions"
        >
          <div className="rp-popover-header">
            <span className="rp-popover-title">Agent Permissions</span>
            <button
              type="button"
              className="rp-btn rp-btn-ghost rp-btn-xs"
              onClick={() => resetAllPermissions()}
              title="Reset all providers to fail-closed defaults"
            >
              Reset Defaults
            </button>
          </div>

          <div className="rp-popover-scroll">
            {hasElevated && (
              <div className="rp-inline-warn-banner">
                <AlertTriangleIcon size={13} />
                <span>
                  Elevated mode enabled on one or more providers. Revoking Antigravity Yolo or Pi
                  Full Access enforces fail-closed gating immediately.
                </span>
              </div>
            )}

            <div className="rp-perm-list">
              {providers.map((provider) => {
                const current = providerPermissions[provider.id] ?? provider.defaultPermission;
                const activeOpt = provider.permissionOptions.find((o) => o.id === current);

                return (
                  <div key={provider.id} className="rp-perm-row">
                    <div className="rp-perm-row-info">
                      <span className="rp-perm-provider-name">{provider.displayName}</span>
                      <span className="rp-perm-provider-desc">
                        {activeOpt?.description ?? provider.statusDetail}
                      </span>
                    </div>
                    <select
                      className={`rp-select rp-select-xs ${activeOpt?.elevated ? 'is-elevated' : ''}`}
                      value={current}
                      aria-label={`${provider.displayName} permission level`}
                      onChange={(e) => setProviderPermission(provider.id, e.target.value)}
                    >
                      {provider.permissionOptions.map((opt) => (
                        <option key={opt.id} value={opt.id}>
                          {opt.label}
                        </option>
                      ))}
                    </select>
                  </div>
                );
              })}
            </div>

            <div className="rp-popover-section">
              <label className="rp-perm-row">
                <div className="rp-perm-row-info">
                  <span className="rp-perm-provider-name">Subagent Policy</span>
                  <span className="rp-perm-provider-desc">
                    Global ceiling applied to spawned sub-agent threads
                  </span>
                </div>
                <select
                  className="rp-select rp-select-xs"
                  value={subagentPermissionPolicy}
                  onChange={(e) =>
                    setSubagentPermissionPolicy(e.target.value as SubagentPermissionPolicy)
                  }
                >
                  <option value="mcpOnly">MCP Only</option>
                  <option value="readOnly">Read Only</option>
                  <option value="inherit">Inherit Parent</option>
                </select>
              </label>
            </div>
          </div>

          <div className="rp-popover-footer">
            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-full rp-btn-sm"
              onClick={() => {
                setOpen(false);
                openModal('settings', 'agentPermissions');
              }}
            >
              Open Security Matrix in Settings...
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
