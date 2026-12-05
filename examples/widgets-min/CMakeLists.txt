# widgets-min: a few flat rectangles painted with QPainter on a black
# top-level widget, the smallest Qt Widgets draw. No QML.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(widgets_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Widgets)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(widgets_min main.cpp)
target_link_libraries(widgets_min PRIVATE Qt6::Core Qt6::Gui Qt6::Widgets)
