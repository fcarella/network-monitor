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

python3 - "$WEB_DIR/src/components/TelemetryOverlay.tsx" "$WEB_DIR/src/App.tsx" <<'PY'
import sys

def replace_exact(text: str, old: str, new: str, label: str) -> str:
    if new in text:
        return text
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected 1 match for {label}, found {count}")
    return text.replace(old, new, 1)

overlay_path, app_path = sys.argv[1], sys.argv[2]

# --- 1. Patch TelemetryOverlay.tsx ---
with open(overlay_path, "r", encoding="utf-8") as f:
    ov = f.read()

ov = replace_exact(
    ov,
    "import '../styles/netmon.css';\n",
    "import '../styles/netmon.css';\nimport { AiFormattedText } from './AiFormattedText';\n",
    "import AiFormattedText",
)

ov = replace_exact(
    ov,
    "  formatSnapshotForClipboard,\n  type TopTalkersSummary,\n",
    "  formatSnapshotForClipboard,\n  type TelemetryAnomaly,\n  type TopTalkersSummary,\n",
    "import TelemetryAnomaly",
)

ov = replace_exact(
    ov,
    "  onShowAllAtCity: () => void;\n",
    "  onInspectConnection?: (conn: TrackedConnection) => void;\n"
    "  onSoloProcess?: (process: string) => void;\n"
    "  onShowAllAtCity: () => void;\n",
    "add drawer jump callbacks to props",
)

ov = replace_exact(
    ov,
    "  onTabChange,\n  onShowAllAtCity,\n",
    "  onTabChange,\n  onInspectConnection,\n  onSoloProcess,\n  onShowAllAtCity,\n",
    "destructure drawer jump callbacks",
)

ov = replace_exact(
    ov,
    "  const [ollamaModel, setOllamaModel] = useState<string>(readStoredModel);\n",
    "  const [ollamaModel, setOllamaModel] = useState<string>(readStoredModel);\n"
    "  const [isAiExpanded, setIsAiExpanded] = useState<boolean>(false);\n",
    "add isAiExpanded state",
)

ov = replace_exact(
    ov,
    "  const handleCopySnapshot = async () => {",
    "  const handleAnomalyAction = (anom: TelemetryAnomaly) => {\n"
    "    if (anom.kind === 'high-share' && anom.key.startsWith('proc:')) {\n"
    "      const procKey = anom.key.slice(5);\n"
    "      const matched = topTalkers?.processes.find((p) => p.key === procKey)?.label ?? procKey;\n"
    "      onSoloProcess?.(matched);\n"
    "      return;\n"
    "    }\n"
    "    const targetConn = allConnections?.get(anom.key);\n"
    "    if (targetConn) {\n"
    "      setTab('inspector');\n"
    "      onInspectConnection?.(targetConn);\n"
    "    }\n"
    "  };\n\n"
    "  const handleCopySnapshot = async () => {",
    "add handleAnomalyAction",
)

ov = replace_exact(
    ov,
    '    <aside aria-label="Destination Inspector and Top Talkers Summary" className="nm-drawer">',
    '    <aside\n'
    '      aria-label="Destination Inspector and Top Talkers Summary"\n'
    '      className={`nm-drawer${currentTab === \'summary\' && isAiExpanded ? \' nm-drawer--expanded\' : \'\'}`}\n'
    '    >',
    "apply nm-drawer--expanded class",
)

ov = replace_exact(
    ov,
    "                          {socketExplain.error ? (\n"
    "                            <div className=\"nm-ai-error\">{socketExplain.error}</div>\n"
    "                          ) : (\n"
    "                            <div className=\"nm-ai-output\">\n"
    "                              {socketExplain.text || 'Thinking...'}\n"
    "                              {socketExplain.isStreaming && <span className=\"nm-ai-cursor\" />}\n"
    "                            </div>\n"
    "                          )}",
    "                          {socketExplain.error ? (\n"
    "                            <div className=\"nm-ai-error\">{socketExplain.error}</div>\n"
    "                          ) : (\n"
    "                            <AiFormattedText\n"
    "                              text={socketExplain.text || 'Analyzing socket...'}\n"
    "                              isStreaming={socketExplain.isStreaming}\n"
    "                            />\n"
    "                          )}",
    "use AiFormattedText in socket explain",
)

ov = replace_exact(
    ov,
    "            {/* Local AI Analyst Card */}\n"
    "            <section className=\"nm-ai-card\">\n"
    "              <div className=\"nm-ai-header\">\n"
    "                <span className=\"nm-kicker\">AI ANALYST (OLLAMA LOCAL)</span>\n"
    "                <label className=\"nm-ai-model-wrap\">\n"
    "                  <span className=\"nm-ai-model-label\">MODEL</span>\n"
    "                  <input\n"
    "                    type=\"text\"\n"
    "                    value={ollamaModel}\n"
    "                    onChange={(e) => handleModelChange(e.target.value)}\n"
    "                    aria-label=\"Ollama model name\"\n"
    "                    className=\"nm-ai-model-input nm-focus\"\n"
    "                  />\n"
    "                </label>\n"
    "              </div>\n\n"
    "              {liveSnapshot && liveSnapshot.anomalies.length > 0 && (\n"
    "                <div className=\"nm-ai-anomalies\" aria-label=\"Detected heuristic signals\">\n"
    "                  {liveSnapshot.anomalies.slice(0, 4).map((anom) => (\n"
    "                    <div key={`${anom.kind}-${anom.key}`} className=\"nm-ai-anomaly-row\">\n"
    "                      <span className={`nm-port-badge nm-port-badge--${anom.severity}`}>\n"
    "                        {anom.label}\n"
    "                      </span>\n"
    "                      <span className=\"nm-ai-anomaly-detail\">{anom.detail}</span>\n"
    "                    </div>\n"
    "                  ))}\n"
    "                </div>\n"
    "              )}\n\n"
    "              <div className=\"nm-ai-actions\">\n"
    "                <button\n"
    "                  type=\"button\"\n"
    "                  onClick={() => void handleAnalyzeSnapshot()}\n"
    "                  className={`nm-btn nm-focus${aiStreaming ? ' nm-btn--amber-soft' : ' nm-btn--primary-solid'}`}\n"
    "                >\n"
    "                  {aiStreaming ? 'STOP' : 'ANALYZE SNAPSHOT'}\n"
    "                </button>\n"
    "                <button\n"
    "                  type=\"button\"\n"
    "                  onClick={() => void handleCopySnapshot()}\n"
    "                  className=\"nm-btn nm-focus\"\n"
    "                  title=\"Copy compact JSON snapshot + prompt to clipboard\"\n"
    "                >\n"
    "                  {copiedNotice ? 'COPIED ✓' : 'COPY PROMPT'}\n"
    "                </button>\n"
    "              </div>\n\n"
    "              {aiError && <div className=\"nm-ai-error\">{aiError}</div>}\n\n"
    "              {(aiText || aiStreaming) && (\n"
    "                <div className=\"nm-ai-output\">\n"
    "                  {aiText || 'Analyzing snapshot...'}\n"
    "                  {aiStreaming && <span className=\"nm-ai-cursor\" />}\n"
    "                </div>\n"
    "              )}",
    "            {/* Local AI Analyst Card */}\n"
    "            <section className={`nm-ai-card${isAiExpanded ? ' nm-ai-card--expanded' : ''}`}>\n"
    "              <div className=\"nm-ai-header\">\n"
    "                <span className=\"nm-kicker\">AI ANALYST (OLLAMA LOCAL)</span>\n"
    "                <div className=\"nm-ai-actions\">\n"
    "                  <label className=\"nm-ai-model-wrap\">\n"
    "                    <span className=\"nm-ai-model-label\">MODEL</span>\n"
    "                    <input\n"
    "                      type=\"text\"\n"
    "                      value={ollamaModel}\n"
    "                      onChange={(e) => handleModelChange(e.target.value)}\n"
    "                      aria-label=\"Ollama model name\"\n"
    "                      className=\"nm-ai-model-input nm-focus\"\n"
    "                    />\n"
    "                  </label>\n"
    "                  <button\n"
    "                    type=\"button\"\n"
    "                    onClick={() => setIsAiExpanded((prev) => !prev)}\n"
    "                    className={`nm-btn nm-btn--xs nm-focus${isAiExpanded ? ' nm-btn--active' : ''}`}\n"
    "                    title={isAiExpanded ? 'Shrink drawer to 380px' : 'Expand drawer to 540px for easier reading'}\n"
    "                  >\n"
    "                    {isAiExpanded ? '⤡ SHRINK' : '⤢ EXPAND'}\n"
    "                  </button>\n"
    "                </div>\n"
    "              </div>\n\n"
    "              {liveSnapshot && liveSnapshot.anomalies.length > 0 && (\n"
    "                <div className=\"nm-ai-anomalies\" aria-label=\"Detected heuristic signals\">\n"
    "                  {liveSnapshot.anomalies.slice(0, 4).map((anom) => {\n"
    "                    const isProc = anom.kind === 'high-share';\n"
    "                    return (\n"
    "                      <button\n"
    "                        key={`${anom.kind}-${anom.key}`}\n"
    "                        type=\"button\"\n"
    "                        onClick={() => handleAnomalyAction(anom)}\n"
    "                        className=\"nm-ai-anomaly-btn nm-focus\"\n"
    "                        title={isProc ? 'Solo this process on the globe' : 'Inspect socket and focus globe'}\n"
    "                      >\n"
    "                        <span className=\"nm-ai-anomaly-main\">\n"
    "                          <span className={`nm-port-badge nm-port-badge--${anom.severity}`}>\n"
    "                            {anom.label}\n"
    "                          </span>\n"
    "                          <span className=\"nm-ai-anomaly-detail\">{anom.detail}</span>\n"
    "                        </span>\n"
    "                        <span className=\"nm-ai-anomaly-jump\">\n"
    "                          {isProc ? 'SOLO →' : 'INSPECT →'}\n"
    "                        </span>\n"
    "                      </button>\n"
    "                    );\n"
    "                  })}\n"
    "                </div>\n"
    "              )}\n\n"
    "              <div className=\"nm-ai-actions\">\n"
    "                <button\n"
    "                  type=\"button\"\n"
    "                  onClick={() => void handleAnalyzeSnapshot()}\n"
    "                  className={`nm-btn nm-focus${aiStreaming ? ' nm-btn--amber-soft' : ' nm-btn--primary-solid'}`}\n"
    "                >\n"
    "                  {aiStreaming ? 'STOP' : 'ANALYZE SNAPSHOT'}\n"
    "                </button>\n"
    "                <button\n"
    "                  type=\"button\"\n"
    "                  onClick={() => void handleCopySnapshot()}\n"
    "                  className=\"nm-btn nm-focus\"\n"
    "                  title=\"Copy compact JSON snapshot + prompt to clipboard\"\n"
    "                >\n"
    "                  {copiedNotice ? 'COPIED ✓' : 'COPY PROMPT'}\n"
    "                </button>\n"
    "              </div>\n\n"
    "              {aiError && <div className=\"nm-ai-error\">{aiError}</div>}\n\n"
    "              {(aiText || aiStreaming) && (\n"
    "                <AiFormattedText\n"
    "                  text={aiText || 'Analyzing snapshot...'}\n"
    "                  isStreaming={aiStreaming}\n"
    "                />\n"
    "              )}",
    "wire expand button, clickable anomalies, and AiFormattedText",
)

with open(overlay_path, "w", encoding="utf-8") as f:
    f.write(ov)
print(f"Updated {overlay_path}")

# --- 2. Patch App.tsx ---
with open(app_path, "r", encoding="utf-8") as f:
    app = f.read()

app = replace_exact(
    app,
    "            activeTab={drawerTab}\n"
    "            onTabChange={setDrawerTab}\n"
    "            onShowAllAtCity={showAllAtInspectedCity}",
    "            activeTab={drawerTab}\n"
    "            onTabChange={setDrawerTab}\n"
    "            onInspectConnection={(conn) =>\n"
    "              handleInspectTarget({\n"
    "                coordKey: makeCoordKey(conn.latitude, conn.longitude),\n"
    "                socketKey: conn.key,\n"
    "                lat: conn.latitude,\n"
    "                lng: conn.longitude,\n"
    "                city: conn.city,\n"
    "                country: conn.country,\n"
    "              })\n"
    "            }\n"
    "            onSoloProcess={(proc) => setSelectedProcess(proc)}\n"
    "            onShowAllAtCity={showAllAtInspectedCity}",
    "wire onInspectConnection and onSoloProcess in App.tsx",
)

with open(app_path, "w", encoding="utf-8") as f:
    f.write(app)
print(f"Updated {app_path}")
PY

(
  cd "$WEB_DIR"
  npm run build
  npm run lint
  npm test -- --run
)