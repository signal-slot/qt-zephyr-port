# sensors-min: QSensor on two of Zephyr's emulated sensors (the devicetree
# overlay native_sim.overlay; emul_values.c gives them values). Checks that
# each QtSensors type the "zephyr" plugin serves has a backend and reads the
# expected value, in QtSensors' units. Prints PASS or FAIL.
# tools/check-native-sim.sh runs it.
# A Qt app with one Zephyr source, emul_values.c, which needs Zephyr's
# headers and so builds in a Zephyr build only.
cmake_minimum_required(VERSION 3.16)
project(sensors_min LANGUAGES C CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Sensors)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(sensors_min main.cpp emul_values.c)
target_link_libraries(sensors_min PRIVATE Qt6::Core Qt6::Sensors)
