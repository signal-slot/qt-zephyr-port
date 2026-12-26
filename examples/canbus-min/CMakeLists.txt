# canbus-min: QCanBus with the "zephyrcan" plugin on a CAN controller that
# needs no bus: Zephyr's can_loopback0 (native_sim has it). Sends and
# receives classic, extended, remote and CAN FD frames, checks the filters,
# the local echo of LoopbackKey and ReceiveOwnKey, and two devices on one
# controller. Prints PASS or FAIL. tools/check-native-sim.sh runs it.
# An ordinary Qt app, but the plugin it uses exists on Zephyr only.
cmake_minimum_required(VERSION 3.16)
project(canbus_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core SerialBus)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(canbus_min main.cpp)
target_link_libraries(canbus_min PRIVATE Qt6::Core Qt6::SerialBus)
