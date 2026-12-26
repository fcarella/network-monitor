#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${WEB_DIR}"

npm pkg set scripts.test="vitest run"
npm pkg set scripts.test:watch="vitest"
npm install -D vitest

echo "Configured Vitest in package.json and installed vitest."