// QSensor on Zephyr's emulated sensors "motion" and "weather", whose
// values emul_values.c sets. Each check prints one line ending in "yes" or
// "no", then PASS when all said yes.

#include <QAccelerometer>
#include <QAmbientTemperatureSensor>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QGyroscope>
#include <QHumiditySensor>
#include <QLightSensor>
#include <QMagnetometer>
#include <QPressureSensor>
#include <QProximitySensor>
#include <QTimer>
#include <QtMath>
#include <cstdio>
#include <functional>

static bool s_allPassed = true;

static void report(const char *what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// Runs the event loop until done() or the timeout. It must block between
// events: processEvents(flags, maxtime) does not (it drops
// WaitForMoreEvents), and a thread that never blocks keeps Zephyr's
// lower-priority threads from running. The timer makes sure there is an
// event to wake up for.
static bool waitFor(const std::function<bool()> &done, int timeoutMs)
{
    QTimer tick;
    tick.start(10);
    QElapsedTimer timer;
    timer.start();
    while (!done()) {
        if (timer.elapsed() > timeoutMs)
            return false;
        QCoreApplication::processEvents(QEventLoop::WaitForMoreEvents);
    }
    return true;
}

static bool near(qreal a, qreal b)
{
    return qAbs(a - b) <= qMax(qAbs(b) * 1e-4, 1e-9);
}

// Starts the sensor on the backend of that device and waits for a reading.
static bool firstReading(QSensor &sensor, const char *device, int *readings)
{
    sensor.setIdentifier(QByteArray("zephyr.") + device);
    *readings = 0;
    QObject::connect(&sensor, &QSensor::readingChanged, [readings] { ++*readings; });
    if (!sensor.start())
        return false;
    return waitFor([readings] { return *readings > 0; }, 2000);
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, sensors-min\n", qVersion());
    QElapsedTimer elapsed;
    elapsed.start();

    const QList<QByteArray> types = QSensor::sensorTypes();
    QStringList typeNames;
    for (const QByteArray &t : types)
        typeNames << QString::fromLatin1(t);
    const QList<QByteArray> expected = {
        QAccelerometer::sensorType, QGyroscope::sensorType, QMagnetometer::sensorType,
        QAmbientTemperatureSensor::sensorType, QPressureSensor::sensorType,
        QHumiditySensor::sensorType, QLightSensor::sensorType, QProximitySensor::sensorType,
    };
    bool all = true;
    for (const QByteArray &t : expected)
        all = all && types.contains(t);
    report("the 8 sensor types have backends", all,
           QStringLiteral("(%1)").arg(typeNames.join(QLatin1Char(' '))));
    report("the accelerometer is zephyr.motion only",
           QSensor::sensorsForType(QAccelerometer::sensorType) == QList<QByteArray>{ "zephyr.motion" });
    report("the thermometer is zephyr.weather only",
           QSensor::sensorsForType(QAmbientTemperatureSensor::sensorType)
                   == QList<QByteArray>{ "zephyr.weather" });

    int n = 0;
    {
        QAccelerometer s;
        s.setDataRate(50);
        const bool got = firstReading(s, "motion", &n);
        const QAccelerometerReading *r = s.reading();
        report("accelerometer: 1.5, -2.25, 9.75 m/s^2",
               got && near(r->x(), 1.5) && near(r->y(), -2.25) && near(r->z(), 9.75),
               got ? QStringLiteral("(%1, %2, %3)").arg(r->x()).arg(r->y()).arg(r->z()) : QString());
        // 50 Hz for 500 ms: about 25 readings.
        const int before = n;
        waitFor([] { return false; }, 500);
        const int during = n - before;
        report("accelerometer: readings come at the data rate (50 Hz)", during >= 15 && during <= 35,
               QStringLiteral("(%1 in 500 ms)").arg(during));
        s.stop();
    }
    {
        QGyroscope s;
        const bool got = firstReading(s, "motion", &n);
        const QGyroscopeReading *r = s.reading();
        report("gyroscope: 1, -0.5, 0.25 rad/s in degrees per second",
               got && near(r->x(), qRadiansToDegrees(1.0)) && near(r->y(), qRadiansToDegrees(-0.5))
                       && near(r->z(), qRadiansToDegrees(0.25)),
               got ? QStringLiteral("(%1, %2, %3)").arg(r->x()).arg(r->y()).arg(r->z()) : QString());
    }
    {
        QMagnetometer s;
        const bool got = firstReading(s, "motion", &n);
        const QMagnetometerReading *r = s.reading();
        report("magnetometer: 0.5, -0.25, 0.125 gauss in tesla",
               got && near(r->x(), 0.5e-4) && near(r->y(), -0.25e-4) && near(r->z(), 0.125e-4),
               got ? QStringLiteral("(%1, %2, %3)").arg(r->x()).arg(r->y()).arg(r->z()) : QString());
    }
    {
        QAmbientTemperatureSensor s;
        const bool got = firstReading(s, "weather", &n);
        report("temperature: 23.5 C", got && near(s.reading()->temperature(), 23.5),
               got ? QString::number(s.reading()->temperature()) : QString());
    }
    {
        QPressureSensor s;
        const bool got = firstReading(s, "weather", &n);
        const QPressureReading *r = s.reading();
        report("pressure: 101.325 kPa in Pa, with 23.5 C",
               got && near(r->pressure(), 101325) && near(r->temperature(), 23.5),
               got ? QStringLiteral("(%1, %2)").arg(r->pressure()).arg(r->temperature()) : QString());
    }
    {
        QHumiditySensor s;
        const bool got = firstReading(s, "weather", &n);
        report("humidity: 45.5 %", got && near(s.reading()->relativeHumidity(), 45.5),
               got ? QString::number(s.reading()->relativeHumidity()) : QString());
    }
    {
        QLightSensor s;
        const bool got = firstReading(s, "weather", &n);
        report("light: 300 lux", got && near(s.reading()->lux(), 300),
               got ? QString::number(s.reading()->lux()) : QString());
    }
    {
        QProximitySensor s;
        const bool got = firstReading(s, "weather", &n);
        report("proximity: close", got && s.reading()->close());
    }
    {
        QAccelerometer s;
        s.setIdentifier("zephyr.weather");
        report("a device without the channels has no accelerometer", !s.connectToBackend());
    }

    std::printf("finished after %lld ms\n%s\n", elapsed.elapsed(), s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
