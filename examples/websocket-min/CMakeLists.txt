# websocket-min: QtWebSockets, unmodified, on Zephyr. A QWebSocketServer
# and a QWebSocket in one application talk over the loopback address:
# text and binary messages are echoed, a ping is answered, and a close
# reaches the other side with its code. Prints PASS or FAIL.
# tools/check-native-sim.sh runs it. On native_sim QtNetwork uses the
# host's sockets (see build-qt-zephyr-native-sim.sh, WITH_NETWORK).
cmake_minimum_required(VERSION 3.16)
project(websocket_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Network WebSockets)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(websocket_min main.cpp)
target_link_libraries(websocket_min PRIVATE Qt6::Core Qt6::Network Qt6::WebSockets)
