import { useState } from 'react';
import { useWorkbenchStore } from '../store/workbenchStore';

export function AgentModePanel() {
  const {
    hello,
    agentSessions,
    activeAgentSession,
    overseerLinks,
    createAgentSession,
    selectAgentSession,
    sendAgentMessage,
    stopActiveAgentSession,
  } = useWorkbenchStore();

  const providers = hello?.providers ?? [];
  const [selectedProvider, setSelectedProvider] = useState(providers[0]?.id ?? 'codex');
  const [sessionTitle, setSessionTitle] = useState('');
  const [messageText, setMessageText] = useState('');

  const handleCreate = async () => {
    await createAgentSession(selectedProvider, sessionTitle.trim() || undefined);
    setSessionTitle('');
  };

  const handleSend = async () => {
    if (!messageText.trim()) return;
    const text = messageText;
    setMessageText('');
    await sendAgentMessage(text);
  };

  const activeSessionLinks = activeAgentSession
    ? overseerLinks.filter(
        (l) =>
          l.active &&
          (l.overseerSessionId === activeAgentSession.summary.id ||
            l.targetSessionId === activeAgentSession.summary.id),
      )
    : [];

  return (
    <div className="agent-layout">
      <aside className="pane pane-left">
        <div className="pane-header">
          <span>Agent Sessions ({agentSessions.length})</span>
        </div>
        <div className="agent-new-form">
          <select value={selectedProvider} onChange={(e) => setSelectedProvider(e.target.value)}>
            {providers.length > 0 ? (
              providers.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.displayName} ({p.available ? 'ready' : 'unconfigured'})
                </option>
              ))
            ) : (
              <option value="codex">Codex</option>
            )}
          </select>
          <input
            type="text"
            placeholder="Optional session title..."
            value={sessionTitle}
            onChange={(e) => setSessionTitle(e.target.value)}
          />
          <button type="button" onClick={() => void handleCreate()}>
            New Session
          </button>
        </div>
        <ul className="file-list">
          {agentSessions.map((session) => (
            <li
              key={session.id}
              className={activeAgentSession?.summary.id === session.id ? 'active' : ''}
            >
              <button
                type="button"
                className="file-item"
                onClick={() => void selectAgentSession(session.id)}
              >
                <span className="file-name">{session.title}</span>
                <span className="token-badge">
                  {session.providerId} • {session.status}
                </span>
              </button>
            </li>
          ))}
          {agentSessions.length === 0 && (
            <li className="empty-state">Create an Agent Mode session to start.</li>
          )}
        </ul>
      </aside>

      <section className="pane agent-transcript-pane">
        <div className="pane-header">
          <span>
            {activeAgentSession
              ? `${activeAgentSession.summary.title} (${activeAgentSession.summary.providerId})`
              : 'Transcript'}
          </span>
          {activeAgentSession && (
            <div className="export-controls">
              {activeSessionLinks.length > 0 && (
                <span className="pill pill-ok">{activeSessionLinks.length} overseer link(s)</span>
              )}
              <button type="button" onClick={() => void stopActiveAgentSession()}>
                Stop
              </button>
            </div>
          )}
        </div>

        <div className="transcript-list">
          {activeAgentSession ? (
            activeAgentSession.messages.length > 0 ? (
              activeAgentSession.messages.map((msg) => (
                <div key={msg.id} className={`transcript-msg role-${msg.role}`}>
                  <div className="transcript-role">{msg.role}</div>
                  <div className="transcript-body">{msg.text}</div>
                </div>
              ))
            ) : (
              <div className="empty-state">Send a message to start this session.</div>
            )
          ) : (
            <div className="empty-state">Select or create an Agent session.</div>
          )}
        </div>

        <div className="agent-composer">
          <textarea
            placeholder="Message agent..."
            value={messageText}
            onChange={(e) => setMessageText(e.target.value)}
            disabled={!activeAgentSession}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) {
                e.preventDefault();
                void handleSend();
              }
            }}
          />
          <button
            type="button"
            onClick={() => void handleSend()}
            disabled={!activeAgentSession || !messageText.trim()}
          >
            Send
          </button>
        </div>
      </section>
    </div>
  );
}
