#!/usr/bin/env bash
set -euo pipefail

# Run from repo root or web/
if [[ -d "web/src" ]]; then
  WEB_DIR="web"
elif [[ -d "src" ]]; then
  WEB_DIR="."
else
  echo "Error: Could not find web/src. Run from repo root or web/." >&2
  exit 1
fi

# 1. Create safe React JSX formatter for local AI responses
cat <<'EOF' > "$WEB_DIR/src/components/AiFormattedText.tsx"
/**
 * @file AiFormattedText.tsx
 * @brief Lightweight, XSS-safe React JSX formatter for concise Ollama telemetry responses.
 *        Turns raw markdown asterisks, numbered/bulleted lists, backticks, ASNs, and IP:port
 *        tokens into crisp Cyber-NOC typography without `dangerouslySetInnerHTML`.
 */
import React from 'react';

interface AiFormattedTextProps {
  text: string;
  isStreaming?: boolean;
}

/** Highlights ASNs, IPv4:port, and standalone notable :port tokens inside plain text spans. */
function renderTelemetryTokens(segment: string, keyPrefix: string): React.ReactNode[] {
  const tokenRe = /\bAS\d{1,10}\b|\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b|:\d{2,5}\b/g;
  const nodes: React.ReactNode[] = [];
  let lastIdx = 0;
  let match: RegExpExecArray | null;
  let partIdx = 0;

  while ((match = tokenRe.exec(segment)) !== null) {
    if (match.index > lastIdx) {
      nodes.push(segment.slice(lastIdx, match.index));
    }
    nodes.push(
      <span key={`${keyPrefix}-t-${partIdx}`} className="nm-ai-token">
        {match[0]}
      </span>
    );
    partIdx += 1;
    lastIdx = match.index + match[0].length;
  }

  if (lastIdx < segment.length) {
    nodes.push(segment.slice(lastIdx));
  }

  return nodes;
}

/** Parses inline `**bold**` and `` `code` `` spans safely into React elements. */
function renderInlineFormatting(line: string, keyPrefix: string): React.ReactNode[] {
  const inlineRe = /\*\*([^*]+)\*\*|`([^`]+)`/g;
  const nodes: React.ReactNode[] = [];
  let lastIdx = 0;
  let match: RegExpExecArray | null;
  let segIdx = 0;

  while ((match = inlineRe.exec(line)) !== null) {
    if (match.index > lastIdx) {
      nodes.push(
        ...renderTelemetryTokens(line.slice(lastIdx, match.index), `${keyPrefix}-p-${segIdx}`)
      );
      segIdx += 1;
    }

    if (match[1] !== undefined) {
      nodes.push(
        <strong key={`${keyPrefix}-b-${segIdx}`} className="nm-ai-strong">
          {renderTelemetryTokens(match[1], `${keyPrefix}-bt-${segIdx}`)}
        </strong>
      );
    } else if (match[2] !== undefined) {
      nodes.push(
        <code key={`${keyPrefix}-c-${segIdx}`} className="nm-ai-code">
          {match[2]}
        </code>
      );
    }
    segIdx += 1;
    lastIdx = match.index + match[0].length;
  }

  if (lastIdx < line.length) {
    nodes.push(...renderTelemetryTokens(line.slice(lastIdx), `${keyPrefix}-tail`));
  }

  return nodes;
}

/**
 * Formats streamed or completed AI output into paragraphs, bulleted/numbered lists,
 * bold section headings, and highlighted network identifiers.
 */
export const AiFormattedText: React.FC<AiFormattedTextProps> = ({ text, isStreaming = false }) => {
  const lines = text.split('\n');
  const blocks: React.ReactNode[] = [];
  let listItems: Array<{ ordered: boolean; num?: string; content: string }> = [];
  let listOrdered = false;
  let blockIdx = 0;

  const flushList = (attachCursor: boolean) => {
    if (listItems.length === 0) return;
    const Tag = listOrdered ? 'ol' : 'ul';
    const items = listItems;
    blocks.push(
      <Tag
        key={`list-${blockIdx}`}
        className={`nm-ai-list${listOrdered ? ' nm-ai-list--ordered' : ''}`}
      >
        {items.map((item, idx) => {
          const isLastItem = attachCursor && idx === items.length - 1;
          return (
            <li key={`li-${blockIdx}-${idx}`} className="nm-ai-li">
              {renderInlineFormatting(item.content, `li-${blockIdx}-${idx}`)}
              {isLastItem && <span className="nm-ai-cursor" />}
            </li>
          );
        })}
      </Tag>
    );
    blockIdx += 1;
    listItems = [];
  };

  lines.forEach((rawLine, lineIdx) => {
    const trimmed = rawLine.trim();
    if (!trimmed) {
      flushList(false);
      return;
    }

    const bulletMatch = trimmed.match(/^[-*•]\s+(.*)$/);
    const numMatch = trimmed.match(/^(\d+)\.\s+(.*)$/);

    if (bulletMatch || numMatch) {
      const isOrd = Boolean(numMatch);
      if (listItems.length > 0 && listOrdered !== isOrd) {
        flushList(false);
      }
      listOrdered = isOrd;
      listItems.push({
        ordered: isOrd,
        num: numMatch ? numMatch[1] : undefined,
        content: bulletMatch ? bulletMatch[1] : (numMatch?.[2] ?? ''),
      });
      return;
    }

    flushList(false);
    const headingMatch = trimmed.match(/^#{1,3}\s+(.*)$/);
    const content = headingMatch ? `**${headingMatch[1]}**` : trimmed;
    const isLastLine = lineIdx === lines.length - 1;

    blocks.push(
      <p key={`p-${blockIdx}`} className="nm-ai-para">
        {renderInlineFormatting(content, `p-${blockIdx}`)}
        {isStreaming && isLastLine && <span className="nm-ai-cursor" />}
      </p>
    );
    blockIdx += 1;
  });

  flushList(isStreaming);

  if (blocks.length === 0) {
    return (
      <div className="nm-ai-rich">
        <p className="nm-ai-para">
          {text}
          {isStreaming && <span className="nm-ai-cursor" />}
        </p>
      </div>
    );
  }

  return <div className="nm-ai-rich">{blocks}</div>;
};
EOF

echo "Created $WEB_DIR/src/components/AiFormattedText.tsx"

# 2. Append drawer expansion, rich formatter, and clickable anomaly CSS
CSS_PATH="$WEB_DIR/src/styles/netmon.css"
if ! grep -q "/* === AI FORMATTER & EXPANDED DRAWER ===" "$CSS_PATH"; then
cat <<'EOF' >> "$CSS_PATH"

/* === AI FORMATTER & EXPANDED DRAWER === */
.nm-drawer {
  transition: width var(--nm-ease-panel);
}

.nm-drawer--expanded {
  width: 540px;
  max-width: 56vw;
}

.nm-ai-card--expanded {
  flex: 1 0 auto;
}

.nm-ai-rich {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 9px 11px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-subtle);
  font-family: var(--nm-font-body);
  font-size: 12.5px;
  line-height: 1.55;
  color: var(--nm-on-surface);
  word-break: break-word;
}

.nm-ai-para {
  margin: 0;
}

.nm-ai-list {
  margin: 0;
  padding-left: 18px;
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.nm-ai-list--ordered {
  padding-left: 20px;
}

.nm-ai-li {
  padding-left: 2px;
}

.nm-ai-li::marker {
  color: var(--nm-primary);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  font-weight: 600;
}

.nm-ai-strong {
  color: #ffffff;
  font-weight: 600;
}

.nm-ai-code {
  font-family: var(--nm-font-mono);
  font-size: 11px;
  padding: 1px 4px;
  border-radius: var(--nm-r-xs);
  background-color: rgba(56, 189, 248, 0.12);
  border: 1px solid rgba(56, 189, 248, 0.24);
  color: var(--nm-on-primary-container);
}

.nm-ai-token {
  font-family: var(--nm-font-mono);
  font-size: 11.5px;
  color: var(--nm-primary);
  font-variant-numeric: tabular-nums;
}

.nm-ai-anomaly-btn {
  appearance: none;
  width: 100%;
  border: 1px solid transparent;
  background: transparent;
  border-radius: var(--nm-r-xs);
  padding: 3px 4px;
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 8px;
  text-align: left;
  font-family: var(--nm-font-mono);
  font-size: 11px;
  line-height: 1.4;
  cursor: pointer;
  transition: background-color var(--nm-ease-state), border-color var(--nm-ease-state);
}

.nm-ai-anomaly-btn:hover {
  background-color: rgba(56, 189, 248, 0.08);
  border-color: rgba(56, 189, 248, 0.28);
}

.nm-ai-anomaly-main {
  display: flex;
  align-items: baseline;
  gap: 6px;
  min-width: 0;
}

.nm-ai-anomaly-jump {
  color: var(--nm-primary);
  font-size: 10px;
  letter-spacing: 0.04em;
  opacity: 0.72;
  flex-shrink: 0;
}

.nm-ai-anomaly-btn:hover .nm-ai-anomaly-jump {
  opacity: 1;
}
EOF
  echo "Updated $CSS_PATH"
else
  echo "Expanded drawer & formatter styles already present in $CSS_PATH; skipped."
fi