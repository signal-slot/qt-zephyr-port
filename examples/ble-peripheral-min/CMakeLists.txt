# ble-peripheral-min: Qt Bluetooth's peripheral role (QLowEnergyController
# in the peripheral role, a local QLowEnergyService) against peer.py, a
# central in Bumble: advertising, a central's connection, its writes, its
# subscription and the notification, its reads of a value and a
# descriptor, its disconnection. Prints PASS or FAIL. Pairing and privacy
# are not covered yet: the backend does not support them yet.
# tools/check-native-sim.sh runs it on native_sim with peer.py.
cmake_minimum_required(VERSION 3.16)
project(ble_peripheral_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Bluetooth)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(ble_peripheral_min main.cpp)
target_link_libraries(ble_peripheral_min PRIVATE Qt6::Core Qt6::Bluetooth)
