cmake_minimum_required(VERSION 3.21)
project(aotenum-min LANGUAGES CXX)
find_package(Qt6 REQUIRED COMPONENTS Core Qml)
qt_standard_project_setup(REQUIRES 6.8)
qt_add_executable(aotenum-min main.cpp)
qt_add_qml_module(aotenum-min
    URI AotEnum
    VERSION 1.0
    QML_FILES Reader.qml
    SOURCES holder.h
)
target_link_libraries(aotenum-min PRIVATE Qt6::Core Qt6::Qml)
