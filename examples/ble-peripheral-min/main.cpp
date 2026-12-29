// Qt Bluetooth's peripheral role on Zephyr, against peer.py (a central in
// Bumble) as the other device. Each step prints one line ending in "yes"
// or "no"; PASS follows when all said yes, FAIL at the first no.
// tools/check-native-sim.sh starts peer.py and connects this firmware to
// its simulated controller.
//
// Not covered yet: pairing and privacy, which the Zephyr backend does not
// support yet.

#include <QCoreApplication>
#include <QLowEnergyAdvertisingData>
#include <QLowEnergyAdvertisingParameters>
#include <QLowEnergyCharacteristicData>
#include <QLowEnergyController>
#include <QLowEnergyDescriptorData>
#include <QLowEnergyService>
#include <QLowEnergyServiceData>
#include <QTimer>
#include <cstdio>

namespace {

// The service and its characteristics; peer.py has the same.
const QBluetoothUuid serviceUuid(QStringLiteral("{6e400001-0000-4000-8000-00805f9b34fb}"));
const QBluetoothUuid valueUuid(QStringLiteral("{6e400002-0000-4000-8000-00805f9b34fb}"));
const QBluetoothUuid echoUuid(QStringLiteral("{6e400003-0000-4000-8000-00805f9b34fb}"));
const QBluetoothUuid infoUuid(QStringLiteral("{6e400004-0000-4000-8000-00805f9b34fb}"));
const QByteArray written("written by bumble");
const QByteArray notified("notified by qt");
const QByteArray description("Qt on Zephyr");

void check(const char *what, bool ok)
{
    std::printf("ble-peripheral-min: %s: %s\n", what, ok ? "yes" : "no");
    std::fflush(stdout);
    if (!ok) {
        std::printf("FAIL\n");
        std::fflush(stdout);
        QCoreApplication::exit(1);
    }
}

QLowEnergyServiceData serviceData()
{
    // Read, write and notify, with its client characteristic configuration.
    QLowEnergyCharacteristicData value;
    value.setUuid(valueUuid);
    value.setProperties(QLowEnergyCharacteristic::Read | QLowEnergyCharacteristic::Write
                        | QLowEnergyCharacteristic::Notify);
    value.setValue("hello");
    value.setValueLength(0, 64);
    value.addDescriptor(QLowEnergyDescriptorData(
            QBluetoothUuid::DescriptorType::ClientCharacteristicConfiguration, QByteArray(2, 0)));

    // Where peer.py writes what it got.
    QLowEnergyCharacteristicData echo;
    echo.setUuid(echoUuid);
    echo.setProperties(QLowEnergyCharacteristic::Write);
    echo.setValueLength(0, 64);

    // Read only, with a user description.
    QLowEnergyCharacteristicData info;
    info.setUuid(infoUuid);
    info.setProperties(QLowEnergyCharacteristic::Read);
    info.setValue("info");
    info.addDescriptor(QLowEnergyDescriptorData(
            QBluetoothUuid::DescriptorType::CharacteristicUserDescription, description));

    QLowEnergyServiceData data;
    data.setType(QLowEnergyServiceData::ServiceTypePrimary);
    data.setUuid(serviceUuid);
    data.addCharacteristic(value);
    data.addCharacteristic(echo);
    data.addCharacteristic(info);
    return data;
}

class Peripheral : public QObject
{
public:
    void start()
    {
        controller = QLowEnergyController::createPeripheral(this);
        connect(controller, &QLowEnergyController::errorOccurred, this,
                [](QLowEnergyController::Error error) {
            if (error != QLowEnergyController::RemoteHostClosedError)
                check("the controller has no error", false);
        });
        connect(controller, &QLowEnergyController::connected, this,
                [] { check("a central connects", true); });
        connect(controller, &QLowEnergyController::disconnected, this, [] {
            check("the central disconnects", true);
            std::printf("PASS\n");
            std::fflush(stdout);
            QCoreApplication::exit(0);
        });

        service = controller->addService(serviceData(), this);
        check("the service is added", service != nullptr);
        if (!service)
            return;
        connect(service, &QLowEnergyService::characteristicChanged, this, &Peripheral::changed);
        connect(service, &QLowEnergyService::descriptorWritten, this,
                [this](const QLowEnergyDescriptor &, const QByteArray &value) {
            if (value != QLowEnergyCharacteristic::CCCDEnableNotification)
                return;
            check("the central enables notifications", true);
            service->writeCharacteristic(service->characteristic(valueUuid), notified);
        });

        // The service in the advertisement (flags and a 128-bit UUID fill
        // most of its 31 bytes), the name in the scan response.
        QLowEnergyAdvertisingData advertising;
        advertising.setDiscoverability(QLowEnergyAdvertisingData::DiscoverabilityGeneral);
        advertising.setServices({serviceUuid});
        QLowEnergyAdvertisingData scanResponse;
        scanResponse.setLocalName(QStringLiteral("Qt ble-peripheral-min"));
        controller->startAdvertising(QLowEnergyAdvertisingParameters(), advertising, scanResponse);
        check("it advertises", controller->state() == QLowEnergyController::AdvertisingState);
    }

private:
    void changed(const QLowEnergyCharacteristic &c, const QByteArray &value)
    {
        if (c.uuid() == valueUuid) {
            check("the central writes the value", value == written);
            check("the local value is the written one",
                  service->characteristic(valueUuid).value() == written);
        } else if (c.uuid() == echoUuid && !value.startsWith("read:")) {
            check("the central gets the notification", value == notified);
        } else if (c.uuid() == echoUuid) {
            check("the central reads the value and the user description",
                  value == "read:" + notified + "|" + description);
        }
    }

    QLowEnergyController *controller = nullptr;
    QLowEnergyService *service = nullptr;
};

} // namespace

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    Peripheral peripheral;
    QTimer::singleShot(0, &peripheral, &Peripheral::start);
    // Within the 30 s the check gives the run.
    QTimer::singleShot(25000, &app, [] { check("all steps end within 25 s", false); });
    return app.exec();
}
