import { useEffect, useState } from 'react';
import { open as openDialog } from '@tauri-apps/plugin-dialog';
import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { useWorkbenchStore } from './store/workbenchStore';
import { CodeMirrorViewer } from './components/CodeMirrorViewer';
import { MermaidPreview } from './components/MermaidPreview';
import { AgentModePanel } from './components/AgentModePanel';
import { SettingsAndOverseerPanel } from './components/SettingsAndOverseerPanel';

export function App() {
  const {
    connected,
    error,
    hello,
    workspace,
    tree,
    searchQuery,
    searchMode,
    searchMatches,
    activeFilePath,
    activeFileContent,
    selectedPaths,
    promptText,
    exportFormat,
    lastExport,
    vcsStatus,
    connect,
    openWorkspace,
    runSearch,
    openFile,
    toggleSelectFile,
    updatePrompt,
    setExportFormat,
    selectedEstimatedTokens,
  } = useWorkbenchStore();

  const [pathInput, setPathInput] = useState('');
  const [activeView, setActiveView] = useState<'context' | 'agent' | 'settings'>('context');
  const [viewerTab, setViewerTab] = useState<'code' | 'mermaid'>('code');
  const [copyFeedback, setCopyFeedback] = useState<string | null>(null);

  useEffect(() => {
    void connect();
  }, [connect]);

  const handleBrowseWorkspace = async () => {
    try {
      const selected = await openDialog({ directory: true, multiple: false });
      if (typeof selected === 'string' && selected) {
        setPathInput(selected);
        await openWorkspace(selected);
      }
    } catch {
      // Fallback when running outside Tauri webview (e.g. Vite browser dev)
    }
  };

  const handleCopyExport = async () => {
    if (!lastExport?.renderedText) return;
    try {
      await writeText(lastExport.renderedText);
    } catch {
      await navigator.clipboard?.writeText(lastExport.renderedText);
    }
    setCopyFeedback(`Copied ${lastExport.totalEstimatedTokens.toLocaleString()} est. tokens`);
    setTimeout(() => setCopyFeedback(null), 2000);
  };

  const selectedSet = new Set(selectedPaths);
  const availableProviders = hello?.providers.filter((p) => p.available).length ?? 0;

  return (
    <div className="workbench">
      <header className="topbar">
        <div className="brand">
          <strong>RepoPrompt CE</strong>
          <nav className="tab-group" aria-label="Workspace Mode">
            <button
              type="button"
              className={activeView === 'context' ? 'active' : ''}
              onClick={() => setActiveView('context')}
            >
              Context
            </button>
            <button
              type="button"
              className={activeView === 'agent' ? 'active' : ''}
              onClick={() => setActiveView('agent')}
            >
              Agent Mode
            </button>
            <button
              type="button"
              className={activeView === 'settings' ? 'active' : ''}
              onClick={() => setActiveView('settings')}
            >
              Settings &amp; Overseer
            </button>
          </nav>
          <span className={`pill ${connected ? 'pill-ok' : 'pill-warn'}`}>
            {connected && hello
              ? `Daemon ${hello.platform} • PID ${hello.pid} • ${availableProviders} providers`
              : 'Connecting to daemon...'}
          </span>
          {vcsStatus?.isGitRepo && (
            <span className="pill">
              git: {vcsStatus.branch ?? 'detached'} ({vcsStatus.clean ? 'clean' : `${vcsStatus.entries.length} changed`})
            </span>
          )}
        </div>
        <div className="workspace-controls">
          <input
            type="text"
            placeholder="Workspace directory path..."
            value={pathInput}
            onChange={(e) => setPathInput(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && pathInput.trim()) void openWorkspace(pathInput.trim());
            }}
          />
          <button type="button" onClick={() => pathInput.trim() && void openWorkspace(pathInput.trim())}>
            Open
          </button>
          <button type="button" onClick={() => void handleBrowseWorkspace()}>
            Browse...
          </button>
        </div>
      </header>

      {error && <div className="error-banner">{error}</div>}

      {activeView === 'agent' ? (
        <AgentModePanel />
      ) : activeView === 'settings' ? (
        <SettingsAndOverseerPanel />
      ) : (
      <main className="panes">
        <aside className="pane pane-left">
          <div className="pane-header">
            <span>Files ({tree.filter((t) => !t.isDirectory).length})</span>
            <select
              value={searchMode}
              onChange={(e) => void runSearch(searchQuery, e.target.value as 'path' | 'content' | 'both')}
            >
              <option value="both">Path + Content</option>
              <option value="path">Path</option>
              <option value="content">Content</option>
            </select>
          </div>
          <div className="search-box">
            <input
              type="search"
              placeholder="Search files or content..."
              value={searchQuery}
              onChange={(e) => void runSearch(e.target.value)}
            />
          </div>

          {searchQuery.trim() ? (
            <ul className="file-list">
              {searchMatches.map((match, idx) => (
                <li key={`${match.relativePath}-${match.lineNumber ?? 'p'}-${idx}`}>
                  <button
                    type="button"
                    className="file-item"
                    onClick={() => void openFile(match.relativePath)}
                  >
                    <span className="file-name">
                      {match.relativePath}
                      {match.lineNumber ? `:${match.lineNumber}` : ''}
                    </span>
                    <span className="match-preview">{match.preview}</span>
                  </button>
                </li>
              ))}
              {searchMatches.length === 0 && <li className="empty-state">No search matches.</li>}
            </ul>
          ) : (
            <ul className="file-list">
              {tree.map((entry) => (
                <li
                  key={entry.relativePath}
                  className={activeFilePath === entry.relativePath ? 'active' : ''}
                >
                  {!entry.isDirectory ? (
                    <div className="file-row">
                      <input
                        type="checkbox"
                        checked={selectedSet.has(entry.relativePath)}
                        onChange={() => void toggleSelectFile(entry.relativePath)}
                        aria-label={`Select ${entry.relativePath}`}
                      />
                      <button
                        type="button"
                        className="file-item"
                        onClick={() => void openFile(entry.relativePath)}
                      >
                        <span className="file-name">{entry.relativePath}</span>
                        <span className="token-badge">~{entry.estimatedTokens}t</span>
                      </button>
                    </div>
                  ) : (
                    <div className="dir-row">{entry.relativePath}/</div>
                  )}
                </li>
              ))}
              {!workspace && <li className="empty-state">Open a workspace to explore files.</li>}
            </ul>
          )}
        </aside>

        <section className="pane pane-center">
          <div className="pane-header">
            <span>{activeFilePath ?? 'File Preview'}</span>
            <div className="tab-group">
              <button
                type="button"
                className={viewerTab === 'code' ? 'active' : ''}
                onClick={() => setViewerTab('code')}
              >
                Code
              </button>
              <button
                type="button"
                className={viewerTab === 'mermaid' ? 'active' : ''}
                onClick={() => setViewerTab('mermaid')}
              >
                Mermaid
              </button>
            </div>
          </div>
          <div className="viewer-body">
            {activeFilePath ? (
              viewerTab === 'code' ? (
                <CodeMirrorViewer filePath={activeFilePath} content={activeFileContent} />
              ) : (
                <MermaidPreview
                  source={activeFileContent}
                  isRawMermaid={activeFilePath.toLowerCase().endsWith('.mmd')}
                />
              )
            ) : (
              <div className="empty-state">Select a file from the workspace tree to inspect it.</div>
            )}
          </div>
        </section>

        <aside className="pane pane-right">
          <div className="pane-header">
            <span>Prompt &amp; Selection ({selectedPaths.length} files • ~{selectedEstimatedTokens()}t)</span>
            <div className="export-controls">
              <select
                value={exportFormat}
                onChange={(e) => void setExportFormat(e.target.value as 'xml' | 'markdown')}
              >
                <option value="xml">XML</option>
                <option value="markdown">Markdown</option>
              </select>
              <button type="button" onClick={() => void handleCopyExport()} disabled={!lastExport}>
                Copy Context
              </button>
            </div>
          </div>
          {copyFeedback && <div className="copy-toast">{copyFeedback}</div>}
          <textarea
            className="prompt-editor"
            placeholder="Write instructions for your prompt..."
            value={promptText}
            onChange={(e) => void updatePrompt(e.target.value)}
          />
          <div className="pane-subheader">
            Export Preview ({lastExport?.totalEstimatedTokens ?? 0} est. tokens)
          </div>
          <pre className="export-preview">{lastExport?.renderedText ?? ''}</pre>
        </aside>
      </main>
      )}
    </div>
  );
}
