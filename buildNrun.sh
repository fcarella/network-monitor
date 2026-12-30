#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${REPO_DIR}/daemon/netmon-daemon"
BUILD_DIR="${DAEMON_DIR}/build"
UNIT_SRC="${DAEMON_DIR}/systemd/netmon-daemon-fc.service"
UNIT_DST="/etc/systemd/system/netmon-daemon-fc.service"
SYSCONFIG_FILE="/etc/sysconfig/netmon-daemon-fc"
WEB_DIR="${REPO_DIR}/web"
WEB_DEPLOY_DIR="/opt/netmon/web"
HTTP_PORT="8081"
WS_PORT="8080"
VITE_PORT="5173"

RUN_BUILD=true
RUN_TESTS=true
RUN_DEV=true

usage() {
  cat << 'USAGE'
Usage: ./buildNrun.sh [options]

Builds netmon-daemon-fc, netmon-cli, and web/dist; deploys and restarts
netmon-daemon-fc.service (serving :8080 ws + :8081 http); then starts Vite (:5173).

Options:
  --no-dev, 8081    Build/deploy and run daemon on :8081 only (do not start Vite :5173)
  --dev-only, 5173  Ensure daemon is active and start Vite :5173 without rebuilding
  --skip-tests      Skip CTest and Vitest during build
  -h, --help        Show this help
USAGE
}

for arg in "$@"; do
  case "${arg}" in
    all)
      ;;
    --no-dev|8081)
      RUN_DEV=false
      ;;
    --dev-only|5173)
      RUN_BUILD=false
      RUN_TESTS=false
      ;;
    --skip-tests)
      RUN_TESTS=false
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Unknown option: %s\n\n' "${arg}" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if "${RUN_BUILD}"; then
  printf '\n==> [1/4] Building daemon & netmon-cli...\n'
  cmake -B "${BUILD_DIR}" -S "${DAEMON_DIR}" -G Ninja
  cmake --build "${BUILD_DIR}"

  if "${RUN_TESTS}"; then
    printf '\n==> [2/4] Running backend tests (CTest)...\n'
    ctest --test-dir "${BUILD_DIR}" --output-on-failure
  fi

  printf '\n==> [3/4] Building frontend (web/dist)...\n'
  if [[ ! -d "${WEB_DIR}/node_modules" ]]; then
    (cd "${WEB_DIR}" && npm install)
  fi
  if "${RUN_TESTS}"; then
    (cd "${WEB_DIR}" && npm test && npm run lint && npm run build)
  else
    (cd "${WEB_DIR}" && npm run build)
  fi

  if [[ ! -f "${WEB_DIR}/dist/index.html" ]]; then
    printf 'Error: %s/dist/index.html not found after build.\n' "${WEB_DIR}" >&2
    exit 1
  fi

  printf '\n==> [4/4] Installing binaries, web assets, and restarting systemd service...\n'
  sudo cmake --install "${BUILD_DIR}" --prefix /usr/local
  sudo restorecon -v /usr/local/bin/netmon-daemon-fc /usr/local/bin/netmon-cli

  sudo install -d -m 0755 "${WEB_DEPLOY_DIR}"
  sudo find "${WEB_DEPLOY_DIR}" -mindepth 1 -delete
  sudo cp -a "${WEB_DIR}/dist/." "${WEB_DEPLOY_DIR}/"
  sudo chmod -R a+rX "${WEB_DEPLOY_DIR}"

  NEED_RELOAD=false
  if [[ ! -f "${UNIT_DST}" ]] || ! cmp -s "${UNIT_SRC}" "${UNIT_DST}"; then
    sudo install -m 0644 "${UNIT_SRC}" "${UNIT_DST}"
    NEED_RELOAD=true
  fi

  if ! sudo grep -qs -- '--web-root' "${SYSCONFIG_FILE}"; then
    printf 'Writing %s with --web-root %s --http-port %s...\n' \
      "${SYSCONFIG_FILE}" "${WEB_DEPLOY_DIR}" "${HTTP_PORT}"
    printf 'NETMON_OPTS="--web-root %s --http-port %s"\n' \
      "${WEB_DEPLOY_DIR}" "${HTTP_PORT}" | sudo tee "${SYSCONFIG_FILE}" > /dev/null
  else
    printf 'Keeping existing %s (already sets --web-root).\n' "${SYSCONFIG_FILE}"
  fi

  if "${NEED_RELOAD}"; then
    sudo systemctl daemon-reload
  fi

  sudo systemctl enable netmon-daemon-fc.service >/dev/null
  sudo systemctl restart netmon-daemon-fc.service
else
  printf '\n==> Ensuring netmon-daemon-fc.service is running...\n'
  if ! systemctl is-active --quiet netmon-daemon-fc.service; then
    sudo systemctl start netmon-daemon-fc.service
  fi
fi

printf '\n==================================================\n'
printf '  Daemon status : %s\n' "$(systemctl is-active netmon-daemon-fc.service)"
printf '  Built UI      : http://localhost:%s\n' "${HTTP_PORT}"
printf '  Display Mode  : http://localhost:%s/?mode=display\n' "${HTTP_PORT}"
printf '  WebSocket     : ws://localhost:%s  (data stream only)\n' "${WS_PORT}"
if "${RUN_DEV}"; then
  printf '  Vite Dev UI   : http://localhost:%s\n' "${VITE_PORT}"
fi
printf '==================================================\n\n'

if "${RUN_DEV}"; then
  if [[ ! -d "${WEB_DIR}/node_modules" ]]; then
    (cd "${WEB_DIR}" && npm install)
  fi
  if ss -tlnH | grep -q ":${VITE_PORT}[[:space:]]"; then
    printf 'Warning: port %s is already listening; Vite may pick the next free port.\n\n' "${VITE_PORT}"
  fi
  printf 'Starting Vite dev server (Ctrl+C stops Vite only; daemon stays active on :%s/:%s)...\n' \
    "${WS_PORT}" "${HTTP_PORT}"
  cd "${WEB_DIR}"
  exec npm run dev
fi
