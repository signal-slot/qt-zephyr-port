# clock-min: Qt's clock (QElapsedTimer, QDeadlineTimer) and Zephyr's
# clock (k_timer, k_uptime) must be one clock. Prints PASS or FAIL.
# tools/check-native-sim.sh runs it.
# A Qt app with one Zephyr source, uptime.c, which needs Zephyr's headers
# and so builds in a Zephyr build only.
cmake_minimum_required(VERSION 3.16)
project(clock_min LANGUAGES C CXX)

find_package(Qt6 REQUIRED COMPONENTS Core)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(clock_min main.cpp uptime.c)
target_link_libraries(clock_min PRIVATE Qt6::Core)
