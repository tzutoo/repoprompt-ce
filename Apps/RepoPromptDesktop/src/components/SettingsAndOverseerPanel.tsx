import { useState } from 'react';
import { useWorkbenchStore } from '../store/workbenchStore';

export function SettingsAndOverseerPanel() {
  const {
    hello,
    settings,
    credentials,
    agentSessions,
    overseerLinks,
    updateSettings,
    setCredential,
    deleteCredential,
    createOverseerLink,
    revokeOverseerLink,
  } = useWorkbenchStore();

  const [credDrafts, setCredDrafts] = useState<Record<string, string>>({});
  const [overseerId, setOverseerId] = useState('');
  const [targetId, setTargetId] = useState('');

  const handleSaveCred = async (id: string) => {
    const val = credDrafts[id]?.trim();
    if (!val) return;
    await setCredential(id, val);
    setCredDrafts((prev) => ({ ...prev, [id]: '' }));
  };

  const handleLink = async () => {
    if (!overseerId || !targetId || overseerId === targetId) return;
    await createOverseerLink(overseerId, targetSessionIdOrEmpty(targetId));
  };

  function targetSessionIdOrEmpty(id: string): string {
    return id;
  }

  return (
    <div className="settings-grid">
      <section className="settings-card">
        <h3>Daemon &amp; General Preferences</h3>
        {hello && (
          <div className="settings-meta">
            <span>Platform: {hello.platform}</span>
            <span>Build: {hello.daemonBuildVersion}</span>
            <span>Protocol: v{hello.protocolVersion}</span>
            <span>Active runs: {hello.activeRunCount}</span>
          </div>
        )}
        <label className="settings-row">
          <span>Default Context Export Format</span>
          <select
            value={settings.defaultExportFormat}
            onChange={(e) =>
              void updateSettings({ defaultExportFormat: e.target.value as 'xml' | 'markdown' })
            }
          >
            <option value="xml">XML</option>
            <option value="markdown">Markdown</option>
          </select>
        </label>
        <label className="settings-row">
          <span>Auto-approve read-only workspace inspection</span>
          <input
            type="checkbox"
            checked={settings.autoApproveSafeReads}
            onChange={(e) => void updateSettings({ autoApproveSafeReads: e.target.checked })}
          />
        </label>
        <label className="settings-row">
          <span>Keep local MCP daemon running in background</span>
          <input
            type="checkbox"
            checked={settings.backgroundDaemonMode}
            onChange={(e) => void updateSettings({ backgroundDaemonMode: e.target.checked })}
          />
        </label>
      </section>

      <section className="settings-card">
        <h3>Provider Credentials (Keyring / Session)</h3>
        {credentials.map((cred) => (
          <div key={cred.id} className="cred-row">
            <div>
              <strong>{cred.label}</strong>
              <div className="match-preview">
                {cred.configured ? `Configured (${cred.source})` : 'Not configured'}
              </div>
            </div>
            <div className="cred-actions">
              <input
                type="password"
                placeholder="Paste key..."
                value={credDrafts[cred.id] ?? ''}
                onChange={(e) => setCredDrafts((prev) => ({ ...prev, [cred.id]: e.target.value }))}
              />
              <button type="button" onClick={() => void handleSaveCred(cred.id)}>
                Save
              </button>
              {cred.configured && (
                <button type="button" onClick={() => void deleteCredential(cred.id)}>
                  Clear
                </button>
              )}
            </div>
          </div>
        ))}
      </section>

      <section className="settings-card">
        <h3>Cross-Session Overseer Links</h3>
        <div className="overseer-form">
          <select value={overseerId} onChange={(e) => setOverseerId(e.target.value)}>
            <option value="">Select overseer session...</option>
            {agentSessions.map((s) => (
              <option key={s.id} value={s.id}>
                {s.title} ({s.id})
              </option>
            ))}
          </select>
          <select value={targetId} onChange={(e) => setTargetId(e.target.value)}>
            <option value="">Select target session...</option>
            {agentSessions.map((s) => (
              <option key={s.id} value={s.id}>
                {s.title} ({s.id})
              </option>
            ))}
          </select>
          <button
            type="button"
            onClick={() => void handleLink()}
            disabled={!overseerId || !targetId || overseerId === targetId}
          >
            Create Link
          </button>
        </div>

        <ul className="file-list">
          {overseerLinks.map((link) => (
            <li key={link.id} className="cred-row">
              <span>
                {link.overseerSessionId} → {link.targetSessionId} ({link.active ? 'active' : 'revoked'})
              </span>
              {link.active && (
                <button type="button" onClick={() => void revokeOverseerLink(link.id)}>
                  Revoke
                </button>
              )}
            </li>
          ))}
          {overseerLinks.length === 0 && (
            <li className="empty-state">No cross-session overseer links yet.</li>
          )}
        </ul>
      </section>
    </div>
  );
}
