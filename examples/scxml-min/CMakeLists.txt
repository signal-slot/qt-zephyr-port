# scxml-min: Qt State Machine and Qt SCXML, unmodified, on Zephyr. A
# QStateMachine driven by a timer and a signal; a state chart compiled
# from SCXML by qscxmlc (the host tool, from QT_HOST_PATH), with a
# delayed <send>; and the same chart read at run time. Prints PASS or
# FAIL. tools/check-native-sim.sh runs it.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(scxml_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core StateMachine Scxml)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(scxml_min main.cpp)
qt_add_statecharts(scxml_min trafficlight.scxml)
qt_add_resources(scxml_min "charts" PREFIX "/" FILES trafficlight.scxml)
target_link_libraries(scxml_min PRIVATE Qt6::Core Qt6::StateMachine Qt6::Scxml)
