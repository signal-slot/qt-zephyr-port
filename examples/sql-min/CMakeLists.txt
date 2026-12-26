# sql-min: QSqlDatabase with the SQLite driver on an in-memory database:
# tables, bound values, transactions, errors, blobs and QSqlTableModel.
# Prints PASS or FAIL. tools/check-native-sim.sh runs it.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(sql_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Sql)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(sql_min main.cpp)
target_link_libraries(sql_min PRIVATE Qt6::Core Qt6::Sql)
