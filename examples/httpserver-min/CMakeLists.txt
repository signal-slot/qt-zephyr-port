# httpserver-min: QtHttpServer, unmodified, on Zephyr. A QHttpServer and a
# client on a QTcpSocket in one application talk over the loopback address:
# a fixed reply, a path argument, a large POST body echoed back, and a
# route that does not exist. Prints PASS or FAIL.
# tools/check-native-sim.sh runs it. On native_sim QtNetwork uses the
# host's sockets (see build-qt-zephyr-native-sim.sh, WITH_NETWORK).
cmake_minimum_required(VERSION 3.16)
project(httpserver_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Network HttpServer)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(httpserver_min main.cpp)
target_link_libraries(httpserver_min PRIVATE Qt6::Core Qt6::Network Qt6::HttpServer)
