#!/usr/bin/env bash
set -euo pipefail

if [[ ! -f "ROADMAP.md" ]]; then
  echo "Error: Run from the repository root containing ROADMAP.md." >&2
  exit 1
fi

python3 - "ROADMAP.md" <<'PY'
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    src = f.read()

old_ts = "**Last Update:** 2026-12-27 14:24 EST"
new_ts = "**Last Update:** 2026-12-27 16:30 EST"
if src.count(old_ts) != 1:
    raise RuntimeError("Could not locate expected Last Update timestamp in ROADMAP.md")
src = src.replace(old_ts, new_ts, 1)

old_line = "- [x] Unit tests: CTest (daemon parser/filter/GeoIP tests) and Vitest (frontend trunking/decay logic)"
new_line = "- [x] Unit tests: CTest (daemon parser/filter/GeoIP tests) and Vitest (20 tests across 3 suites: trunking/decay, triage/ports/mute, and Ollama streaming client)"
if src.count(old_line) != 1:
    raise RuntimeError("Could not locate expected Vitest line in ROADMAP.md")
src = src.replace(old_line, new_line, 1)

with open(path, "w", encoding="utf-8") as f:
    f.write(src)

print(f"Updated {path}")
PY