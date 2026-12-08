# qthread-min: QThread, QMutex, QWaitCondition and queued signals between
# threads, for a Qt built with threads (WITH_THREADS=1, CONFIG_QT_THREAD=y).
# Prints PASS or FAIL. tools/check-qemu-threads.sh runs it on QEMU.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(qthread_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(qthread_min main.cpp)
target_link_libraries(qthread_min PRIVATE Qt6::Core)
