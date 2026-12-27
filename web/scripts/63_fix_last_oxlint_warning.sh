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

python3 - "$WEB_DIR/src/hooks/useNetworkTelemetry.ts" <<'PY'
import sys

def replace_exact(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected exactly 1 match for {label}, found {count}")
    return text.replace(old, new, 1)

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    src = f.read()

src = replace_exact(
    src,
    "    setStatus('connecting');\n    const ws = new WebSocket(wsUrl);",
    "    const ws = new WebSocket(wsUrl);",
    "remove sync setStatus in connect",
)

src = replace_exact(
    src,
    "  useEffect(() => {\n"
    "    connectRef.current = connect;\n"
    "  }, [connect]);",
    "  const reconnectNow = useCallback(() => {\n"
    "    setStatus('connecting');\n"
    "    connect();\n"
    "  }, [connect]);\n\n"
    "  useEffect(() => {\n"
    "    connectRef.current = reconnectNow;\n"
    "  }, [reconnectNow]);",
    "add reconnectNow and wire connectRef",
)

src = replace_exact(
    src,
    "    reconnectNow: connect,",
    "    reconnectNow,",
    "expose reconnectNow",
)

with open(path, "w", encoding="utf-8") as f:
    f.write(src)
print(f"Patched {path}")
PY

(
  cd "$WEB_DIR"
  npm run build
  npm run lint
  npm test -- --run
)