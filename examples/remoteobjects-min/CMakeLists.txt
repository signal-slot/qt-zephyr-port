# remoteobjects-min: QtRemoteObjects, on Zephyr. A host (the source of an
# object) and a node (its replica) in one application, over the TCP
# backend on the loopback address: the replica gets the state of the
# source, a change of the source reaches the replica, and a slot called on
# the replica runs on the source. The TCP backend is the only one without
# local sockets (qtremoteobjects-for-zephyr). Prints PASS or FAIL.
# tools/check-native-sim.sh runs it.
cmake_minimum_required(VERSION 3.16)
project(remoteobjects_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Network RemoteObjects)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(remoteobjects_min main.cpp)
qt6_add_repc_sources(remoteobjects_min counter.rep)
qt6_add_repc_replicas(remoteobjects_min counter.rep)
# The headers repc writes (rep_counter_source.h, rep_counter_replica.h).
target_include_directories(remoteobjects_min PRIVATE ${CMAKE_CURRENT_BINARY_DIR})
target_link_libraries(remoteobjects_min PRIVATE Qt6::Core Qt6::Network Qt6::RemoteObjects)
