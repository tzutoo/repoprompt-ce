import { useEffect, useState } from 'react';
import { getProviderBadge, useWorkbenchStore } from '../../store/workbenchStore';
import { usePopover } from '../chrome/usePopover';
import { EyeIcon, PlusIcon, TrashIcon, XMarkIcon } from '../icons';
import { BellOffIcon, ZapIcon } from './agentIcons';
import { useAgentPaneStore } from './agentPaneStore';

/**
 * 500x430px Monitor / Overseer Popover (§5.4) wired directly to
 * workbenchStore.overseerLinks / createOverseerLink / revokeOverseerLink.
 */
export function OverseerMonitorPopover() {
  const { open, setOpen, containerRef } = usePopover(false);
  const monitorPopoverOpen = useWorkbenchStore((s) => s.monitorPopoverOpen);
  const setMonitorPopoverOpen = useWorkbenchStore((s) => s.setMonitorPopoverOpen);

  const agentSessions = useWorkbenchStore((s) => s.agentSessions);
  const activeAgentSession = useWorkbenchStore((s) => s.activeAgentSession);
  const overseerLinks = useWorkbenchStore((s) => s.overseerLinks);
  const createOverseerLink = useWorkbenchStore((s) => s.createOverseerLink);
  const revokeOverseerLink = useWorkbenchStore((s) => s.revokeOverseerLink);
  const getEffectiveSessionTitle = useWorkbenchStore((s) => s.getEffectiveSessionTitle);
  const selectAgentSession = useWorkbenchStore((s) => s.selectAgentSession);

  const overseerAutoWakeEnabled = useAgentPaneStore((s) => s.overseerAutoWakeEnabled);
  const overseerSnoozedUntilISO = useAgentPaneStore((s) => s.overseerSnoozedUntilISO);
  const overseerLastWakeISO = useAgentPaneStore((s) => s.overseerLastWakeISO);
  const setOverseerAutoWake = useAgentPaneStore((s) => s.setOverseerAutoWake);
  const snoozeOverseerMinutes = useAgentPaneStore((s) => s.snoozeOverseerMinutes);
  const triggerOverseerWakeNow = useAgentPaneStore((s) => s.triggerOverseerWakeNow);

  const [overseerId, setOverseerId] = useState('');
  const [targetId, setTargetId] = useState('');
  const [busy, setBusy] = useState(false);

  // Sync external store trigger (e.g. if monitorPopoverOpen is toggled)
  useEffect(() => {
    if (monitorPopoverOpen !== open) {
      setOpen(monitorPopoverOpen);
    }
  }, [monitorPopoverOpen]);

  const handleToggle = (next: boolean) => {
    setOpen(next);
    setMonitorPopoverOpen(next);
  };

  useEffect(() => {
    if (!open && monitorPopoverOpen) {
      setMonitorPopoverOpen(false);
    }
  }, [open, monitorPopoverOpen, setMonitorPopoverOpen]);

  // Pre-populate overseer dropdown with active session
  useEffect(() => {
    if (!overseerId && activeAgentSession) {
      setOverseerId(activeAgentSession.summary.id);
    }
  }, [activeAgentSession, overseerId]);

  const activeLinks = overseerLinks.filter((l) => l.active);
  const activeSessionId = activeAgentSession?.summary.id;
  const activeCount = activeSessionId
    ? activeLinks.filter(
        (l) => l.overseerSessionId === activeSessionId || l.targetSessionId === activeSessionId,
      ).length
    : activeLinks.length;

  const sessionMap = new Map(agentSessions.map((s) => [s.id, s]));
  const sessionLabel = (id: string) => {
    const found = sessionMap.get(id);
    if (!found) return id.slice(0, 10);
    return `${getEffectiveSessionTitle(found)} (${getProviderBadge(found.providerId)})`;
  };

  const isSnoozed =
    overseerSnoozedUntilISO !== null &&
    new Date(overseerSnoozedUntilISO).getTime() > Date.now();

  const handleCreate = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!overseerId || !targetId || overseerId === targetId) return;
    setBusy(true);
    try {
      await createOverseerLink(overseerId, targetId);
      setTargetId('');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="rp-popover-anchor" ref={containerRef}>
      <button
        type="button"
        className={`rp-status-pill is-interactive ${activeCount > 0 || open ? 'is-active' : ''}`}
        onClick={() => handleToggle(!open)}
        title="Overseer & Cross-Session Monitor"
        aria-expanded={open}
      >
        <EyeIcon size={12} />
        <span>Monitor</span>
        {activeCount > 0 && <span className="rp-pill-badge">{activeCount}</span>}
      </button>

      {open && (
        <div
          className="rp-popover position-top align-left rp-monitor-popover"
          role="dialog"
          aria-label="Overseer Monitor"
        >
          <div className="rp-popover-header">
            <div className="rp-popover-title-row">
              <EyeIcon size={14} />
              <span className="rp-popover-title">Overseer Monitor</span>
              <span className="rp-pill-badge">{activeLinks.length} active</span>
            </div>
            <button
              type="button"
              className="rp-tiny-icon-btn"
              onClick={() => handleToggle(false)}
              aria-label="Close Monitor Popover"
            >
              <XMarkIcon size={12} />
            </button>
          </div>

          <div className="rp-monitor-body">
            {/* Auto-wake & Snooze Controls */}
            <div className="rp-monitor-controls-card">
              <div className="rp-monitor-row">
                <div>
                  <div className="rp-monitor-row-title">Auto-Wake Oversight</div>
                  <div className="rp-muted-note">
                    {isSnoozed
                      ? `Snoozed until ${new Date(overseerSnoozedUntilISO!).toLocaleTimeString([], {
                          hour: '2-digit',
                          minute: '2-digit',
                        })} (suppresses admission, never delivery)`
                      : overseerAutoWakeEnabled
                        ? 'Active · wakes overseer when supervised target settles'
                        : 'Paused · manual wake only'}
                  </div>
                </div>
                <label className="rp-switch" aria-label="Toggle Auto-Wake">
                  <input
                    type="checkbox"
                    checked={overseerAutoWakeEnabled}
                    onChange={(e) => setOverseerAutoWake(e.target.checked)}
                  />
                  <span className="rp-switch-track" />
                </label>
              </div>

              <div className="rp-monitor-snooze-row">
                <div className="rp-btn-row">
                  <button
                    type="button"
                    className="rp-btn rp-btn-subtle rp-btn-xs"
                    onClick={() => snoozeOverseerMinutes(15)}
                  >
                    <BellOffIcon size={11} />
                    <span>Snooze 15m</span>
                  </button>
                  <button
                    type="button"
                    className="rp-btn rp-btn-subtle rp-btn-xs"
                    onClick={() => snoozeOverseerMinutes(60)}
                  >
                    <span>1h</span>
                  </button>
                  {isSnoozed && (
                    <button
                      type="button"
                      className="rp-btn rp-btn-ghost rp-btn-xs"
                      onClick={() => snoozeOverseerMinutes(null)}
                    >
                      Resume
                    </button>
                  )}
                </div>

                <button
                  type="button"
                  className="rp-btn rp-btn-primary rp-btn-xs"
                  onClick={triggerOverseerWakeNow}
                >
                  <ZapIcon size={11} />
                  <span>Wake Now</span>
                </button>
              </div>
              {overseerLastWakeISO && (
                <div className="rp-muted-note">
                  Last manual wake:{' '}
                  {new Date(overseerLastWakeISO).toLocaleTimeString([], {
                    hour: '2-digit',
                    minute: '2-digit',
                    second: '2-digit',
                  })}
                </div>
              )}
            </div>

            {/* Attach New Overseer Link */}
            <form className="rp-monitor-attach-form" onSubmit={(e) => void handleCreate(e)}>
              <div className="rp-section-caption">
                <span>Attach Overseer Link</span>
              </div>
              <div className="rp-monitor-select-grid">
                <select
                  className="rp-select rp-select-sm"
                  value={overseerId}
                  onChange={(e) => setOverseerId(e.target.value)}
                  aria-label="Overseer session"
                >
                  <option value="">Select Overseer…</option>
                  {agentSessions.map((s) => (
                    <option key={s.id} value={s.id}>
                      {getEffectiveSessionTitle(s)} ({getProviderBadge(s.providerId)})
                    </option>
                  ))}
                </select>
                <select
                  className="rp-select rp-select-sm"
                  value={targetId}
                  onChange={(e) => setTargetId(e.target.value)}
                  aria-label="Supervised target session"
                >
                  <option value="">Select Target…</option>
                  {agentSessions
                    .filter((s) => s.id !== overseerId)
                    .map((s) => (
                      <option key={s.id} value={s.id}>
                        {getEffectiveSessionTitle(s)} ({getProviderBadge(s.providerId)})
                      </option>
                    ))}
                </select>
                <button
                  type="submit"
                  className="rp-btn rp-btn-primary rp-btn-sm"
                  disabled={busy || !overseerId || !targetId || overseerId === targetId}
                >
                  <PlusIcon size={12} />
                  <span>Link</span>
                </button>
              </div>
            </form>

            {/* Active Watch Targets */}
            <div className="rp-monitor-links-section">
              <div className="rp-section-caption">
                <span>Active Watch Links</span>
                <span className="rp-pill-badge">{overseerLinks.length}</span>
              </div>

              {overseerLinks.length === 0 ? (
                <div className="rp-monitor-empty">
                  No overseer links configured. Pair an Overseer session with a target session above
                  to monitor progress and receive wake notifications.
                </div>
              ) : (
                <ul className="rp-monitor-links-list">
                  {overseerLinks.map((link) => (
                    <li key={link.id} className={`rp-monitor-link-row ${link.active ? '' : 'is-revoked'}`}>
                      <div className="rp-monitor-link-meta">
                        <span
                          className={`rp-status-dot ${link.active ? 'tone-green' : 'tone-gray'}`}
                        />
                        <div className="rp-monitor-link-names">
                          <button
                            type="button"
                            className="rp-monitor-session-btn rp-truncate"
                            onClick={() => void selectAgentSession(link.overseerSessionId)}
                          >
                            {sessionLabel(link.overseerSessionId)}
                          </button>
                          <span className="rp-muted">watching</span>
                          <button
                            type="button"
                            className="rp-monitor-session-btn rp-truncate"
                            onClick={() => void selectAgentSession(link.targetSessionId)}
                          >
                            {sessionLabel(link.targetSessionId)}
                          </button>
                        </div>
                      </div>
                      {link.active ? (
                        <button
                          type="button"
                          className="rp-tiny-icon-btn is-danger"
                          title="Revoke overseer link"
                          onClick={() => void revokeOverseerLink(link.id)}
                        >
                          <TrashIcon size={12} />
                        </button>
                      ) : (
                        <span className="rp-kind-chip">REVOKED</span>
                      )}
                    </li>
                  ))}
                </ul>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
