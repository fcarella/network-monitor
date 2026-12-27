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
