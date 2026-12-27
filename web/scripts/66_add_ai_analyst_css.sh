#!/usr/bin/env bash
set -euo pipefail

# Run from repo root or web/
if [[ -f "web/src/styles/netmon.css" ]]; then
  TARGET="web/src/styles/netmon.css"
elif [[ -f "src/styles/netmon.css" ]]; then
  TARGET="src/styles/netmon.css"
else
  echo "Error: Could not find src/styles/netmon.css. Run from repo root or web/." >&2
  exit 1
fi

if grep -q "/* === AI ANALYST ===" "$TARGET"; then
  echo "AI Analyst styles already present in $TARGET; skipping."
  exit 0
fi

cat <<'EOF' >> "$TARGET"

/* === AI ANALYST & SOCKET EXPLAIN === */
.nm-ai-card {
  background-color: var(--nm-surface-high);
  border: 1px solid rgba(56, 189, 248, 0.28);
  border-radius: var(--nm-r-md);
  padding: var(--nm-md);
  display: flex;
  flex-direction: column;
  gap: var(--nm-sm);
}

.nm-ai-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-sm);
  flex-wrap: wrap;
}

.nm-ai-model-wrap {
  display: inline-flex;
  align-items: center;
  gap: 5px;
}

.nm-ai-model-label {
  font-family: var(--nm-font-body);
  font-size: 10px;
  font-weight: 600;
  letter-spacing: 0.06em;
  color: var(--nm-on-surface-variant);
  text-transform: uppercase;
}

.nm-ai-model-input {
  width: 104px;
  padding: 2px 6px;
  border-radius: var(--nm-r-xs);
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-primary);
  color: var(--nm-primary);
  font-family: var(--nm-font-mono);
  font-size: 11px;
}

.nm-ai-model-input:focus {
  outline: none;
  border-color: var(--nm-primary);
}

.nm-ai-actions {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}

.nm-ai-anomalies {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 6px 8px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-subtle);
}

.nm-ai-anomaly-row {
  display: flex;
  align-items: baseline;
  gap: 6px;
  font-family: var(--nm-font-mono);
  font-size: 11px;
  line-height: 1.4;
}

.nm-ai-anomaly-detail {
  color: var(--nm-on-surface-variant);
  word-break: break-word;
}

.nm-ai-output {
  padding: 8px 10px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-subtle);
  font-family: var(--nm-font-body);
  font-size: 12px;
  line-height: 1.55;
  color: var(--nm-on-surface);
  white-space: pre-wrap;
  word-break: break-word;
}

.nm-ai-cursor {
  display: inline-block;
  width: 6px;
  height: 12px;
  margin-left: 3px;
  vertical-align: -1px;
  background-color: var(--nm-primary);
  animation: nmBlink 0.9s steps(2, start) infinite;
}

@keyframes nmBlink {
  to {
    visibility: hidden;
  }
}

.nm-ai-error {
  padding: 7px 9px;
  border-radius: var(--nm-r-sm);
  background-color: rgba(64, 45, 0, 0.55);
  border: 1px solid rgba(251, 191, 36, 0.38);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  line-height: 1.45;
  color: var(--nm-on-amber-container);
  word-break: break-word;
}

.nm-ai-meta {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-sm);
  font-family: var(--nm-font-mono);
  font-size: 10px;
  color: var(--nm-on-surface-variant);
  font-variant-numeric: tabular-nums;
}

.nm-socket-actions {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex-shrink: 0;
}

.nm-btn--xs {
  padding: 2px 6px;
  font-size: 10px;
}

.nm-socket-explain {
  margin-top: 2px;
  padding: 7px 9px;
  border-radius: var(--nm-r-sm);
  background-color: rgba(5, 11, 24, 0.92);
  border: 1px solid rgba(56, 189, 248, 0.25);
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.nm-socket-explain-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
}
EOF

echo "Updated $TARGET"