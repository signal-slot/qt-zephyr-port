# webchannel-min: QtWebChannel, unmodified, on Zephyr. A QWebChannel with a
# transport of the test (the part a web view or a WebSocket gives) speaks the
# channel's JSON protocol with an object of the test: it describes the
# object, calls a method, sets a property and reports a property change.
# Prints PASS or FAIL. tools/check-native-sim.sh runs it.
cmake_minimum_required(VERSION 3.16)
project(webchannel_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core WebChannel)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(webchannel_min main.cpp)
target_link_libraries(webchannel_min PRIVATE Qt6::Core Qt6::WebChannel)
