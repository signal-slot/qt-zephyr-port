# opcua-min: Qt OPC UA with its open62541 backend against open62541's own
# server: endpoints, connect, read, write, a refused write, monitoring and
# disconnect over the loopback address. Prints PASS or FAIL.
# tools/check-native-sim.sh (no threads) and tools/check-qemu-network.sh
# (threads) run it; main.cpp says where the server runs.
#
# Not an ordinary Qt app: the server code uses open62541's header from the
# Qt OPC UA sources (QT_SOURCE_DIR), and its functions come from the copy
# of open62541 in Qt's static open62541 plugin, so it links only with a
# static Qt that has Qt's bundled open62541.
cmake_minimum_required(VERSION 3.16)
project(opcua_min LANGUAGES C CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Network OpcUa)
qt_standard_project_setup(REQUIRES 6.5)

if(NOT DEFINED ENV{QT_SOURCE_DIR})
    message(FATAL_ERROR "opcua-min: set QT_SOURCE_DIR to the Qt sources (for open62541.h)")
endif()
set(open62541_dir "$ENV{QT_SOURCE_DIR}/qtopcua/src/3rdparty/open62541")

qt_add_executable(opcua_min main.cpp opcua_min_server.c)
target_include_directories(opcua_min PRIVATE "${open62541_dir}")
target_link_libraries(opcua_min PRIVATE Qt6::Core Qt6::Network Qt6::OpcUa)
