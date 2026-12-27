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

python3 - "$WEB_DIR/src/components/TelemetryOverlay.tsx" <<'PY'
import sys

def replace_exact(text: str, old: str, new: str, label: str) -> str:
    if new in text:
        return text
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected 1 match for {label}, found {count}")
    return text.replace(old, new, 1)

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    src = f.read()

copy_component = """const CopyIcon: React.FC = () => (
  <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <rect x="9" y="9" width="13" height="13" rx="2" ry="2" />
    <path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1" />
  </svg>
);

const CheckIcon: React.FC = () => (
  <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <polyline points="20 6 9 17 4 12" />
  </svg>
);

const CopyTextButton: React.FC<{ text: string; title?: string }> = ({
  text,
  title = 'Copy AI response to clipboard',
}) => {
  const [copied, setCopied] = useState<boolean>(false);
  const timerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
    };
  }, []);

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      if (timerRef.current !== null) {
        window.clearTimeout(timerRef.current);
      }
      timerRef.current = window.setTimeout(() => setCopied(false), 1800);
    } catch {
      // Ignore clipboard permission errors silently
    }
  };

  return (
    <button
      type="button"
      onClick={() => void handleCopy()}
      className={`nm-btn nm-btn--xs nm-focus${copied ? ' nm-btn--active' : ''}`}
      title={title}
      aria-label={title}
    >
      {copied ? <CheckIcon /> : <CopyIcon />}
      <span>{copied ? 'COPIED' : 'COPY'}</span>
    </button>
  );
};

/**
 * Minimalist frosted-glass floating pill rendered in Display Mode"""

src = replace_exact(
    src,
    "/**\n * Minimalist frosted-glass floating pill rendered in Display Mode",
    copy_component,
    "add CopyTextButton helper",
)

src = replace_exact(
    src,
    "                          <div className=\"nm-socket-explain-head\">\n"
    "                            <span className=\"nm-kicker\">\n"
    "                              LOCAL AI ({ollamaModel})\n"
    "                            </span>\n"
    "                            <button\n"
    "                              type=\"button\"\n"
    "                              onClick={() => {\n"
    "                                socketAbortRef.current?.abort();\n"
    "                                setSocketExplain(null);\n"
    "                              }}\n"
    "                              className=\"nm-btn nm-btn--icon nm-focus\"\n"
    "                              style={{ width: '20px', height: '20px' }}\n"
    "                              aria-label=\"Dismiss AI explanation\"\n"
    "                            >\n"
    "                              <CloseIcon size={11} />\n"
    "                            </button>\n"
    "                          </div>",
    "                          <div className=\"nm-socket-explain-head\">\n"
    "                            <span className=\"nm-kicker\">\n"
    "                              LOCAL AI ({ollamaModel})\n"
    "                            </span>\n"
    "                            <div className=\"nm-socket-actions\">\n"
    "                              {socketExplain.text && !socketExplain.isStreaming && (\n"
    "                                <CopyTextButton\n"
    "                                  text={socketExplain.text}\n"
    "                                  title=\"Copy socket explanation to clipboard\"\n"
    "                                />\n"
    "                              )}\n"
    "                              <button\n"
    "                                type=\"button\"\n"
    "                                onClick={() => {\n"
    "                                  socketAbortRef.current?.abort();\n"
    "                                  setSocketExplain(null);\n"
    "                                }}\n"
    "                                className=\"nm-btn nm-btn--icon nm-focus\"\n"
    "                                style={{ width: '20px', height: '20px' }}\n"
    "                                aria-label=\"Dismiss AI explanation\"\n"
    "                              >\n"
    "                                <CloseIcon size={11} />\n"
    "                              </button>\n"
    "                            </div>\n"
    "                          </div>",
    "add copy button to socket explain header",
)

src = replace_exact(
    src,
    "              {aiTokensPerSec !== undefined && !aiStreaming && (\n"
    "                <div className=\"nm-ai-meta\">\n"
    "                  <span>{ollamaModel}</span>\n"
    "                  <span>{aiTokensPerSec.toFixed(1)} tok/s</span>\n"
    "                </div>\n"
    "              )}",
    "              {aiText && !aiStreaming && (\n"
    "                <div className=\"nm-ai-meta\">\n"
    "                  <span>\n"
    "                    {ollamaModel}\n"
    "                    {aiTokensPerSec !== undefined ? ` · ${aiTokensPerSec.toFixed(1)} tok/s` : ''}\n"
    "                  </span>\n"
    "                  <CopyTextButton\n"
    "                    text={aiText}\n"
    "                    title=\"Copy AI analysis to clipboard\"\n"
    "                  />\n"
    "                </div>\n"
    "              )}",
    "add copy button to AI Analyst footer",
)

with open(path, "w", encoding="utf-8") as f:
    f.write(src)
print(f"Updated {path}")
PY

(
  cd "$WEB_DIR"
  npm run build
  npm run lint
  npm test -- --run
)