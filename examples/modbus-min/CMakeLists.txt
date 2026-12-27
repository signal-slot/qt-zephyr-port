# modbus-min: Modbus RTU (QModbusRtuSerialClient and QModbusRtuSerialServer
# of QtSerialBus) over QSerialPort on two of Zephyr's emulated UARTs, wired
# to each other (emul.overlay, emul_wire.c). Reads and writes coils and
# holding registers, checks an exception response, a timeout and the timing
# between frames, at 9600 and 115200 baud. Prints PASS or FAIL.
# tools/check-native-sim.sh runs it.
# A Qt app with one Zephyr source, emul_wire.c, which needs Zephyr's
# headers and so builds in a Zephyr build only.
cmake_minimum_required(VERSION 3.16)
project(modbus_min LANGUAGES C CXX)

find_package(Qt6 REQUIRED COMPONENTS Core SerialBus SerialPort)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(modbus_min main.cpp emul_wire.c)
target_link_libraries(modbus_min PRIVATE Qt6::Core Qt6::SerialBus Qt6::SerialPort)
