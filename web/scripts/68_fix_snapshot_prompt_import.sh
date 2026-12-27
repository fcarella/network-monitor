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

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    src = f.read()

old = "  buildSocketExplainPrompt,\n"
new = "  buildSnapshotPrompt,\n  buildSocketExplainPrompt,\n"

if "buildSnapshotPrompt," not in src:
    count = src.count(old)
    if count != 1:
        raise RuntimeError(f"Expected 1 match for import block, found {count}")
    src = src.replace(old, new, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(src)
    print(f"Updated {path}")
else:
    print(f"Import already present in {path}")
PY

(
  cd "$WEB_DIR"
  npm run build
  npm run lint
  npm test -- --run
)