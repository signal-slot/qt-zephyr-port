# network-min: QtNetwork over the loopback interface, without any other
# machine: QNetworkInterface, TCP and UDP on IPv4 and IPv6, QHostInfo and
# HTTP with QNetworkAccessManager (when Qt has the http feature). Prints
# PASS or FAIL. tools/check-qemu-network.sh runs it on QEMU, where every
# byte goes through Zephyr's own network stack.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(network_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Network)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(network_min main.cpp)
target_link_libraries(network_min PRIVATE Qt6::Core Qt6::Network)
