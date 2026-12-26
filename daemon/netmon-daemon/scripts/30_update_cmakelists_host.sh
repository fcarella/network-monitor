#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DAEMON_DIR="${1:-$(cd -- "${SCRIPT_DIR}/.." && pwd)}"
TARGET_FILE="${DAEMON_DIR}/CMakeLists.txt"

echo "Updating ${TARGET_FILE}..."

cat << 'EOF_CMAKE' > "${TARGET_FILE}"
cmake_minimum_required(VERSION 3.22)
project(netmon-daemon LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Export compile commands for clangd / VS Code IntelliSense
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(Qt6 REQUIRED COMPONENTS Core Network WebSockets)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MAXMIND REQUIRED libmaxminddb)

qt_standard_project_setup()

add_executable(netmon-daemon
    src/main.cpp
    src/TelemetryServer.h
    src/TelemetryServer.cpp
    src/GeoResolver.h
    src/GeoResolver.cpp
    src/ConnectionMonitor.h
    src/ConnectionMonitor.cpp
    src/HostOriginResolver.h
    src/HostOriginResolver.cpp
)

target_link_libraries(netmon-daemon PRIVATE
    Qt6::Core
    Qt6::Network
    Qt6::WebSockets
    ${MAXMIND_LIBRARIES}
)

target_include_directories(netmon-daemon PRIVATE
    ${MAXMIND_INCLUDE_DIRS}
    ${CMAKE_CURRENT_SOURCE_DIR}/src
)

# Keep compile_commands.json symlinked in root so language servers never break
if(EXISTS "${CMAKE_BINARY_DIR}/compile_commands.json")
    file(CREATE_LINK
        "${CMAKE_BINARY_DIR}/compile_commands.json"
        "${CMAKE_SOURCE_DIR}/compile_commands.json"
        COPY_ON_ERROR SYMBOLIC)
endif()
EOF_CMAKE

echo "Done. ${TARGET_FILE} updated successfully."