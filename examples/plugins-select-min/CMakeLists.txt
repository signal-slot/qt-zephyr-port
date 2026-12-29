# plugins-select-min: an app chooses its static plugins with
# qt_import_plugins(), as on any static Qt, and CONFIG_QT_SVG=n leaves the
# SVG plugins out. On Zephyr the app is a static library and Qt evaluates
# its plugin condition on Zephyr's executable, so QtZephyrApp makes that
# executable read the app's choice. Here the app leaves out the GIF plugin
# itself; tools/check-native-sim.sh builds it with CONFIG_QT_SVG=n. The app
# checks that GIF and SVG are not there, and that JPEG, another default
# plugin of Qt Gui, still is. Prints PASS or FAIL.
# For a static Qt: with shared plugins, qt_import_plugins() does nothing.
cmake_minimum_required(VERSION 3.16)
project(plugins_select_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Gui)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(plugins_select_min main.cpp)
target_link_libraries(plugins_select_min PRIVATE Qt6::Core Qt6::Gui)
qt_import_plugins(plugins_select_min EXCLUDE Qt6::QGifPlugin)
