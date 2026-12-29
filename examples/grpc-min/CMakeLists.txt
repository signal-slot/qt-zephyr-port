# grpc-min: QtGrpc, unmodified, on Zephyr. A QGrpcHttp2Channel calls a unary
# method of a small gRPC server of the test (HTTP/2 over TCP on the loopback
# address; QtGrpc has no server). It needs QtNetwork's HTTP, which needs
# threads, so it runs on QEMU (tools/check-qemu-network.sh), not on native_sim.
# Prints PASS or FAIL.
cmake_minimum_required(VERSION 3.16)
project(grpc_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Network Protobuf Grpc)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(grpc_min main.cpp)
qt_add_protobuf(grpc_min PROTO_FILES echo.proto)
qt_add_grpc(grpc_min CLIENT PROTO_FILES echo.proto)
target_include_directories(grpc_min PRIVATE ${CMAKE_CURRENT_BINARY_DIR})
target_link_libraries(grpc_min PRIVATE Qt6::Core Qt6::Network Qt6::Protobuf Qt6::Grpc)
