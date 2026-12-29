# protobuf-min: QtProtobuf, unmodified, on Zephyr. A message made by
# qt_add_protobuf (the generator qtprotobufgen of the host Qt, run through
# QT_HOST_PATH) is serialized, compared with the bytes the protobuf wire
# format prescribes, and read back. Prints PASS or FAIL.
# tools/check-native-sim.sh runs it.
cmake_minimum_required(VERSION 3.16)
project(protobuf_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Protobuf)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(protobuf_min main.cpp)
qt_add_protobuf(protobuf_min_messages PROTO_FILES sensors.proto)
target_link_libraries(protobuf_min PRIVATE Qt6::Core Qt6::Protobuf protobuf_min_messages)
