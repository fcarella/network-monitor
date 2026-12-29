cmake_minimum_required(VERSION 3.22)
project(netmon-daemon-fc LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Export compile commands for clangd / VS Code IntelliSense
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(Qt6 REQUIRED COMPONENTS Core Network WebSockets Test)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MAXMIND REQUIRED libmaxminddb)
pkg_check_modules(LIBBPF REQUIRED libbpf)
find_program(CLANG_EXECUTABLE clang REQUIRED)
find_program(BPFTOOL_EXECUTABLE bpftool REQUIRED)

if(CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|amd64|AMD64")
    set(BPF_TARGET_ARCH "x86")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64|arm64|ARM64")
    set(BPF_TARGET_ARCH "arm64")
else()
    set(BPF_TARGET_ARCH "${CMAKE_SYSTEM_PROCESSOR}")
endif()

set(VMLINUX_BTF "/sys/kernel/btf/vmlinux")
set(VMLINUX_HEADER "${CMAKE_CURRENT_BINARY_DIR}/vmlinux.h")
set(BPF_SRC "${CMAKE_CURRENT_SOURCE_DIR}/bpf/netmon_sock.bpf.c")
set(BPF_ABI_HEADER "${CMAKE_CURRENT_SOURCE_DIR}/bpf/netmon_sock_event.h")
set(BPF_OBJ "${CMAKE_CURRENT_BINARY_DIR}/netmon_sock.bpf.o")
set(BPF_SKEL "${CMAKE_CURRENT_BINARY_DIR}/netmon_sock.skel.h")

add_custom_command(
    OUTPUT "${VMLINUX_HEADER}"
    COMMAND sh -c "'${BPFTOOL_EXECUTABLE}' btf dump file '${VMLINUX_BTF}' format c > '${VMLINUX_HEADER}'"
    DEPENDS "${VMLINUX_BTF}"
    COMMENT "Generating CO-RE vmlinux.h from ${VMLINUX_BTF}"
    VERBATIM
)

add_custom_command(
    OUTPUT "${BPF_OBJ}"
    COMMAND "${CLANG_EXECUTABLE}" -g -O2 -Wall -Wextra -Werror
            -target bpf "-D__TARGET_ARCH_${BPF_TARGET_ARCH}"
            -isystem "${CMAKE_CURRENT_BINARY_DIR}"
            "-I${CMAKE_CURRENT_SOURCE_DIR}/bpf"
            -c "${BPF_SRC}" -o "${BPF_OBJ}"
    DEPENDS "${BPF_SRC}" "${BPF_ABI_HEADER}" "${VMLINUX_HEADER}"
    COMMENT "Compiling eBPF CO-RE object netmon_sock.bpf.o"
    VERBATIM
)

add_custom_command(
    OUTPUT "${BPF_SKEL}"
    COMMAND sh -c "'${BPFTOOL_EXECUTABLE}' gen skeleton '${BPF_OBJ}' > '${BPF_SKEL}'"
    DEPENDS "${BPF_OBJ}"
    COMMENT "Generating libbpf skeleton netmon_sock.skel.h"
    VERBATIM
)

include(CTest)
include(GNUInstallDirs)
qt_standard_project_setup()

# Shared core library reused by both netmon-daemon-fc and CTest unit suites
add_library(netmon-core STATIC
    src/TelemetryServer.h
    src/TelemetryServer.cpp
    src/StaticAssetServer.h
    src/StaticAssetServer.cpp
    src/GeoResolver.h
    src/GeoResolver.cpp
    src/ConnectionMonitor.h
    src/ConnectionMonitor.cpp
    src/HostOriginResolver.h
    src/HostOriginResolver.cpp
    src/SystemdNotifier.h
    src/SystemdNotifier.cpp
    src/EbpfMonitor.h
    src/EbpfMonitor.cpp
    "${BPF_SKEL}"
)

target_link_libraries(netmon-core PUBLIC
    Qt6::Core
    Qt6::Network
    Qt6::WebSockets
    ${MAXMIND_LIBRARIES}
    ${LIBBPF_LIBRARIES}
)

target_include_directories(netmon-core PUBLIC
    ${MAXMIND_INCLUDE_DIRS}
    ${LIBBPF_INCLUDE_DIRS}
    ${CMAKE_CURRENT_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}/bpf
    ${CMAKE_CURRENT_BINARY_DIR}
)

add_executable(netmon-daemon-fc
    src/main.cpp
)

target_link_libraries(netmon-daemon-fc PRIVATE
    netmon-core
)

# Shared CLI telemetry model reused by netmon-cli and CTest
add_library(netmon-cli-core STATIC
    src/cli/CliTelemetryModel.h
    src/cli/CliTelemetryModel.cpp
)

target_link_libraries(netmon-cli-core PUBLIC
    Qt6::Core
)

target_include_directories(netmon-cli-core PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/src/cli
)

add_executable(netmon-cli
    src/cli/main.cpp
)

target_link_libraries(netmon-cli PRIVATE
    netmon-cli-core
    Qt6::Network
)

install(TARGETS netmon-daemon-fc netmon-cli
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
)

if(BUILD_TESTING)
    add_executable(test_connection_monitor
        tests/TestConnectionMonitor.cpp
    )
    target_link_libraries(test_connection_monitor PRIVATE
        netmon-core
        Qt6::Test
    )
    add_test(NAME ConnectionMonitorTest COMMAND test_connection_monitor)

    add_executable(test_geo_and_server
        tests/TestGeoAndServer.cpp
    )
    target_link_libraries(test_geo_and_server PRIVATE
        netmon-core
        Qt6::Test
    )
    add_test(NAME GeoAndServerTest COMMAND test_geo_and_server)

    add_executable(test_cli_model
        tests/TestCliModel.cpp
    )
    target_link_libraries(test_cli_model PRIVATE
        netmon-cli-core
        Qt6::Test
    )
    add_test(NAME CliModelTest COMMAND test_cli_model)

    add_executable(test_ebpf_monitor
        tests/TestEbpfMonitor.cpp
    )
    target_link_libraries(test_ebpf_monitor PRIVATE
        netmon-core
        Qt6::Test
    )
    add_test(NAME EbpfMonitorTest COMMAND test_ebpf_monitor)

    add_executable(test_tls_and_static_server
        tests/TestTlsAndStaticServer.cpp
    )
    target_link_libraries(test_tls_and_static_server PRIVATE
        netmon-core
        Qt6::Test
    )
    add_test(NAME TlsAndStaticServerTest COMMAND test_tls_and_static_server)
endif()

# Keep compile_commands.json symlinked in root so language servers never break
if(EXISTS "${CMAKE_BINARY_DIR}/compile_commands.json")
    file(CREATE_LINK
        "${CMAKE_BINARY_DIR}/compile_commands.json"
        "${CMAKE_SOURCE_DIR}/compile_commands.json"
        COPY_ON_ERROR SYMBOLIC)
endif()
