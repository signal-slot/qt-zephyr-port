# serialport-min: QSerialPort on two of Zephyr's emulated UARTs (the
# devicetree overlay native_sim.overlay). Sends and receives through the
# loopback UART with the event loop and with the waitFor...() functions,
# checks a limited read buffer, the settings and that a port opens once.
# Prints PASS or FAIL. tools/check-native-sim.sh runs it.
# A Qt app with one Zephyr source, emul_wire.c, which needs Zephyr's
# headers and so builds in a Zephyr build only.
cmake_minimum_required(VERSION 3.16)
project(serialport_min LANGUAGES C CXX)

find_package(Qt6 REQUIRED COMPONENTS Core SerialPort)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(serialport_min main.cpp emul_wire.c)
target_link_libraries(serialport_min PRIVATE Qt6::Core Qt6::SerialPort)
