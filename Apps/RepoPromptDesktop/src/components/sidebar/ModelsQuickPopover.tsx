import { useWorkbenchStore } from '../../store/workbenchStore';
import { CheckIcon, CpuIcon, RefreshIcon } from '../icons';
import { usePopover } from '../chrome/usePopover';

export function ModelsQuickPopover() {
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const activeModelId = useWorkbenchStore((s) => s.activeModelId);
  const setActiveProvider = useWorkbenchStore((s) => s.setActiveProvider);
  const connect = useWorkbenchStore((s) => s.connect);
  const openModal = useWorkbenchStore((s) => s.openModal);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);

  const { open, setOpen, containerRef } = usePopover(false);
  const providers = getMergedProviders();

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-roots-action-btn ${open ? 'is-open' : ''}`}
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
        aria-haspopup="dialog"
        title="Quick Provider & Model Catalog"
      >
        <CpuIcon size={13} />
        <span>Models</span>
      </button>

      {open && (
        <div
          className="rp-popover rp-models-popover align-left position-top"
          role="dialog"
          aria-label="Agent Models"
        >
          <div className="rp-popover-header">
            <span className="rp-popover-title">Agent Models</span>
            <button
              type="button"
              className="rp-icon-btn rp-icon-btn-sm"
              onClick={() => void connect()}
              title="Refresh provider detection"
              aria-label="Refresh providers"
            >
              <RefreshIcon size={12} />
            </button>
          </div>

          <div className="rp-popover-scroll">
            {providers.map((provider) => {
              const isSelectedProvider = provider.id === activeProviderId;
              return (
                <div key={provider.id} className="rp-model-group">
                  <div className="rp-model-group-header">
                    <span
                      className={`rp-status-dot ${provider.available ? 'tone-green' : 'tone-gray'}`}
                    />
                    <span className="rp-model-group-name">{provider.displayName}</span>
                    <span className="rp-kind-chip">{provider.kind.toUpperCase()}</span>
                  </div>

                  <div className="rp-model-group-status">{provider.statusDetail}</div>

                  <div className="rp-model-options">
                    {provider.models.map((model) => {
                      const selected = isSelectedProvider && activeModelId === model.id;
                      return (
                        <button
                          key={model.id}
                          type="button"
                          className={`rp-menu-item ${selected ? 'is-current' : ''}`}
                          onClick={() => {
                            setActiveProvider(provider.id, model.id);
                            setOpen(false);
                          }}
                        >
                          <span className="rp-truncate">{model.displayName}</span>
                          {selected && <CheckIcon size={12} className="rp-menu-check" />}
                        </button>
                      );
                    })}
                  </div>
                </div>
              );
            })}
          </div>

          <div className="rp-popover-footer">
            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-full rp-btn-sm"
              onClick={() => {
                setOpen(false);
                openModal('settings', 'agentModels');
              }}
            >
              Manage Models in Settings...
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
