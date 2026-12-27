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

python3 - "$WEB_DIR/src/hooks/useNetworkTelemetry.ts" "$WEB_DIR/src/components/NetworkGlobe.tsx" <<'PY'
import sys

def replace_exact(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected exactly 1 match for {label}, found {count}")
    return text.replace(old, new, 1)

# --- 1. Fix useNetworkTelemetry.ts ---
hook_path = sys.argv[1]
with open(hook_path, "r", encoding="utf-8") as f:
    hook = f.read()

hook = replace_exact(
    hook,
    "  const pendingEventsRef = useRef<ConnectionOpenEvent[]>([]);\n\n  isStreamPausedRef.current = isStreamPaused;",
    "  const pendingEventsRef = useRef<ConnectionOpenEvent[]>([]);\n"
    "  const connectRef = useRef<() => void>(() => {});\n\n"
    "  useEffect(() => {\n"
    "    isStreamPausedRef.current = isStreamPaused;\n"
    "  }, [isStreamPaused]);",
    "isStreamPausedRef sync",
)

hook = replace_exact(
    hook,
    "      reconnectTimeoutRef.current = window.setTimeout(connect, 2000);",
    "      reconnectTimeoutRef.current = window.setTimeout(() => connectRef.current(), 2000);",
    "connect recursive timeout",
)

hook = replace_exact(
    hook,
    "  useEffect(() => {\n    connect();\n",
    "  useEffect(() => {\n"
    "    connectRef.current = connect;\n"
    "  }, [connect]);\n\n"
    "  useEffect(() => {\n    connect();\n",
    "connectRef sync effect",
)

with open(hook_path, "w", encoding="utf-8") as f:
    f.write(hook)
print(f"Patched {hook_path}")

# --- 2. Fix NetworkGlobe.tsx ---
globe_path = sys.argv[2]
with open(globe_path, "r", encoding="utf-8") as f:
    globe = f.read()

globe = replace_exact(
    globe,
    "  modeRef.current = mode;\n"
    "  hostLocationRef.current = hostLocation;\n"
    "  onInspectTargetRef.current = onInspectTarget;\n"
    "  onFocusHostRef.current = onFocusHost;",
    "  useEffect(() => {\n"
    "    modeRef.current = mode;\n"
    "    hostLocationRef.current = hostLocation;\n"
    "    onInspectTargetRef.current = onInspectTarget;\n"
    "    onFocusHostRef.current = onFocusHost;\n"
    "  }, [mode, hostLocation, onInspectTarget, onFocusHost]);",
    "NetworkGlobe ref syncs",
)

globe = replace_exact(
    globe,
    "    const container = containerRef.current;\n    if (!container) return;",
    "    const container = containerRef.current;\n"
    "    const arcMeshMap = arcMeshMapRef.current;\n"
    "    if (!container) return;",
    "capture arcMeshMap in effect",
)

globe = replace_exact(
    globe,
    "      arcMeshMapRef.current.clear();",
    "      arcMeshMap.clear();",
    "use captured arcMeshMap in cleanup",
)

with open(globe_path, "w", encoding="utf-8") as f:
    f.write(globe)
print(f"Patched {globe_path}")
PY

(
  cd "$WEB_DIR"
  npm run build
  npm run lint
  npm test -- --run
)