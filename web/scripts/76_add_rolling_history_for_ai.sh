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

python3 - \
  "$WEB_DIR/src/utils/telemetryModel.ts" \
  "$WEB_DIR/src/hooks/useNetworkTelemetry.ts" \
  "$WEB_DIR/src/components/TelemetryOverlay.tsx" \
  "$WEB_DIR/src/App.tsx" \
  "$WEB_DIR/src/utils/telemetryTriage.test.ts" <<'PY'
import sys

def replace_exact(text: str, old: str, new: str, label: str) -> str:
    if new in text:
        return text
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected 1 match for {label}, found {count}")
    return text.replace(old, new, 1)

model_path, hook_path, ov_path, app_path, test_path = sys.argv[1:6]

# --- 1. Update telemetryModel.ts ---
with open(model_path, "r", encoding="utf-8") as f:
    model = f.read()

model = replace_exact(
    model,
    "/** Zero out a socket's instantaneous rate after 2.5s without a Netlink delta sample. */\n"
    "export const RATE_STALE_MS = 2500;",
    "/** Zero out a socket's instantaneous rate after 2.5s without a Netlink delta sample. */\n"
    "export const RATE_STALE_MS = 2500;\n"
    "/** Rolling retention window for client-side beaconing and burst history. */\n"
    "export const HISTORY_WINDOW_MS = 10 * 60 * 1000;\n"
    "/** Maximum historical socket open summaries retained in memory. */\n"
    "export const MAX_HISTORY_RECORDS = 300;",
    "history constants",
)

model = replace_exact(
    model,
    "/** Deterministic heuristic anomaly category surfaced to both the UI and local AI prompt. */\n"
    "export type AnomalyKind = 'port' | 'upload-heavy' | 'unattributed' | 'high-share';\n\n"
    "/** Flagged behavioral or port anomaly computed deterministically before LLM triage. */\n"
    "export interface TelemetryAnomaly {\n"
    "  key: string;\n"
    "  kind: AnomalyKind;\n"
    "  severity: PortSeverity;\n"
    "  label: string;\n"
    "  detail: string;\n"
    "}",
    "/** Deterministic heuristic anomaly category surfaced to both the UI and local AI prompt. */\n"
    "export type AnomalyKind =\n"
    "  | 'port'\n"
    "  | 'upload-heavy'\n"
    "  | 'unattributed'\n"
    "  | 'high-share'\n"
    "  | 'beaconing'\n"
    "  | 'burst';\n\n"
    "/** Lightweight socket-open summary retained for 10m beaconing/burst detection. */\n"
    "export interface HistoricalConnectionEvent {\n"
    "  openedAtMs: number;\n"
    "  process: string;\n"
    "  destIp: string;\n"
    "  destPort: number;\n"
    "  asnLabel: string;\n"
    "  city: string;\n"
    "  country: string;\n"
    "}\n\n"
    "/** Flagged behavioral or port anomaly computed deterministically before LLM triage. */\n"
    "export interface TelemetryAnomaly {\n"
    "  key: string;\n"
    "  kind: AnomalyKind;\n"
    "  severity: PortSeverity;\n"
    "  label: string;\n"
    "  detail: string;\n"
    "  process?: string;\n"
    "}",
    "AnomalyKind + HistoricalConnectionEvent",
)

model = replace_exact(
    model,
    "  recentDestinations: string[];\n}",
    "  recentDestinations: string[];\n"
    "  window10m?: {\n"
    "    totalOpened: number;\n"
    "    uniqueDestinations: number;\n"
    "    topRepeatTargets: string[];\n"
    "  };\n}",
    "add window10m to TelemetryAiSnapshot",
)

history_helpers = """/**
 * Appends a `connection_open` event to the 10-minute rolling history ring and prunes expired
 * records beyond `HISTORY_WINDOW_MS`.
 */
export function appendHistoryEvent(
  prev: readonly HistoricalConnectionEvent[],
  evt: ConnectionOpenEvent,
  nowMs: number
): HistoricalConnectionEvent[] {
  const cutoff = nowMs - HISTORY_WINDOW_MS;
  const entry: HistoricalConnectionEvent = {
    openedAtMs: nowMs,
    process: evt.process?.trim() || 'unknown',
    destIp: evt.destIp,
    destPort: evt.destPort,
    asnLabel: formatAsnLabel(evt.asn, evt.org),
    city: evt.city || 'Unknown',
    country: evt.country || '??',
  };

  const kept: HistoricalConnectionEvent[] = [entry];
  for (const item of prev) {
    if (kept.length >= MAX_HISTORY_RECORDS) break;
    if (item.openedAtMs >= cutoff) {
      kept.push(item);
    }
  }
  return kept;
}

/**
 * Analyzes the 10-minute rolling connection history for periodic beaconing (steady inter-arrival
 * intervals) and high-frequency connection bursts.
 */
export function detectBeaconingAndBursts(
  history: readonly HistoricalConnectionEvent[],
  nowMs: number
): {
  anomalies: TelemetryAnomaly[];
  totalOpened: number;
  uniqueDestinations: number;
  topRepeatTargets: string[];
} {
  const cutoff = nowMs - HISTORY_WINDOW_MS;
  const groups = new Map<string, HistoricalConnectionEvent[]>();
  const destSet = new Set<string>();
  let totalOpened = 0;

  for (const item of history) {
    if (item.openedAtMs < cutoff) continue;
    totalOpened += 1;
    const endpoint = `${item.destIp}:${item.destPort}`;
    destSet.add(endpoint);
    const groupKey = `${item.process.toLowerCase()}|${endpoint}`;
    const list = groups.get(groupKey);
    if (list) {
      list.push(item);
    } else {
      groups.set(groupKey, [item]);
    }
  }

  const anomalies: TelemetryAnomaly[] = [];
  const repeatSummary: Array<{ count: number; text: string }> = [];

  groups.forEach((items, groupKey) => {
    const first = items[0];
    const endpoint = `${first.destIp}:${first.destPort}`;
    if (items.length >= 2) {
      repeatSummary.push({
        count: items.length,
        text: `${first.process} → ${endpoint} (${items.length}×, ${first.asnLabel})`,
      });
    }

    if (items.length < 4) return;

    const times = items.map((i) => i.openedAtMs).sort((a, b) => a - b);
    const deltas: number[] = [];
    for (let i = 1; i < times.length; i += 1) {
      deltas.push(times[i] - times[i - 1]);
    }

    const meanMs = deltas.reduce((s, d) => s + d, 0) / deltas.length;
    const meanSec = meanMs / 1000;
    const variance =
      deltas.reduce((s, d) => s + (d - meanMs) * (d - meanMs), 0) / deltas.length;
    const cv = meanMs > 0 ? Math.sqrt(variance) / meanMs : 1;

    if (meanSec >= 3 && cv <= 0.35) {
      anomalies.push({
        key: `beacon:${groupKey}`,
        kind: 'beaconing',
        severity: 'rose',
        label: `BEACON ~${Math.round(meanSec)}s`,
        detail: `${first.process} opened ${items.length}× to ${endpoint} (${first.asnLabel}) every ~${Math.round(meanSec)}s`,
        process: first.process,
      });
    } else if (items.length >= 8) {
      anomalies.push({
        key: `burst:${groupKey}`,
        kind: 'burst',
        severity: 'amber',
        label: `BURST ×${items.length}`,
        detail: `${first.process} opened ${items.length}× to ${endpoint} (${first.asnLabel}) in 10m`,
        process: first.process,
      });
    }
  });

  repeatSummary.sort((a, b) => b.count - a.count);

  return {
    anomalies,
    totalOpened,
    uniqueDestinations: destSet.size,
    topRepeatTargets: repeatSummary.slice(0, 4).map((r) => r.text),
  };
}

"""

model = replace_exact(
    model,
    "export function buildTelemetryAiSnapshot(\n"
    "  connections: ReadonlyMap<string, TrackedConnection>,\n"
    "  host: { city?: string; country?: string; publicIp?: string },\n"
    "  recentEvents: readonly ConnectionOpenEvent[]\n"
    "): TelemetryAiSnapshot {",
    history_helpers +
    "export function buildTelemetryAiSnapshot(\n"
    "  connections: ReadonlyMap<string, TrackedConnection>,\n"
    "  host: { city?: string; country?: string; publicIp?: string },\n"
    "  recentEvents: readonly ConnectionOpenEvent[],\n"
    "  historyEvents: readonly HistoricalConnectionEvent[] = [],\n"
    "  nowMs: number = Date.now()\n"
    "): TelemetryAiSnapshot {",
    "update buildTelemetryAiSnapshot signature",
)

model = replace_exact(
    model,
    "  top.processes.forEach((proc) => {\n"
    "    if (proc.share >= 0.45 && proc.bytesPerSec > 0) {\n"
    "      anomalies.push({\n"
    "        key: `proc:${proc.key}`,\n"
    "        kind: 'high-share',\n"
    "        severity: 'rose',\n"
    "        label: `${(proc.share * 100).toFixed(0)}% SHARE`,\n"
    "        detail: `${proc.label} driving ${formatByteRate(proc.bytesPerSec)} across ${proc.socketCount} socket(s)`,\n"
    "      });\n"
    "    }\n"
    "  });",
    "  const historyDiag = detectBeaconingAndBursts(historyEvents, nowMs);\n"
    "  historyDiag.anomalies.forEach((anom) => anomalies.push(anom));\n\n"
    "  top.processes.forEach((proc) => {\n"
    "    if (proc.share >= 0.45 && proc.bytesPerSec > 0) {\n"
    "      anomalies.push({\n"
    "        key: `proc:${proc.key}`,\n"
    "        kind: 'high-share',\n"
    "        severity: 'rose',\n"
    "        label: `${(proc.share * 100).toFixed(0)}% SHARE`,\n"
    "        detail: `${proc.label} driving ${formatByteRate(proc.bytesPerSec)} across ${proc.socketCount} socket(s)`,\n"
    "        process: proc.label,\n"
    "      });\n"
    "    }\n"
    "  });",
    "merge beaconing/burst anomalies into snapshot",
)

model = replace_exact(
    model,
    "    anomalies: anomalies.slice(0, 8),\n"
    "    notableSockets,\n"
    "    recentDestinations,\n"
    "  };",
    "    anomalies: anomalies.slice(0, 8),\n"
    "    notableSockets,\n"
    "    recentDestinations,\n"
    "    ...(historyDiag.totalOpened > 0\n"
    "      ? {\n"
    "          window10m: {\n"
    "            totalOpened: historyDiag.totalOpened,\n"
    "            uniqueDestinations: historyDiag.uniqueDestinations,\n"
    "            topRepeatTargets: historyDiag.topRepeatTargets,\n"
    "          },\n"
    "        }\n"
    "      : {}),\n"
    "  };",
    "attach window10m to TelemetryAiSnapshot",
)

with open(model_path, "w", encoding="utf-8") as f:
    f.write(model)
print(f"Updated {model_path}")

# --- 2. Update useNetworkTelemetry.ts ---
with open(hook_path, "r", encoding="utf-8") as f:
    hook = f.read()

hook = replace_exact(
    hook,
    "  TICK_INTERVAL_MS,\n  advanceConnectionLifecycle,\n",
    "  TICK_INTERVAL_MS,\n  advanceConnectionLifecycle,\n  appendHistoryEvent,\n",
    "import appendHistoryEvent",
)

hook = replace_exact(
    hook,
    "  makeCoordKey,\n} from '../utils/telemetryModel';",
    "  makeCoordKey,\n  type HistoricalConnectionEvent,\n} from '../utils/telemetryModel';",
    "import HistoricalConnectionEvent type",
)

hook = replace_exact(
    hook,
    "  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);",
    "  const [recentEvents, setRecentEvents] = useState<ConnectionOpenEvent[]>([]);\n"
    "  const [historyEvents, setHistoryEvents] = useState<HistoricalConnectionEvent[]>([]);",
    "add historyEvents state",
)

hook = replace_exact(
    hook,
    "          if (isStreamPausedRef.current) {",
    "          setHistoryEvents((prev) => appendHistoryEvent(prev, data, now));\n\n"
    "          if (isStreamPausedRef.current) {",
    "record history event on connection_open",
)

hook = replace_exact(
    hook,
    "    recentEvents,\n",
    "    recentEvents,\n    historyEvents,\n",
    "return historyEvents from hook",
)

with open(hook_path, "w", encoding="utf-8") as f:
    f.write(hook)
print(f"Updated {hook_path}")

# --- 3. Update TelemetryOverlay.tsx ---
with open(ov_path, "r", encoding="utf-8") as f:
    ov = f.read()

ov = replace_exact(
    ov,
    "  formatSnapshotForClipboard,\n  type TelemetryAnomaly,\n",
    "  formatSnapshotForClipboard,\n  type HistoricalConnectionEvent,\n  type TelemetryAnomaly,\n",
    "import HistoricalConnectionEvent in TelemetryOverlay",
)

ov = replace_exact(
    ov,
    "  recentEvents?: ConnectionOpenEvent[];\n",
    "  recentEvents?: ConnectionOpenEvent[];\n  historyEvents?: readonly HistoricalConnectionEvent[];\n",
    "add historyEvents prop to drawer",
)

ov = replace_exact(
    ov,
    "  recentEvents = [],\n",
    "  recentEvents = [],\n  historyEvents = [],\n",
    "destructure historyEvents in drawer",
)

ov = replace_exact(
    ov,
    "  const liveSnapshot = useMemo(() => {\n"
    "    if (currentTab !== 'summary' || !allConnections) return null;\n"
    "    return buildTelemetryAiSnapshot(allConnections, hostLocation ?? {}, recentEvents);\n"
    "  }, [currentTab, allConnections, hostLocation, recentEvents]);",
    "  const liveSnapshot = useMemo(() => {\n"
    "    if (currentTab !== 'summary' || !allConnections) return null;\n"
    "    return buildTelemetryAiSnapshot(\n"
    "      allConnections,\n"
    "      hostLocation ?? {},\n"
    "      recentEvents,\n"
    "      historyEvents,\n"
    "      nowMs\n"
    "    );\n"
    "  }, [currentTab, allConnections, hostLocation, recentEvents, historyEvents, nowMs]);",
    "pass historyEvents and nowMs to liveSnapshot",
)

ov = replace_exact(
    ov,
    "    const sourceMap = allConnections ?? new Map<string, TrackedConnection>();\n"
    "    if (sourceMap.size === 0) {\n"
    "      setAiError('No active or decaying sockets to analyze yet.');\n"
    "      return;\n"
    "    }\n\n"
    "    const snapshot = buildTelemetryAiSnapshot(sourceMap, hostLocation ?? {}, recentEvents);",
    "    const sourceMap = allConnections ?? new Map<string, TrackedConnection>();\n"
    "    if (sourceMap.size === 0 && historyEvents.length === 0) {\n"
    "      setAiError('No active sockets or 10m history to analyze yet.');\n"
    "      return;\n"
    "    }\n\n"
    "    const snapshot = buildTelemetryAiSnapshot(\n"
    "      sourceMap,\n"
    "      hostLocation ?? {},\n"
    "      recentEvents,\n"
    "      historyEvents,\n"
    "      nowMs\n"
    "    );",
    "pass historyEvents in handleAnalyzeSnapshot",
)

ov = replace_exact(
    ov,
    "    const snapshot = buildTelemetryAiSnapshot(sourceMap, hostLocation ?? {}, recentEvents);",
    "    const snapshot = buildTelemetryAiSnapshot(\n"
    "      sourceMap,\n"
    "      hostLocation ?? {},\n"
    "      recentEvents,\n"
    "      historyEvents,\n"
    "      nowMs\n"
    "    );",
    "pass historyEvents in handleCopySnapshot",
)

ov = replace_exact(
    ov,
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
    "  };",
    "  const handleAnomalyAction = (anom: TelemetryAnomaly) => {\n"
    "    if (anom.kind === 'high-share' && anom.key.startsWith('proc:')) {\n"
    "      const procKey = anom.key.slice(5);\n"
    "      const matched = topTalkers?.processes.find((p) => p.key === procKey)?.label ?? procKey;\n"
    "      onSoloProcess?.(matched);\n"
    "      return;\n"
    "    }\n"
    "    if ((anom.kind === 'beaconing' || anom.kind === 'burst') && anom.process) {\n"
    "      onSoloProcess?.(anom.process);\n"
    "      return;\n"
    "    }\n"
    "    const targetConn = allConnections?.get(anom.key);\n"
    "    if (targetConn) {\n"
    "      setTab('inspector');\n"
    "      onInspectConnection?.(targetConn);\n"
    "    }\n"
    "  };",
    "handle beaconing/burst click in handleAnomalyAction",
)

ov = replace_exact(
    ov,
    "                    const isProc = anom.kind === 'high-share';",
    "                    const isProc =\n"
    "                      anom.kind === 'high-share' ||\n"
    "                      anom.kind === 'beaconing' ||\n"
    "                      anom.kind === 'burst';",
    "mark beaconing/burst pills as SOLO jump",
)

with open(ov_path, "w", encoding="utf-8") as f:
    f.write(ov)
print(f"Updated {ov_path}")

# --- 4. Update App.tsx ---
with open(app_path, "r", encoding="utf-8") as f:
    app = f.read()

app = replace_exact(
    app,
    "    recentEvents,\n",
    "    recentEvents,\n    historyEvents,\n",
    "destructure historyEvents in App.tsx",
)

app = replace_exact(
    app,
    "            recentEvents={recentEvents}\n",
    "            recentEvents={recentEvents}\n            historyEvents={historyEvents}\n",
    "pass historyEvents to TelemetryInspectDrawer",
)

with open(app_path, "w", encoding="utf-8") as f:
    f.write(app)
print(f"Updated {app_path}")

# --- 5. Append Vitest tests to telemetryTriage.test.ts ---
with open(test_path, "r", encoding="utf-8") as f:
    tests = f.read()

tests = replace_exact(
    tests,
    "import {\n"
    "  buildSnapshotPrompt,",
    "import {\n"
    "  HISTORY_WINDOW_MS,\n"
    "  appendHistoryEvent,\n"
    "  buildSnapshotPrompt,\n"
    "  detectBeaconingAndBursts,\n"
    "  type HistoricalConnectionEvent,",
    "import history helpers in telemetryTriage.test.ts",
)

extra_tests = """
describe('10-minute rolling history & beaconing/burst detection', () => {
  it('prunes events older than HISTORY_WINDOW_MS when appending', () => {
    const now = 1_000_000_000;
    const stale: HistoricalConnectionEvent = {
      openedAtMs: now - HISTORY_WINDOW_MS - 1000,
      process: 'curl',
      destIp: '1.1.1.1',
      destPort: 443,
      asnLabel: 'AS13335 Cloudflare',
      city: 'Sydney',
      country: 'AU',
    };

    const next = appendHistoryEvent([stale], makeOpenEvent({ process: 'firefox' }), now);
    expect(next).toHaveLength(1);
    expect(next[0].process).toBe('firefox');
  });

  it('detects steady periodic beaconing in 10m history', () => {
    const base = 2_000_000_000;
    const history: HistoricalConnectionEvent[] = [0, 30_000, 60_000, 90_000, 120_000].map(
      (offset) => ({
        openedAtMs: base + offset,
        process: 'updater',
        destIp: '198.51.100.42',
        destPort: 443,
        asnLabel: 'AS64500 ExampleNet',
        city: 'Ashburn',
        country: 'US',
      })
    );

    const diag = detectBeaconingAndBursts(history, base + 125_000);
    expect(diag.totalOpened).toBe(5);
    expect(diag.anomalies).toHaveLength(1);
    expect(diag.anomalies[0].kind).toBe('beaconing');
    expect(diag.anomalies[0].label).toBe('BEACON ~30s');
  });

  it('detects irregular high-frequency bursts and attaches window10m to AI snapshots', () => {
    const base = 3_000_000_000;
    const offsets = [0, 500, 1200, 15_000, 16_000, 16_500, 80_000, 81_000];
    const history: HistoricalConnectionEvent[] = offsets.map((offset) => ({
      openedAtMs: base + offset,
      process: 'stremio',
      destIp: '203.0.113.9',
      destPort: 6881,
      asnLabel: 'AS13335 Cloudflare',
      city: 'Frankfurt',
      country: 'DE',
    }));

    const snapshot = buildTelemetryAiSnapshot(
      new Map(),
      { city: 'Sault Ste. Marie', country: 'CA' },
      [],
      history,
      base + 82_000
    );

    expect(snapshot.anomalies.some((a) => a.kind === 'burst' && a.label === 'BURST ×8')).toBe(
      true
    );
    expect(snapshot.window10m?.totalOpened).toBe(8);
    expect(snapshot.window10m?.uniqueDestinations).toBe(1);
  });
});
"""

if "10-minute rolling history" not in tests:
    tests = tests.rstrip() + "\n" + extra_tests
    with open(test_path, "w", encoding="utf-8") as f:
        f.write(tests)
    print(f"Updated {test_path}")
PY

(
  cd "$WEB_DIR"
  npm test -- --run
  npm run lint
  npm run build
)