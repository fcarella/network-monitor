#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

python3 - "${REPO_ROOT}/README.md" << 'PYEOF'
import sys
from pathlib import Path

readme = Path(sys.argv[1])
text = readme.read_text(encoding="utf-8")

old_section = "### Demo Video\n- **[Watch Demo Video (`video-small.mp4`)](./video-small.mp4)**"
new_section = "### Demo\n![Network Monitor Demo](./demo.gif)"
if old_section not in text:
    raise SystemExit("Expected Demo Video section not found in README.md")
text = text.replace(old_section, new_section, 1)

old_tree = "└── video-small.mp4             # Demo recording"
new_tree = "└── demo.gif                    # Demo animation"
if old_tree in text:
    text = text.replace(old_tree, new_tree, 1)

readme.write_text(text, encoding="utf-8")
PYEOF

echo "Updated README.md to embed ./demo.gif"