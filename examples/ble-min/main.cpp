// Qt Bluetooth's central role on Zephyr, against peer.py (in Bumble) as the
// other device. Each step prints one line ending in "yes" or "no"; PASS
// follows when all said yes, FAIL at the first no. tools/check-native-sim.sh
// starts peer.py and connects this firmware to its simulated controller.
//
// Not covered yet: pairing and privacy, which the Zephyr backend does not
// support yet.

#include <QBluetoothDeviceDiscoveryAgent>
#include <QBluetoothLocalDevice>
#include <QCoreApplication>
#include <QLowEnergyController>
#include <QLowEnergyService>
#include <QTimer>
#include <cstdio>

namespace {

// peer.py: its name, the Battery Service it notifies once a second, and its
// vendor service with a characteristic that can be written and read back.
const QString peerName = QStringLiteral("Bumble ble-min peer");
const QBluetoothUuid batteryService(QBluetoothUuid::ServiceClassUuid::BatteryService);
const QBluetoothUuid batteryLevel(QBluetoothUuid::CharacteristicType::BatteryLevel);
const QBluetoothUuid vendorService(QStringLiteral("{12345678-1234-5678-1234-56789abcdef0}"));
const QBluetoothUuid vendorLong(QStringLiteral("{12345678-1234-5678-1234-56789abcdef3}"));
// Longer than the ATT MTU of 23 this firmware has: Zephyr writes it with
// prepared writes.
const QByteArray longValue("Qt on Zephyr, written with prepared writes.");

void check(const char *what, bool ok)
{
    std::printf("ble-min: %s: %s\n", what, ok ? "yes" : "no");
    std::fflush(stdout);
    if (!ok) {
        std::printf("FAIL\n");
        std::fflush(stdout);
        QCoreApplication::exit(1);
    }
}

class Central : public QObject
{
public:
    void start()
    {
        check("the local device is valid", QBluetoothLocalDevice().isValid());
        agent = new QBluetoothDeviceDiscoveryAgent(this);
        agent->setLowEnergyDiscoveryTimeout(10000);
        connect(agent, &QBluetoothDeviceDiscoveryAgent::deviceDiscovered, this,
                &Central::deviceFound);
        connect(agent, &QBluetoothDeviceDiscoveryAgent::finished, this,
                [] { check("the scan finds the peer by its name", false); });
        connect(agent, &QBluetoothDeviceDiscoveryAgent::errorOccurred, this,
                [] { check("the scan starts", false); });
        agent->start(QBluetoothDeviceDiscoveryAgent::LowEnergyMethod);
    }

private:
    // Also when a known device changes (a new name or new services).
    void deviceFound(const QBluetoothDeviceInfo &info)
    {
        if (controller || info.name() != peerName)
            return;
        agent->stop();
        check("the scan finds the peer by its name", true);
        check("its advertisement lists the Battery Service",
              info.serviceUuids().contains(batteryService));

        controller = QLowEnergyController::createCentral(info, this);
        connect(controller, &QLowEnergyController::connected, this, [this] {
            check("it connects", true);
            controller->discoverServices();
        });
        connect(controller, &QLowEnergyController::errorOccurred, this,
                [](QLowEnergyController::Error error) {
            if (error != QLowEnergyController::RemoteHostClosedError)
                check("the controller has no error", false);
        });
        connect(controller, &QLowEnergyController::discoveryFinished, this,
                &Central::servicesFound);
        connect(controller, &QLowEnergyController::disconnected, this, [] {
            check("it disconnects", true);
            std::printf("PASS\n");
            std::fflush(stdout);
            QCoreApplication::exit(0);
        });
        controller->connectToDevice();
    }

    void servicesFound()
    {
        const QList<QBluetoothUuid> services = controller->services();
        check("service discovery finds the Battery Service", services.contains(batteryService));
        check("service discovery finds the vendor service", services.contains(vendorService));

        battery = controller->createServiceObject(batteryService, this);
        connect(battery, &QLowEnergyService::stateChanged, this,
                [this](QLowEnergyService::ServiceState state) {
            if (state == QLowEnergyService::RemoteServiceDiscovered)
                batteryDiscovered();
        });
        connect(battery, &QLowEnergyService::errorOccurred, this,
                [] { check("the Battery Service has no error", false); });
        battery->discoverDetails(QLowEnergyService::FullDiscovery);
    }

    void batteryDiscovered()
    {
        const QLowEnergyCharacteristic level = battery->characteristic(batteryLevel);
        check("the Battery Level characteristic is there", level.isValid());
        check("its value was read in the discovery", level.value().size() == 1);
        const QLowEnergyDescriptor config = level.clientCharacteristicConfiguration();
        check("it has a client characteristic configuration", config.isValid());

        connect(battery, &QLowEnergyService::descriptorWritten, this,
                [this](const QLowEnergyDescriptor &, const QByteArray &value) {
            if (value == QLowEnergyCharacteristic::CCCDEnableNotification)
                check("notifications are enabled", true);
        });
        connect(battery, &QLowEnergyService::characteristicChanged, this,
                [this](const QLowEnergyCharacteristic &c, const QByteArray &value) {
            if (c.uuid() != batteryLevel || value.size() != 1 || ++notifications != 2)
                return;
            check("two Battery Level notifications arrive", true);
            discoverVendor();
        });
        battery->writeDescriptor(config, QLowEnergyCharacteristic::CCCDEnableNotification);
    }

    void discoverVendor()
    {
        vendor = controller->createServiceObject(vendorService, this);
        connect(vendor, &QLowEnergyService::stateChanged, this,
                [this](QLowEnergyService::ServiceState state) {
            if (state != QLowEnergyService::RemoteServiceDiscovered)
                return;
            const QLowEnergyCharacteristic c = vendor->characteristic(vendorLong);
            check("the vendor service's long characteristic is there", c.isValid());
            vendor->writeCharacteristic(c, longValue);
        });
        connect(vendor, &QLowEnergyService::characteristicWritten, this,
                [this](const QLowEnergyCharacteristic &c, const QByteArray &value) {
            check("a value longer than the MTU is written", value == longValue);
            vendor->readCharacteristic(c);
        });
        connect(vendor, &QLowEnergyService::characteristicRead, this,
                [this](const QLowEnergyCharacteristic &, const QByteArray &value) {
            check("it reads back as written", value == longValue);
            controller->disconnectFromDevice();
        });
        connect(vendor, &QLowEnergyService::errorOccurred, this,
                [] { check("the vendor service has no error", false); });
        // The other mode: no values read in the discovery.
        vendor->discoverDetails(QLowEnergyService::SkipValueDiscovery);
    }

    QBluetoothDeviceDiscoveryAgent *agent = nullptr;
    QLowEnergyController *controller = nullptr;
    QLowEnergyService *battery = nullptr;
    QLowEnergyService *vendor = nullptr;
    int notifications = 0;
};

} // namespace

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    Central central;
    QTimer::singleShot(0, &central, &Central::start);
    // Within the 30 s the check gives the run.
    QTimer::singleShot(25000, &app, [] { check("all steps end within 25 s", false); });
    return app.exec();
}
