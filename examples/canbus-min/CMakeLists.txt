# canbus-min: QCanBus with the "zephyrcan" plugin on a CAN controller that
# needs no bus: Zephyr's can_loopback0 (native_sim has it; for another
# board add can_loopback.overlay). Sends and receives classic, extended,
# remote and CAN FD frames, checks the filters, the local echo of
# LoopbackKey and ReceiveOwnKey, and two devices on one controller. Prints
# PASS or FAIL. tools/check-native-sim.sh runs it.
# An ordinary Qt app, but the plugin it uses exists on Zephyr only.
#
# CANBUS_MIN_CONTROLLER names another controller, such as a board's own
# (the RT1170's FlexCAN3 is "can@40c3c000"). The checks in the controller's
# loopback mode need no bus. Those in normal mode need a controller whose
# frames go out without an error; a real one needs another node on the
# bus that acknowledges them, so CANBUS_MIN_NORMAL_MODE=OFF leaves them out.
cmake_minimum_required(VERSION 3.16)
project(canbus_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core SerialBus)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(canbus_min main.cpp)
target_link_libraries(canbus_min PRIVATE Qt6::Core Qt6::SerialBus)

set(CANBUS_MIN_CONTROLLER "can_loopback0" CACHE STRING
    "The Zephyr device name of the CAN controller canbus-min uses")
option(CANBUS_MIN_NORMAL_MODE "Check the controller's normal mode too" ON)
target_compile_definitions(canbus_min PRIVATE
    CANBUS_MIN_CONTROLLER="${CANBUS_MIN_CONTROLLER}"
    CANBUS_MIN_NORMAL_MODE=$<BOOL:${CANBUS_MIN_NORMAL_MODE}>)
