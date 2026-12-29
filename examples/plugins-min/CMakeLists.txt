# plugins-min: Qt's default static plugins reach an unmodified app. The app
# links only Qt Core and Qt Gui and reads an SVG file with QImageReader:
# that needs the "svg" image-format plugin, one of Qt Gui's default
# plugins, which a static Qt links into every executable. On Zephyr the app
# is a static library linked into Zephyr's executable, and Qt's plugin link
# still works there: Qt evaluates its condition on the executable. This
# guards that. Prints PASS or FAIL.
# tools/check-native-sim.sh runs it.
# An ordinary Qt app: it also builds and runs on a desktop Qt 6.
cmake_minimum_required(VERSION 3.16)
project(plugins_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Gui)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(plugins_min main.cpp)
qt_add_resources(plugins_min "images" PREFIX "/" FILES square.svg)
target_link_libraries(plugins_min PRIVATE Qt6::Core Qt6::Gui)
