# xml-min: QDomDocument (parse, edit, write) and the stream reader and
# writer, on QtXml. Prints PASS or FAIL. tools/check-native-sim.sh runs it.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(xml_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Xml)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(xml_min main.cpp)
target_link_libraries(xml_min PRIVATE Qt6::Core Qt6::Xml)
