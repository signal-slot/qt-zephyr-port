# imageformats-min: Qt Image Formats, unmodified, on Zephyr. The app links
# only Qt Gui; the WebP, WBMP, ICNS and TGA plugins come to it as Qt
# Gui's default plugins, as on any static Qt. Images are written and read
# back through QImageWriter and QImageReader (TGA is read only, from bytes
# made here). TIFF is not built on Zephyr (see main.cpp). Prints PASS or
# FAIL. tools/check-native-sim.sh runs it.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(imageformats_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Gui)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(imageformats_min main.cpp)
target_link_libraries(imageformats_min PRIVATE Qt6::Core Qt6::Gui)
