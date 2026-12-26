#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${REPO_ROOT}/.gitignore"
# CMake / C++ / Qt6 build & language-server artifacts
build/
builds/
cmake-build-*/
CMakeFiles/
CMakeCache.txt
CMakeLists.txt.user*
Testing/
compile_commands.json
.cache/
*.o
*.obj
*.a
*.so
*.so.*

# Node / Vite / TypeScript / Vitest
node_modules/
dist/
dist-ssr/
coverage/
.vite/
*.tsbuildinfo
*.local

# Environment & secrets
.env
.env.*
!.env.example

# Context dumps & editor / OS noise
ai_prompt-*.txt
.vscode/
.idea/
*.swp
*.swo
*~
.directory
EOF

echo "Created root .gitignore"