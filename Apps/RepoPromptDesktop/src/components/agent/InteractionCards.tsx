import { useEffect, useState } from 'react';
import {
  AlertTriangleIcon,
  CheckIcon,
  GitBranchIcon,
  GitMergeIcon,
  LockIcon,
  ServerRackIcon,
  ShieldIcon,
  TerminalIcon,
  XMarkIcon,
} from '../icons';
import { ChatQuestionIcon, ClockIcon, FileDiffIcon } from './agentIcons';
import {
  AgentInteractionDecision,
  AgentInteractionRequest,
} from './agentModels';
import { UnifiedDiffView } from './UnifiedDiffView';

function useCountdownSeconds(timeoutSeconds?: number): number | null {
  const [remaining, setRemaining] = useState<number | null>(
    typeof timeoutSeconds === 'number' && timeoutSeconds > 0 ? timeoutSeconds : null,
  );

  useEffect(() => {
    if (remaining === null || remaining <= 0) return;
    const timer = setInterval(() => {
      setRemaining((prev) => (prev !== null && prev > 0 ? prev - 1 : 0));
    }, 1000);
    return () => clearInterval(timer);
  }, [remaining !== null && remaining > 0]);

  return remaining;
}

/* ============================================================================
 * 1. AgentApprovalCard (Pi PiApprovalGate bash/edit/write .confirm + generic)
 * ============================================================================ */

export function AgentApprovalCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'tool_approval' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  const remaining = useCountdownSeconds(request.timeoutSeconds);
  const isPiGate = request.source === 'pi_approval_gate' || request.providerId === 'pi';

  return (
    <div className="rp-icard tone-approval" role="dialog" aria-label={request.title}>
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-amber">
            <ShieldIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">{request.title}</div>
            <div className="rp-icard-subtitle">
              {isPiGate ? 'PiApprovalGate · Fail-closed confirmation' : `${request.providerId} tool approval`}
              {' · '}
              <span className="rp-mono">{request.toolName}</span>
            </div>
          </div>
        </div>
        {remaining !== null && (
          <span className="rp-icard-timer rp-mono">
            <ClockIcon size={11} />
            <span>{remaining}s</span>
          </span>
        )}
      </div>

      <div className="rp-icard-body">
        {request.rationale && <p className="rp-icard-desc">{request.rationale}</p>}
        {request.filePath && (
          <div className="rp-icard-preview-row">
            <span className="rp-muted">Path</span>
            <code className="rp-mono">{request.filePath}</code>
          </div>
        )}
        {request.command && (
          <pre className="rp-icard-code rp-mono">$ {request.command}</pre>
        )}
      </div>

      <div className="rp-icard-footer">
        <span className="rp-icard-failclosed-note">
          <LockIcon size={11} />
          <span>Declining or timing out fails closed</span>
        </span>
        <div className="rp-icard-actions">
          <button
            type="button"
            className="rp-btn rp-btn-subtle rp-btn-sm"
            onClick={() => onResolve({ approved: false, cancelled: true, action: 'deny' })}
          >
            <XMarkIcon size={12} />
            <span>Deny</span>
          </button>
          <button
            type="button"
            className="rp-btn rp-btn-primary rp-btn-sm"
            onClick={() => onResolve({ approved: true, action: 'allow_once' })}
          >
            <CheckIcon size={12} />
            <span>Allow Once</span>
          </button>
        </div>
      </div>
    </div>
  );
}

/* ============================================================================
 * 2. AgentPermissionsApprovalCard (Antigravity .oneTime / elevated permission)
 * ============================================================================ */

export function AgentPermissionsApprovalCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'permissions_approval' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  const remaining = useCountdownSeconds(request.timeoutSeconds);
  const isAntigravity = request.providerId.toLowerCase() === 'antigravity';

  return (
    <div className="rp-icard tone-warning" role="dialog" aria-label="Permission Approval">
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-warning">
            <LockIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">
              {isAntigravity ? 'Antigravity One-Time Approval' : 'Permission Approval Required'}
            </div>
            <div className="rp-icard-subtitle">
              Scope: <strong>{request.scope === 'oneTime' ? 'One-Time Only' : 'Session'}</strong> ·{' '}
              {request.requestedPermission}
            </div>
          </div>
        </div>
        {remaining !== null && (
          <span className="rp-icard-timer rp-mono">
            <ClockIcon size={11} />
            <span>{remaining}s</span>
          </span>
        )}
      </div>

      <div className="rp-icard-body">
        <div className="rp-icard-summary">{request.actionSummary}</div>
        {request.detail && <pre className="rp-icard-code rp-mono">{request.detail}</pre>}
      </div>

      <div className="rp-icard-footer">
        <span className="rp-icard-failclosed-note">
          Strict ACP <code className="rp-mono">.oneTime</code> fence enforced
        </span>
        <div className="rp-icard-actions">
          <button
            type="button"
            className="rp-btn rp-btn-subtle rp-btn-sm"
            onClick={() => onResolve({ approved: false, action: 'reject_once' })}
          >
            Reject
          </button>
          <button
            type="button"
            className="rp-btn rp-btn-primary rp-btn-sm"
            onClick={() => onResolve({ approved: true, action: 'allow_once' })}
          >
            Allow Once
          </button>
        </div>
      </div>
    </div>
  );
}

/* ============================================================================
 * 3. AgentAskUserWizardCard & AgentRequestUserInputCard
 * ============================================================================ */

export function AgentAskUserWizardCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'ask_user' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  const remaining = useCountdownSeconds(request.timeoutSeconds);
  const [stepIdx, setStepIdx] = useState(0);
  const [answers, setAnswers] = useState<Record<string, string[]>>({});
  const [freeform, setFreeform] = useState<Record<string, string>>({});

  const currentQ = request.questions[stepIdx];
  const totalSteps = request.questions.length;

  const toggleOption = (qId: string, optionId: string, multi: boolean) => {
    setAnswers((prev) => {
      const current = prev[qId] ?? [];
      if (!multi) {
        return { ...prev, [qId]: [optionId] };
      }
      const exists = current.includes(optionId);
      return {
        ...prev,
        [qId]: exists ? current.filter((x) => x !== optionId) : [...current, optionId],
      };
    });
  };

  const handleSubmit = () => {
    const merged: Record<string, string | string[]> = {};
    for (const q of request.questions) {
      const picked = answers[q.id] ?? [];
      const custom = (freeform[q.id] ?? '').trim();
      if (q.multiSelect) {
        merged[q.id] = custom ? [...picked, custom] : picked;
      } else {
        merged[q.id] = custom || picked[0] || '';
      }
    }
    onResolve({ approved: true, answers: merged });
  };

  if (!currentQ) return null;
  const selectedForCurrent = answers[currentQ.id] ?? [];

  return (
    <div className="rp-icard tone-comm" role="dialog" aria-label={request.title}>
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-comm">
            <ChatQuestionIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">{request.title}</div>
            <div className="rp-icard-subtitle">
              Question {stepIdx + 1} of {totalSteps}
              {currentQ.multiSelect ? ' · Select one or more' : ' · Select one'}
            </div>
          </div>
        </div>
        {remaining !== null && (
          <span className="rp-icard-timer rp-mono">
            <ClockIcon size={11} />
            <span>{remaining}s</span>
          </span>
        )}
      </div>

      <div className="rp-icard-body">
        <div className="rp-icard-question-prompt">{currentQ.prompt}</div>
        <div className="rp-icard-options-list">
          {currentQ.options.map((opt) => {
            const isSelected = selectedForCurrent.includes(opt.id);
            return (
              <button
                key={opt.id}
                type="button"
                className={`rp-icard-option-btn ${isSelected ? 'is-selected' : ''}`}
                onClick={() => toggleOption(currentQ.id, opt.id, Boolean(currentQ.multiSelect))}
              >
                <span className="rp-icard-option-check">
                  {isSelected ? <CheckIcon size={11} /> : null}
                </span>
                <span className="rp-icard-option-copy">
                  <strong>{opt.label}</strong>
                  {opt.description && <span>{opt.description}</span>}
                </span>
              </button>
            );
          })}
        </div>

        {(currentQ.allowFreeform ?? true) && (
          <input
            type="text"
            className="rp-input"
            placeholder="Or type a custom answer..."
            value={freeform[currentQ.id] ?? ''}
            onChange={(e) =>
              setFreeform((prev) => ({ ...prev, [currentQ.id]: e.target.value }))
            }
          />
        )}
      </div>

      <div className="rp-icard-footer">
        <button
          type="button"
          className="rp-btn rp-btn-ghost rp-btn-sm"
          onClick={() => onResolve({ cancelled: true })}
        >
          Cancel
        </button>
        <div className="rp-icard-actions">
          {stepIdx > 0 && (
            <button
              type="button"
              className="rp-btn rp-btn-subtle rp-btn-sm"
              onClick={() => setStepIdx((s) => Math.max(0, s - 1))}
            >
              Back
            </button>
          )}
          {stepIdx < totalSteps - 1 ? (
            <button
              type="button"
              className="rp-btn rp-btn-primary rp-btn-sm"
              onClick={() => setStepIdx((s) => Math.min(totalSteps - 1, s + 1))}
            >
              Next
            </button>
          ) : (
            <button
              type="button"
              className="rp-btn rp-btn-primary rp-btn-sm"
              onClick={handleSubmit}
            >
              Submit Answers
            </button>
          )}
        </div>
      </div>
    </div>
  );
}

export function AgentRequestUserInputCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'request_user_input' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  const remaining = useCountdownSeconds(request.timeoutSeconds);
  const [value, setValue] = useState('');

  return (
    <div className="rp-icard tone-comm" role="dialog" aria-label={request.title}>
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-comm">
            <ChatQuestionIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">{request.title}</div>
            <div className="rp-icard-subtitle">Agent requested input to continue</div>
          </div>
        </div>
        {remaining !== null && (
          <span className="rp-icard-timer rp-mono">
            <ClockIcon size={11} />
            <span>{remaining}s</span>
          </span>
        )}
      </div>

      <div className="rp-icard-body">
        <div className="rp-icard-question-prompt">{request.prompt}</div>
        {request.options && request.options.length > 0 && (
          <div className="rp-icard-quick-chips">
            {request.options.map((opt) => (
              <button
                key={opt}
                type="button"
                className={`rp-icard-quick-chip ${value === opt ? 'is-selected' : ''}`}
                onClick={() => setValue(opt)}
              >
                {opt}
              </button>
            ))}
          </div>
        )}
        <textarea
          className="rp-icard-textarea"
          rows={2}
          placeholder={request.placeholder ?? 'Type your response...'}
          value={value}
          onChange={(e) => setValue(e.target.value)}
        />
      </div>

      <div className="rp-icard-footer">
        <button
          type="button"
          className="rp-btn rp-btn-ghost rp-btn-sm"
          onClick={() => onResolve({ cancelled: true })}
        >
          Cancel
        </button>
        <button
          type="button"
          className="rp-btn rp-btn-primary rp-btn-sm"
          disabled={!value.trim()}
          onClick={() => onResolve({ approved: true, inputText: value.trim() })}
        >
          Send Response
        </button>
      </div>
    </div>
  );
}

/* ============================================================================
 * 4. AgentApplyEditsReviewCard (UnifiedDiffView + per-file toggles)
 * ============================================================================ */

export function AgentApplyEditsReviewCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'apply_edits_review' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  const [selectedPaths, setSelectedPaths] = useState<string[]>(() =>
    request.files.map((f) => f.path),
  );
  const [activeFilePath, setActiveFilePath] = useState<string>(request.files[0]?.path ?? '');

  const toggleFile = (path: string) => {
    setSelectedPaths((prev) =>
      prev.includes(path) ? prev.filter((p) => p !== path) : [...prev, path],
    );
  };

  const activeFile = request.files.find((f) => f.path === activeFilePath) ?? request.files[0];

  return (
    <div className="rp-icard tone-edit" role="dialog" aria-label={request.title}>
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-edit">
            <FileDiffIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">{request.title}</div>
            <div className="rp-icard-subtitle">
              {selectedPaths.length} of {request.files.length} file
              {request.files.length === 1 ? '' : 's'} selected for apply_edits
            </div>
          </div>
        </div>
      </div>

      <div className="rp-icard-body">
        {request.summary && <p className="rp-icard-desc">{request.summary}</p>}
        <div className="rp-icard-file-tabs">
          {request.files.map((file) => {
            const checked = selectedPaths.includes(file.path);
            const isActive = activeFile?.path === file.path;
            return (
              <div
                key={file.path}
                className={`rp-icard-file-tab ${isActive ? 'is-active' : ''}`}
              >
                <input
                  type="checkbox"
                  checked={checked}
                  onChange={() => toggleFile(file.path)}
                  aria-label={`Include ${file.path}`}
                />
                <button
                  type="button"
                  className="rp-icard-file-tab-btn rp-mono"
                  onClick={() => setActiveFilePath(file.path)}
                >
                  <span>{file.path}</span>
                  <span className="rp-diff-stat is-add">+{file.additions}</span>
                  <span className="rp-diff-stat is-del">-{file.deletions}</span>
                </button>
              </div>
            );
          })}
        </div>

        {activeFile && (
          <UnifiedDiffView
            filePath={activeFile.path}
            diffText={activeFile.diffText}
            maxHeight={260}
            compact
          />
        )}
      </div>

      <div className="rp-icard-footer">
        <button
          type="button"
          className="rp-btn rp-btn-subtle rp-btn-sm"
          onClick={() => onResolve({ approved: false, action: 'reject' })}
        >
          Reject All
        </button>
        <div className="rp-icard-actions">
          <button
            type="button"
            className="rp-btn rp-btn-subtle rp-btn-sm"
            disabled={selectedPaths.length === 0}
            onClick={() =>
              onResolve({ approved: true, action: 'accept_selected', selectedFiles: selectedPaths })
            }
          >
            Accept Selected ({selectedPaths.length})
          </button>
          <button
            type="button"
            className="rp-btn rp-btn-primary rp-btn-sm"
            onClick={() =>
              onResolve({
                approved: true,
                action: 'accept_all',
                selectedFiles: request.files.map((f) => f.path),
              })
            }
          >
            Accept All
          </button>
        </div>
      </div>
    </div>
  );
}

/* ============================================================================
 * 5. AgentWorktreeMergeReviewCard & AgentWorktreeMergeConflictCard
 * ============================================================================ */

export function AgentWorktreeMergeReviewCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'worktree_merge_review' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  const [commitMessage, setCommitMessage] = useState(request.defaultCommitMessage);

  return (
    <div className="rp-icard tone-exec" role="dialog" aria-label="Worktree Merge Review">
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-exec">
            <GitMergeIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">Review Worktree Merge</div>
            <div className="rp-icard-subtitle rp-mono">
              {request.sourceBranch} → {request.targetBranch} · {request.changedFilesCount} files (
              +{request.additions} / -{request.deletions})
            </div>
          </div>
        </div>
      </div>

      <div className="rp-icard-body">
        <label className="rp-icard-field-label">
          <span>Commit message</span>
          <textarea
            className="rp-icard-textarea rp-mono"
            rows={2}
            value={commitMessage}
            onChange={(e) => setCommitMessage(e.target.value)}
          />
        </label>
        {request.diffPreview && (
          <UnifiedDiffView
            filePath={`${request.sourceBranch} → ${request.targetBranch}`}
            diffText={request.diffPreview}
            maxHeight={200}
            compact
          />
        )}
      </div>

      <div className="rp-icard-footer">
        <button
          type="button"
          className="rp-btn rp-btn-subtle rp-btn-sm"
          onClick={() => onResolve({ approved: false, action: 'abort' })}
        >
          Abort Merge
        </button>
        <button
          type="button"
          className="rp-btn rp-btn-primary rp-btn-sm"
          disabled={!commitMessage.trim()}
          onClick={() =>
            onResolve({
              approved: true,
              action: 'merge',
              commitMessage: commitMessage.trim(),
            })
          }
        >
          <GitMergeIcon size={12} />
          <span>Merge to {request.targetBranch}</span>
        </button>
      </div>
    </div>
  );
}

export function AgentWorktreeMergeConflictCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'worktree_merge_conflict' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  return (
    <div className="rp-icard tone-danger" role="dialog" aria-label="Worktree Merge Conflicts">
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-danger">
            <AlertTriangleIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">Worktree Merge Conflicts Detected</div>
            <div className="rp-icard-subtitle rp-mono">
              {request.sourceBranch} → {request.targetBranch} · {request.conflictedFiles.length}{' '}
              conflict{request.conflictedFiles.length === 1 ? '' : 's'}
            </div>
          </div>
        </div>
      </div>

      <div className="rp-icard-body">
        {request.summary && <p className="rp-icard-desc">{request.summary}</p>}
        <ul className="rp-icard-conflict-list">
          {request.conflictedFiles.map((file) => (
            <li key={file} className="rp-icard-conflict-row rp-mono">
              <GitBranchIcon size={12} />
              <span>{file}</span>
            </li>
          ))}
        </ul>
      </div>

      <div className="rp-icard-footer">
        <button
          type="button"
          className="rp-btn rp-btn-danger rp-btn-sm"
          onClick={() => onResolve({ approved: false, action: 'abort_merge' })}
        >
          Abort Merge
        </button>
        <div className="rp-icard-actions">
          <button
            type="button"
            className="rp-btn rp-btn-subtle rp-btn-sm"
            onClick={() => onResolve({ approved: true, action: 'ask_agent_resolve' })}
          >
            Ask Agent to Resolve
          </button>
          <button
            type="button"
            className="rp-btn rp-btn-primary rp-btn-sm"
            onClick={() => onResolve({ approved: true, action: 'continue_resolved' })}
          >
            Mark Resolved
          </button>
        </div>
      </div>
    </div>
  );
}

/* ============================================================================
 * 6. CodexHookReviewCard
 * ============================================================================ */

export function CodexHookReviewCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'codex_hook_review' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  return (
    <div className="rp-icard tone-exec" role="dialog" aria-label="Codex Hook Review">
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-exec">
            <TerminalIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">Codex Hook Review · {request.hookName}</div>
            <div className="rp-icard-subtitle">Event: {request.eventType}</div>
          </div>
        </div>
      </div>

      <div className="rp-icard-body">
        {request.workingDirectory && (
          <div className="rp-icard-preview-row">
            <span className="rp-muted">CWD</span>
            <code className="rp-mono">{request.workingDirectory}</code>
          </div>
        )}
        <pre className="rp-icard-code rp-mono">$ {request.command}</pre>
      </div>

      <div className="rp-icard-footer">
        <button
          type="button"
          className="rp-btn rp-btn-subtle rp-btn-sm"
          onClick={() => onResolve({ approved: false, action: 'block_hook' })}
        >
          Block Hook
        </button>
        <button
          type="button"
          className="rp-btn rp-btn-primary rp-btn-sm"
          onClick={() => onResolve({ approved: true, action: 'allow_hook' })}
        >
          Allow Hook
        </button>
      </div>
    </div>
  );
}

/* ============================================================================
 * 7. AgentMCPElicitationCard
 * ============================================================================ */

export function AgentMCPElicitationCard({
  request,
  onResolve,
}: {
  request: Extract<AgentInteractionRequest, { kind: 'mcp_elicitation' }>;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  const [values, setValues] = useState<Record<string, string | boolean>>(() => {
    const initial: Record<string, string | boolean> = {};
    for (const f of request.fields) {
      initial[f.key] = f.defaultValue ?? (f.type === 'boolean' ? false : '');
    }
    return initial;
  });

  const canSubmit = request.fields.every((f) => {
    if (!f.required) return true;
    const val = values[f.key];
    return typeof val === 'boolean' ? true : String(val ?? '').trim().length > 0;
  });

  return (
    <div className="rp-icard tone-config" role="dialog" aria-label={request.title}>
      <div className="rp-icard-header">
        <div className="rp-icard-title-group">
          <span className="rp-icard-icon is-config">
            <ServerRackIcon size={14} />
          </span>
          <div>
            <div className="rp-icard-title">{request.title}</div>
            <div className="rp-icard-subtitle">MCP Server · {request.serverName}</div>
          </div>
        </div>
      </div>

      <div className="rp-icard-body">
        {request.description && <p className="rp-icard-desc">{request.description}</p>}
        <div className="rp-icard-form">
          {request.fields.map((field) => (
            <label key={field.key} className="rp-icard-field-label">
              <span>
                {field.label}
                {field.required && <span className="rp-icard-req"> *</span>}
              </span>
              {field.type === 'boolean' ? (
                <input
                  type="checkbox"
                  checked={Boolean(values[field.key])}
                  onChange={(e) =>
                    setValues((prev) => ({ ...prev, [field.key]: e.target.checked }))
                  }
                />
              ) : field.type === 'select' ? (
                <select
                  className="rp-select"
                  value={String(values[field.key] ?? '')}
                  onChange={(e) =>
                    setValues((prev) => ({ ...prev, [field.key]: e.target.value }))
                  }
                >
                  <option value="">Select…</option>
                  {(field.options ?? []).map((opt) => (
                    <option key={opt} value={opt}>
                      {opt}
                    </option>
                  ))}
                </select>
              ) : (
                <input
                  type="text"
                  className="rp-input"
                  placeholder={field.placeholder}
                  value={String(values[field.key] ?? '')}
                  onChange={(e) =>
                    setValues((prev) => ({ ...prev, [field.key]: e.target.value }))
                  }
                />
              )}
            </label>
          ))}
        </div>
      </div>

      <div className="rp-icard-footer">
        <button
          type="button"
          className="rp-btn rp-btn-subtle rp-btn-sm"
          onClick={() => onResolve({ approved: false, cancelled: true, action: 'decline' })}
        >
          Decline
        </button>
        <button
          type="button"
          className="rp-btn rp-btn-primary rp-btn-sm"
          disabled={!canSubmit}
          onClick={() => onResolve({ approved: true, action: 'submit', answers: values })}
        >
          Submit
        </button>
      </div>
    </div>
  );
}

/* ============================================================================
 * Live Tail Dispatcher
 * ============================================================================ */

export function LiveInteractionCard({
  request,
  onResolve,
}: {
  request: AgentInteractionRequest;
  onResolve: (decision: AgentInteractionDecision) => void;
}) {
  switch (request.kind) {
    case 'tool_approval':
      return <AgentApprovalCard request={request} onResolve={onResolve} />;
    case 'permissions_approval':
      return <AgentPermissionsApprovalCard request={request} onResolve={onResolve} />;
    case 'ask_user':
      return <AgentAskUserWizardCard request={request} onResolve={onResolve} />;
    case 'request_user_input':
      return <AgentRequestUserInputCard request={request} onResolve={onResolve} />;
    case 'apply_edits_review':
      return <AgentApplyEditsReviewCard request={request} onResolve={onResolve} />;
    case 'worktree_merge_review':
      return <AgentWorktreeMergeReviewCard request={request} onResolve={onResolve} />;
    case 'worktree_merge_conflict':
      return <AgentWorktreeMergeConflictCard request={request} onResolve={onResolve} />;
    case 'codex_hook_review':
      return <CodexHookReviewCard request={request} onResolve={onResolve} />;
    case 'mcp_elicitation':
      return <AgentMCPElicitationCard request={request} onResolve={onResolve} />;
  }
}
