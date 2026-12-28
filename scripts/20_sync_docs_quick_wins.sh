#!/usr/bin/env bash
set -euo pipefail

if [[ ! -f "ROADMAP.md" || ! -f "README.md" || ! -f "AI_ARCHITECTURE.md" ]]; then
  echo "Error: Run from the repository root containing ROADMAP.md, README.md, and AI_ARCHITECTURE.md." >&2
  exit 1
fi

python3 - "ROADMAP.md" "README.md" "AI_ARCHITECTURE.md" <<'PY'
import sys

def replace_exact(text: str, old: str, new: str, label: str) -> str:
    if new in text:
        return text
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected 1 match for {label}, found {count}")
    return text.replace(old, new, 1)

roadmap_path, readme_path, arch_path = sys.argv[1:4]

# --- 1. Update ROADMAP.md ---
with open(roadmap_path, "r", encoding="utf-8") as f:
    rm = f.read()

rm = replace_exact(
    rm,
    "**Last Update:** 2026-12-27 16:30 EST",
    "**Last Update:** 2026-12-27 16:44 EST",
    "ROADMAP timestamp",
)

rm = replace_exact(
    rm,
    "- [x] `useNetworkTelemetry` hook: WebSocket auto-reconnect + manual `RETRY NOW`, 3s alpha decay fade-out, traffic-share thermal grading, connection trunking, and process solo/mute filtering",
    "- [x] `useNetworkTelemetry` hook: WebSocket auto-reconnect + manual `RETRY NOW`, 3s alpha decay fade-out, traffic-share thermal grading, connection trunking, process solo/mute filtering, host/VPN pin override (`netmon.hostOverride` / `?hostLat=&hostLng=`), and 10-minute rolling history ring",
    "ROADMAP hook bullet",
)

rm = replace_exact(
    rm,
    "  - **Display Mode** (`D` / `?mode=display`): minimalist ambient pill, ambient top-right clock, and `[F]` fullscreen toggle",
    "  - **Display Mode** (`D` / `?mode=display`): minimalist ambient pill, ambient top-right clock, `[F]` fullscreen toggle, and 4s inactivity auto-fade",
    "ROADMAP display bullet",
)

rm = replace_exact(
    rm,
    "- [x] Local privacy-first AI telemetry triage (`AI ANALYST` in `SUMMARY` + per-socket `EXPLAIN` via Ollama `qwen3:1.7b`, clickable heuristic anomaly flags, expandable `380px ↔ 540px` drawer, formatted output, and `COPY` / `COPY PROMPT` export)",
    "- [x] Local privacy-first AI telemetry triage (`AI ANALYST` in `SUMMARY` + per-socket `EXPLAIN` via Ollama `qwen3:1.7b`, 10m rolling history beaconing/burst detection, clickable heuristic anomaly flags, expandable `380px ↔ 540px` drawer, formatted output, and `COPY` / `COPY PROMPT` export)",
    "ROADMAP AI bullet",
)

rm = replace_exact(
    rm,
    "- [ ] Auto-fade minimalist pill after mouse inactivity",
    "- [x] Auto-fade minimalist pill after mouse inactivity",
    "ROADMAP check off auto-fade pill",
)

rm = replace_exact(
    rm,
    "- [x] Unit tests: CTest (daemon parser/filter/GeoIP tests) and Vitest (20 tests across 3 suites: trunking/decay, triage/ports/mute, and Ollama streaming client)",
    "- [x] Unit tests: CTest (daemon parser/filter/GeoIP tests) and Vitest (23 tests across 3 suites: trunking/decay, triage/ports/mute/beaconing, and Ollama streaming client)",
    "ROADMAP Vitest count",
)

with open(roadmap_path, "w", encoding="utf-8") as f:
    f.write(rm)
print(f"Updated {roadmap_path}")

# --- 2. Update README.md ---
with open(readme_path, "r", encoding="utf-8") as f:
    rd = f.read()

rd = replace_exact(
    rd,
    "Full-bleed globe with thicker glowing conduits, pulsing rings, hidden city labels, smart pendulum camera sweep, ambient top-right local clock + `[F]` fullscreen toggle, and the minimalist frosted status pill.",
    "Full-bleed globe with thicker glowing conduits, pulsing rings, hidden city labels, smart pendulum camera sweep, ambient top-right local clock + `[F]` fullscreen toggle, and the minimalist frosted status pill (auto-fades after 4s of inactivity).",
    "README Display Mode description",
)

rd = replace_exact(
    rd,
    "| **`SUMMARY` & `AI ANALYST`** | Open the Top 5 Processes / Top 5 ASNs panel, clickable heuristic anomaly flags (`UPLOAD >2× DOWN`, `UNATTRIBUTED PID`, notable ports like `:6881 [P2P]` / `:8080 [ALT-HTTP]`), expandable `⤢ EXPAND` reader (`380px ↔ 540px`), local Ollama streaming triage (`ANALYZE SNAPSHOT` / `EXPLAIN`), and `COPY` / `COPY PROMPT` buttons |",
    "| **`HOST:` Pin Override** | Click `HOST:` in the top bar (or pass `?hostLat=...&hostLng=...&hostCity=...`) to pin your physical city while keeping your active VPN exit visible |\n"
    "| **`SUMMARY` & `AI ANALYST`** | Open the Top 5 Processes / Top 5 ASNs panel, 10m rolling beaconing/burst detection, clickable heuristic anomaly flags (`BEACON`, `BURST`, `UPLOAD >2× DOWN`, `UNATTRIBUTED PID`, notable ports like `:6881 [P2P]` / `:8080 [ALT-HTTP]`), expandable `⤢ EXPAND` reader (`380px ↔ 540px`), local Ollama streaming triage (`ANALYZE SNAPSHOT` / `EXPLAIN`), and `COPY` / `COPY PROMPT` buttons |",
    "README controls table",
)

rd = replace_exact(
    rd,
    "│   │   └── utils/              # telemetryModel.ts, telemetryModel.test.ts, ollamaClient.ts",
    "│   │   └── utils/              # telemetryModel.ts, telemetryModel.test.ts, telemetryTriage.test.ts, ollamaClient.ts, ollamaClient.test.ts",
    "README utils tree",
)

with open(readme_path, "w", encoding="utf-8") as f:
    f.write(rd)
print(f"Updated {readme_path}")

# --- 3. Update AI_ARCHITECTURE.md ---
with open(arch_path, "r", encoding="utf-8") as f:
    ar = f.read()

ar = replace_exact(
    ar,
    "     │    │                        solo/mute process filters, coordinate trunking, Top Talkers, inspect/focus)",
    "     │    │                        solo/mute process filters, host/VPN pin override, 10m history ring,\n"
    "     │    │                        coordinate trunking, Top Talkers, inspect/focus)",
    "AI_ARCHITECTURE hook tree",
)

ar = replace_exact(
    ar,
    '- **Frontend I/O:** Inbound WebSocket `ws://localhost:8080`; runtime `fetch()` of country GeoJSON from `https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson`; optional on-demand `POST http://127.0.0.1:11434/api/chat` to local Ollama (`OLLAMA_ORIGINS` required for browser origin). Persists only `localStorage["netmon.ollamaModel"]` (no telemetry persistence).',
    '- **Frontend I/O:** Inbound WebSocket `ws://localhost:8080`; runtime `fetch()` of country GeoJSON from `https://cdn.jsdelivr.net/gh/vasturiano/globe.gl/example/datasets/ne_110m_admin_0_countries.geojson`; optional on-demand `POST http://127.0.0.1:11434/api/chat` to local Ollama (`OLLAMA_ORIGINS` required for browser origin). Persists only UI preferences `localStorage["netmon.ollamaModel"]` and `localStorage["netmon.hostOverride"]` (no telemetry persistence).',
    "AI_ARCHITECTURE Frontend I/O",
)

ar = replace_exact(
    ar,
    "Exposes `mutedProcesses` (`toggleMuteProcess`, `clearMutedProcesses`), `isStreamPaused` (`toggleStreamPaused`, `pausedBufferedCount`), `topTalkers`, `reconnectNow`, and `connections`.",
    "Exposes `mutedProcesses` (`toggleMuteProcess`, `clearMutedProcesses`), `isStreamPaused` (`toggleStreamPaused`, `pausedBufferedCount`), `hostOverride` (`setHostOverride`), `historyEvents` (10m / 300-cap ring), `topTalkers`, `reconnectNow`, and `connections`.",
    "AI_ARCHITECTURE hook contract",
)

ar = replace_exact(
    ar,
    "  - `buildTelemetryAiSnapshot()`, `buildSnapshotPrompt()`, `buildSocketExplainPrompt()`, `formatSnapshotForClipboard()`: deterministic heuristic flagging (`port`, `upload-heavy`, `unattributed`, `high-share`) + ~400–700 token snapshots for local LLM triage.",
    "  - `appendHistoryEvent()`, `detectBeaconingAndBursts()`, `buildTelemetryAiSnapshot()`, `buildSnapshotPrompt()`, `buildSocketExplainPrompt()`, `formatSnapshotForClipboard()`: 10-minute rolling history (`HISTORY_WINDOW_MS`, `MAX_HISTORY_RECORDS`), deterministic heuristic flagging (`beaconing`, `burst`, `port`, `upload-heavy`, `unattributed`, `high-share`), and ~400–700 token snapshots for local LLM triage.",
    "AI_ARCHITECTURE telemetryModel contract",
)

ar = replace_exact(
    ar,
    "- Build / Lint / Test / Preview: `npm run build` (`tsc -b && vite build`), `npm run lint` (`oxlint` — 0 warnings/errors), `npm test` (`vitest run --run`), `npm run preview`.",
    "- Build / Lint / Test / Preview: `npm run build` (`tsc -b && vite build`), `npm run lint` (`oxlint` — 0 warnings/errors), `npm test` (`vitest run --run` — 23 tests across 3 suites), `npm run preview`.",
    "AI_ARCHITECTURE test summary",
)

with open(arch_path, "w", encoding="utf-8") as f:
    f.write(ar)
print(f"Updated {arch_path}")
PY