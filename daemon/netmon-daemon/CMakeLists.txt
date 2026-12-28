cmake_minimum_required(VERSION 3.22)
project(netmon-daemon-fc LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Export compile commands for clangd / VS Code IntelliSense
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(Qt6 REQUIRED COMPONENTS Core Network WebSockets Test)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MAXMIND REQUIRED libmaxminddb)

include(CTest)
include(GNUInstallDirs)
qt_standard_project_setup()

# Shared core library reused by both netmon-daemon-fc and CTest unit suites
add_library(netmon-core STATIC
    src/TelemetryServer.h
    src/TelemetryServer.cpp
    src/GeoResolver.h
    src/GeoResolver.cpp
    src/ConnectionMonitor.h
    src/ConnectionMonitor.cpp
    src/HostOriginResolver.h
    src/HostOriginResolver.cpp
    src/SystemdNotifier.h
    src/SystemdNotifier.cpp
)

target_link_libraries(netmon-core PUBLIC
    Qt6::Core
    Qt6::Network
    Qt6::WebSockets
    ${MAXMIND_LIBRARIES}
)

target_include_directories(netmon-core PUBLIC
    ${MAXMIND_INCLUDE_DIRS}
    ${CMAKE_CURRENT_SOURCE_DIR}/src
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
endif()

# Keep compile_commands.json symlinked in root so language servers never break
if(EXISTS "${CMAKE_BINARY_DIR}/compile_commands.json")
    file(CREATE_LINK
        "${CMAKE_BINARY_DIR}/compile_commands.json"
        "${CMAKE_SOURCE_DIR}/compile_commands.json"
        COPY_ON_ERROR SYMBOLIC)
endif()
