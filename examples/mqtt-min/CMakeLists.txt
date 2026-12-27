# mqtt-min: QtMqtt, unmodified, on Zephyr. A QMqttClient talks over the
# loopback address to a small MQTT 3.1.1 broker of the test (QtMqtt has
# no broker): it connects, subscribes, publishes with QoS 0 and 1, gets
# its messages back, pings and disconnects. Prints PASS or FAIL. On
# native_sim QtNetwork uses the host's sockets (see
# build-qt-zephyr-native-sim.sh, WITH_NETWORK).
cmake_minimum_required(VERSION 3.16)
project(mqtt_min LANGUAGES CXX)

find_package(Qt6 REQUIRED COMPONENTS Core Network Mqtt)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_executable(mqtt_min main.cpp)
target_link_libraries(mqtt_min PRIVATE Qt6::Core Qt6::Network Qt6::Mqtt)
