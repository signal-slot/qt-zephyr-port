# core5compat-min: Qt 5 Core Compatibility (Core5Compat), unmodified, on
# Zephyr: QTextCodec (UTF-8, UTF-16, Latin-1, ISO 8859-15, Shift_JIS),
# QRegExp and QStringRef, for code ported from Qt 5. Prints PASS or FAIL.
# tools/check-native-sim.sh runs it.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(core5compat_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Core5Compat)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(core5compat_min main.cpp)
target_link_libraries(core5compat_min PRIVATE Qt6::Core Qt6::Core5Compat)
