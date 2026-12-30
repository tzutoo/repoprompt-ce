import { useMemo, useState } from 'react';
import { getProviderBadge, useWorkbenchStore } from '../../store/workbenchStore';
import { usePopover } from '../chrome/usePopover';
import { CheckIcon, ChevronDownIcon, RefreshIcon, SearchIcon } from '../icons';
import { useAgentPaneStore } from './agentPaneStore';

export function ProviderModelPickerPopover() {
  const { open, setOpen, containerRef } = usePopover(false);
  const [query, setQuery] = useState('');
  const [refreshing, setRefreshing] = useState(false);

  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const activeProviderId = useWorkbenchStore((s) => s.activeProviderId);
  const activeModelId = useWorkbenchStore((s) => s.activeModelId);
  const setActiveProvider = useWorkbenchStore((s) => s.setActiveProvider);
  const getMergedProviders = useWorkbenchStore((s) => s.getMergedProviders);
  const refreshProviders = useWorkbenchStore((s) => s.refreshProviders);

  const activeModelByProvider = useAgentPaneStore((s) => s.activeModelByProvider);
  const setActiveModelForProvider = useAgentPaneStore((s) => s.setActiveModelForProvider);

  const providers = getMergedProviders();
  const currentProviderId = activeAgentSession?.summary.providerId ?? activeProviderId;
  const currentProvider = providers.find((p) => p.id === currentProviderId) ?? providers[0];
  const currentModelId =
    activeModelByProvider[currentProviderId] ??
    activeModelId ??
    currentProvider?.models[0]?.id ??
    'default';

  const currentModel =
    currentProvider?.models.find((m) => m.id === currentModelId) ?? currentProvider?.models[0];

  const filteredProviders = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return providers;
    return providers
      .map((p) => {
        const providerMatch =
          p.displayName.toLowerCase().includes(q) ||
          p.id.toLowerCase().includes(q) ||
          p.kind.toLowerCase().includes(q);
        const matchingModels = p.models.filter(
          (m) => m.displayName.toLowerCase().includes(q) || m.id.toLowerCase().includes(q),
        );
        if (providerMatch) return p;
        if (matchingModels.length > 0) return { ...p, models: matchingModels };
        return null;
      })
      .filter((p): p is NonNullable<typeof p> => p !== null);
  }, [providers, query]);

  const handleSelect = (providerId: string, modelId: string) => {
    setActiveModelForProvider(providerId, modelId);
    setActiveProvider(providerId, modelId);
    setOpen(false);
  };

  const handleRefresh = async () => {
    setRefreshing(true);
    try {
      await refreshProviders();
    } finally {
      setRefreshing(false);
    }
  };

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-composer-chip ${open ? 'is-open' : ''}`}
        onClick={() => setOpen(!open)}
        title="Select Agent Provider & Model"
        aria-expanded={open}
      >
        <span
          className={`rp-status-dot ${currentProvider?.available ? 'tone-green' : 'tone-gray'}`}
        />
        <span className="rp-composer-chip-provider">{getProviderBadge(currentProviderId)}</span>
        <span className="rp-composer-chip-sep">·</span>
        <span className="rp-composer-chip-model rp-truncate">
          {currentModel?.displayName ?? currentModelId}
        </span>
        <ChevronDownIcon size={11} />
      </button>

      {open && (
        <div
          className="rp-popover position-top align-left rp-model-picker-popover"
          role="dialog"
          aria-label="Provider and Model Picker"
        >
          <div className="rp-popover-header">
            <span className="rp-popover-title">Provider & Model</span>
            <button
              type="button"
              className="rp-tiny-icon-btn"
              onClick={() => void handleRefresh()}
              title="Refresh provider availability"
              aria-label="Refresh providers"
            >
              <RefreshIcon size={12} className={refreshing ? 'rp-spin' : undefined} />
            </button>
          </div>

          <div className="rp-model-picker-search">
            <SearchIcon size={12} />
            <input
              type="text"
              placeholder="Filter Pi, Antigravity, Codex, Claude…"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              autoFocus
            />
          </div>

          <div className="rp-popover-scroll rp-model-picker-scroll">
            {filteredProviders.map((provider) => (
              <div key={provider.id} className="rp-model-provider-group">
                <div className="rp-model-provider-head">
                  <span
                    className={`rp-status-dot ${provider.available ? 'tone-green' : 'tone-gray'}`}
                  />
                  <span className="rp-model-provider-name">{provider.displayName}</span>
                  <span className="rp-kind-chip">{provider.kind.toUpperCase()}</span>
                </div>
                <div className="rp-model-provider-status">{provider.statusDetail}</div>
                <div className="rp-model-list">
                  {provider.models.map((model) => {
                    const selected =
                      provider.id === currentProviderId && model.id === currentModelId;
                    return (
                      <button
                        key={model.id}
                        type="button"
                        className={`rp-menu-item ${selected ? 'is-current' : ''}`}
                        onClick={() => handleSelect(provider.id, model.id)}
                      >
                        <span className="rp-truncate">{model.displayName}</span>
                        {model.thoughtLevel && (
                          <span className="rp-kind-chip">{model.thoughtLevel}</span>
                        )}
                        {selected && <CheckIcon size={12} className="rp-menu-check" />}
                      </button>
                    );
                  })}
                </div>
              </div>
            ))}

            {filteredProviders.length === 0 && (
              <div className="rp-muted-note" style={{ padding: '12px 8px', textAlign: 'center' }}>
                No matching providers or models.
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
