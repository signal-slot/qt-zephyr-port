// The "zephyr" QtSensors plugin (CONFIG_QT_SENSORS), compiled into the
// firmware from qtsensors-for-zephyr; see zephyr/CMakeLists.txt.
// QSensorManager finds it among QPluginLoader::staticInstances().
#include <QtCore/QtPlugin>
Q_IMPORT_PLUGIN(ZephyrSensorPlugin)
