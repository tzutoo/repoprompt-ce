import { useWorkbenchStore } from '../../store/workbenchStore';
import { CheckIcon, ShieldIcon, SparklesIcon } from '../icons';

export function AgentOnboardingWizardView() {
  const workspace = useWorkbenchStore((s) => s.workspace);
  const providerPermissions = useWorkbenchStore((s) => s.providerPermissions);
  const setProviderPermission = useWorkbenchStore((s) => s.setProviderPermission);
  const setActiveProvider = useWorkbenchStore((s) => s.setActiveProvider);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const setEntrySubTab = useWorkbenchStore((s) => s.setEntrySubTab);
  const setRootRoute = useWorkbenchStore((s) => s.setRootRoute);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);

  const providers = getMergedProviders();

  return (
    <div className="rp-entry-content rp-onboarding-content">
      <div className="rp-onboarding-header">
        <div>
          <h1 className="rp-onboarding-title">Agent Providers &amp; Fail-Closed Security</h1>
          <p className="rp-onboarding-subtitle">
            Review detected agent runtimes (including Pi Agent and Google Antigravity) and
            verify their default tool permission posture before starting sessions.
          </p>
        </div>

        <button
          type="button"
          className="rp-btn rp-btn-primary"
          onClick={() => {
            if (workspace) {
              setRootRoute('main');
            } else {
              setEntrySubTab('landing');
            }
          }}
        >
          <SparklesIcon size={14} />
          <span>{workspace ? 'Continue to RepoPrompt' : 'Choose a Workspace'}</span>
        </button>
      </div>

      {/* Fail-closed posture explanation */}
      <div className="rp-posture-banner">
        <ShieldIcon size={17} />
        <div>
          <strong>Fail-closed by default.</strong> Pi Agent defaults to{' '}
          <span className="rp-mono">MCP Only</span> (enforcing <span className="rp-mono">PiApprovalGate</span>),
          and Google Antigravity defaults to <span className="rp-mono">Auto Edit</span> with strict
          one-time ACP command approvals. Elevated full-access modes require explicit opt-in.
        </div>
      </div>

      {/* Providers grid */}
      <div className="rp-provider-wizard-grid">
        {providers.map((provider) => {
          const currentPermission =
            providerPermissions[provider.id] ?? provider.defaultPermission;
          const isSelected = activeProviderId === provider.id;

          return (
            <div
              key={provider.id}
              className={`rp-provider-wizard-card ${isSelected ? 'is-selected' : ''}`}
            >
              <div className="rp-provider-card-top">
                <div className="rp-provider-card-title-group">
                  <span
                    className={`rp-status-dot ${provider.available ? 'tone-green' : 'tone-gray'}`}
                  />
                  <span className="rp-provider-card-name">{provider.displayName}</span>
                  <span className="rp-kind-chip">{provider.kind.toUpperCase()}</span>
                </div>

                <button
                  type="button"
                  className={`rp-btn rp-btn-xs ${isSelected ? 'rp-btn-primary' : 'rp-btn-subtle'}`}
                  onClick={() => setActiveProvider(provider.id)}
                >
                  {isSelected ? (
                    <>
                      <CheckIcon size={11} />
                      <span>Default</span>
                    </>
                  ) : (
                    <span>Use Default</span>
                  )}
                </button>
              </div>

              <div className="rp-provider-card-status">{provider.statusDetail}</div>

              <label className="rp-provider-perm-row">
                <span className="rp-provider-perm-label">Permission Level</span>
                <select
                  className="rp-select rp-select-sm"
                  value={currentPermission}
                  onChange={(e) => setProviderPermission(provider.id, e.target.value)}
                >
                  {provider.permissionOptions.map((opt) => (
                    <option key={opt.id} value={opt.id}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </label>

              {provider.permissionOptions.find((o) => o.id === currentPermission)?.elevated && (
                <div className="rp-inline-warn-note">
                  Elevated mode grants unrestricted tool execution.
                </div>
              )}
            </div>
          );
        })}
      </div>
    </div>
  );
}
