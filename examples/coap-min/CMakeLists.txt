# coap-min: QtCoap, unmodified, on Zephyr. A QCoapClient talks over the
# loopback address to a small CoAP server of the test (QtCoap has no
# server): a GET, a POST echoed back and a resource that does not exist.
# Prints PASS or FAIL. tools/check-native-sim.sh runs it. On native_sim
# QtNetwork uses the host's sockets (see build-qt-zephyr-native-sim.sh,
# WITH_NETWORK).
cmake_minimum_required(VERSION 3.16)
project(coap_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Network Coap)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(coap_min main.cpp)
target_link_libraries(coap_min PRIVATE Qt6::Core Qt6::Network Qt6::Coap)
