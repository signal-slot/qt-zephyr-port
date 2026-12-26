# concurrent-min: QFuture, QPromise, QFutureWatcher and QtConcurrent (run,
# mapped, filtered, mappedReduced) on the threads of the global
# QThreadPool. Needs a Qt built with threads.
# Prints PASS or FAIL. tools/check-qemu-threads.sh runs it.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(concurrent_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Concurrent)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(concurrent_min main.cpp)
target_link_libraries(concurrent_min PRIVATE Qt6::Core Qt6::Concurrent)
