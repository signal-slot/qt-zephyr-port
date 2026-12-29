# ble-min: Qt Bluetooth's central role (QBluetoothDeviceDiscoveryAgent,
# QLowEnergyController, QLowEnergyService) against peer.py, a GATT server
# in Bumble: scan, connect, service discovery, a full discovery of the
# Battery Service, its notifications, a long write and a read of the
# vendor service, disconnect. Prints PASS or FAIL. Pairing and privacy are
# not covered yet: the backend does
# not support them yet. tools/check-native-sim.sh runs it
# on native_sim with peer.py.
cmake_minimum_required(VERSION 3.16)
project(ble_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Bluetooth)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(ble_min main.cpp)
target_link_libraries(ble_min PRIVATE Qt6::Core Qt6::Bluetooth)
