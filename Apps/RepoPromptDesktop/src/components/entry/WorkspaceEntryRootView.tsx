import { useWorkbenchStore } from '../../store/workbenchStore';
import { isMacPlatform } from '../../theme/shortcuts';
import { GearIcon } from '../icons';
import { AgentOnboardingWizardView } from './AgentOnboardingWizardView';
import { WorkspaceLandingView } from './WorkspaceLandingView';

export function WorkspaceEntryRootView() {
  const entrySubTab = useWorkbenchStore((s) => s.entrySubTab);
  const setEntrySubTab = useWorkbenchStore((s) => s.setEntrySubTab);
  const openModal = useWorkbenchStore((s) => s.openModal);
  const error = useWorkbenchStore((s) => s.error);
  const clearError = useWorkbenchStore((s) => s.clearError);
  const isMac = isMacPlatform();

  return (
    <div className="rp-entry-shell">
      <header
        className={`rp-entry-titlebar ${isMac ? 'is-macos' : 'is-non-macos'}`}
        data-tauri-drag-region=""
      >
        <div className="rp-entry-titlebar-left" />

        <div className="rp-segmented" role="tablist" aria-label="Workspace Entry Navigation">
          <button
            type="button"
            role="tab"
            aria-selected={entrySubTab === 'landing'}
            className={`rp-segmented-btn ${entrySubTab === 'landing' ? 'is-active' : ''}`}
            onClick={() => setEntrySubTab('landing')}
          >
            Workspaces
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={entrySubTab === 'onboarding'}
            className={`rp-segmented-btn ${entrySubTab === 'onboarding' ? 'is-active' : ''}`}
            onClick={() => setEntrySubTab('onboarding')}
          >
            Providers &amp; Setup
          </button>
        </div>

        <div className="rp-entry-titlebar-right">
          <button
            type="button"
            className="rp-icon-btn"
            onClick={() => openModal('settings', 'overview')}
            title="Open Settings"
            aria-label="Open Settings"
          >
            <GearIcon size={15} />
          </button>
        </div>
      </header>

      {error && (
        <div className="rp-banner rp-banner-error" role="alert">
          <span>{error}</span>
          <button type="button" className="rp-btn rp-btn-ghost rp-btn-xs" onClick={clearError}>
            Dismiss
          </button>
        </div>
      )}

      <main className="rp-entry-scroll">
        {entrySubTab === 'landing' ? (
          <WorkspaceLandingView />
        ) : (
          <AgentOnboardingWizardView />
        )}
      </main>
    </div>
  );
}
