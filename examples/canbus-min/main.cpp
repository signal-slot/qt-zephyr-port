// QCanBus on Zephyr's emulated CAN controller can_loopback0, or the one
// CANBUS_MIN_CONTROLLER names (CMakeLists.txt).
//
// In CAN_MODE_LOOPBACK the controller gives every receive filter the frames
// sent; in its normal mode can_loopback0 sends them to no one, as a bus
// where no other node listens. Each check prints one line ending in "yes"
// or "no", then PASS when all said yes.

#include <QCanBus>
#include <QCanBusDevice>
#include <QCanBusFrame>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QTimer>
#include <QVariant>
#include <cstdio>
#include <functional>
#include <memory>

static const char *Plugin = "zephyrcan";
static const char *Controller = CANBUS_MIN_CONTROLLER;
// Zephyr's CAN_MODE_LOOPBACK (zephyr/drivers/can.h), for UserKey.
static const unsigned ZephyrModeLoopback = 1u << 0;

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
// lower-priority threads, such as the emulated device's, from running.
// The timer makes sure there is an event to wake up for.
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

static void settle(int ms)
{
    waitFor([] { return false; }, ms);
}

static QString describe(const QCanBusFrame &f)
{
    return QStringLiteral("%1%2 %3%4%5 [%6]")
            .arg(f.frameId(), 0, 16)
            .arg(f.hasExtendedFrameFormat() ? QStringLiteral("x") : QString())
            .arg(f.frameType() == QCanBusFrame::RemoteRequestFrame ? QStringLiteral("R") : QStringLiteral("D"))
            .arg(f.hasFlexibleDataRateFormat() ? QStringLiteral(" FD") : QString())
            .arg(f.hasBitrateSwitch() ? QStringLiteral(" BRS") : QString())
            .arg(QString::fromLatin1(f.payload().toHex()));
}

static bool sameFrame(const QCanBusFrame &a, const QCanBusFrame &b)
{
    return a.frameId() == b.frameId() && a.hasExtendedFrameFormat() == b.hasExtendedFrameFormat()
            && a.frameType() == b.frameType()
            && a.hasFlexibleDataRateFormat() == b.hasFlexibleDataRateFormat()
            && a.hasBitrateSwitch() == b.hasBitrateSwitch()
            && (a.frameType() == QCanBusFrame::RemoteRequestFrame || a.payload() == b.payload());
}

// A device with its received frames and written count collected.
struct Device
{
    std::unique_ptr<QCanBusDevice> device;
    QList<QCanBusFrame> received;
    qint64 written = 0;
    QString lastError;

    bool create()
    {
        QString error;
        device.reset(QCanBus::instance()->createDevice(QString::fromLatin1(Plugin),
                                                       QString::fromLatin1(Controller), &error));
        if (!device) {
            lastError = error;
            return false;
        }
        QObject::connect(device.get(), &QCanBusDevice::framesReceived, [this] {
            while (device->framesAvailable())
                received.append(device->readFrame());
        });
        QObject::connect(device.get(), &QCanBusDevice::framesWritten,
                         [this](qint64 n) { written += n; });
        QObject::connect(device.get(), &QCanBusDevice::errorOccurred,
                         [this] { lastError = device->errorString(); });
        return true;
    }

    void configure(unsigned zephyrModes, bool receiveOwn)
    {
        device->setConfigurationParameter(QCanBusDevice::UserKey, zephyrModes);
        device->setConfigurationParameter(QCanBusDevice::CanFdKey, true);
        device->setConfigurationParameter(QCanBusDevice::BitRateKey, 500000);
        device->setConfigurationParameter(QCanBusDevice::DataBitRateKey, 2000000);
        device->setConfigurationParameter(QCanBusDevice::ReceiveOwnKey, receiveOwn);
    }
};

static QCanBusFrame frame(quint32 id, const QByteArray &payload, bool extended = false)
{
    QCanBusFrame f(id, payload);
    f.setExtendedFrameFormat(extended);
    return f;
}

static QCanBusFrame fdFrame(quint32 id, int size, bool brs)
{
    QByteArray payload(size, Qt::Uninitialized);
    for (int i = 0; i < size; ++i)
        payload[i] = char(0xa0 + i);
    QCanBusFrame f(id, payload);
    f.setFlexibleDataRateFormat(true);
    f.setBitrateSwitch(brs);
    return f;
}

static QCanBusFrame remoteFrame(quint32 id)
{
    QCanBusFrame f(QCanBusFrame::RemoteRequestFrame);
    f.setFrameId(id);
    return f;
}

static void checkDevices()
{
    QString error;
    const auto devices = QCanBus::instance()->availableDevices(QString::fromLatin1(Plugin), &error);
    bool found = false;
    QStringList names;
    for (const QCanBusDeviceInfo &info : devices) {
        names << info.name();
        if (info.name() == QLatin1StringView(Controller) && info.hasFlexibleDataRate())
            found = true;
    }
    const QByteArray what = QByteArray("availableDevices lists ") + Controller + " with CAN FD";
    report(what.constData(), found,
           QStringLiteral("(%1%2)").arg(names.join(QLatin1Char(' ')), error));
}

// Sends the frames and expects exactly `expected` back on `rx`, in order.
static bool roundTrip(Device &tx, Device &rx, const QList<QCanBusFrame> &frames,
                      const QList<QCanBusFrame> &expected, QString *detail)
{
    rx.received.clear();
    const qint64 writtenBefore = tx.written;
    for (const QCanBusFrame &f : frames) {
        if (!tx.device->writeFrame(f)) {
            *detail = QStringLiteral("writeFrame: %1").arg(tx.device->errorString());
            return false;
        }
    }
    waitFor([&] { return rx.received.size() >= expected.size()
                         && tx.written - writtenBefore >= frames.size(); }, 5000);
    settle(100); // nothing more may come
    bool ok = rx.received.size() == expected.size() && tx.written - writtenBefore == frames.size();
    for (int i = 0; ok && i < expected.size(); ++i)
        ok = sameFrame(rx.received.at(i), expected.at(i));
    if (!ok) {
        QStringList got;
        for (const QCanBusFrame &f : std::as_const(rx.received))
            got << describe(f);
        *detail = QStringLiteral("(written %1 of %2, received %3: %4; %5)")
                          .arg(tx.written - writtenBefore).arg(frames.size())
                          .arg(rx.received.size()).arg(got.join(QStringLiteral(", ")), tx.lastError);
    }
    return ok;
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, canbus-min\n", qVersion());
    QElapsedTimer elapsed;
    elapsed.start();
    QString detail;

    checkDevices();

    // The controller in loopback mode: every frame sent comes back.
    Device a;
    if (!a.create()) {
        report("createDevice", false, a.lastError);
        std::printf("FAIL\n");
        return 1;
    }
    a.configure(ZephyrModeLoopback, false);
    const bool connected = a.device->connectDevice()
            && a.device->state() == QCanBusDevice::ConnectedState;
    report("connectDevice in CAN_MODE_LOOPBACK with CAN FD", connected, a.lastError);
    if (!connected) {
        std::printf("FAIL\n");
        return 1;
    }
    report("busStatus is Good", a.device->busStatus() == QCanBusDevice::CanBusStatus::Good);

    const QList<QCanBusFrame> kinds = {
        frame(0x123, QByteArray::fromHex("0102030405060708")),
        frame(0x12345678, QByteArray::fromHex("cafebabe"), true),
        remoteFrame(0x7ff),
        fdFrame(0x100, 64, true),
        fdFrame(0x101, 12, false),
        frame(0x000, QByteArray()),
    };
    report("6 kinds of frames come back unchanged", roundTrip(a, a, kinds, kinds, &detail), detail);

    QList<QCanBusFrame> burst;
    for (int i = 0; i < 200; ++i)
        burst << frame(0x400 + (i % 64), QByteArray(8, char(i)));
    report("200 frames in a row come back in order", roundTrip(a, a, burst, burst, &detail), detail);

    QCanBusDevice::Filter one;
    one.frameId = 0x200;
    one.frameIdMask = 0x7ff;
    one.type = QCanBusFrame::DataFrame;
    one.format = QCanBusDevice::Filter::MatchBaseFormat;
    a.device->setConfigurationParameter(QCanBusDevice::RawFilterKey,
                                        QVariant::fromValue(QList<QCanBusDevice::Filter>{ one }));
    report("one filter passes only base data frames of id 0x200",
           roundTrip(a, a,
                     { frame(0x200, "a"), frame(0x201, "b"), frame(0x200, "c", true), remoteFrame(0x200) },
                     { frame(0x200, "a") }, &detail),
           detail);

    QCanBusDevice::Filter range;
    range.frameId = 0x300;
    range.frameIdMask = 0x7f0;
    range.format = QCanBusDevice::Filter::MatchBaseFormat;
    QCanBusDevice::Filter extended;
    extended.frameId = 0x1000;
    extended.frameIdMask = 0x1fffffff;
    extended.type = QCanBusFrame::DataFrame;
    extended.format = QCanBusDevice::Filter::MatchExtendedFormat;
    a.device->setConfigurationParameter(QCanBusDevice::RawFilterKey,
                                        QVariant::fromValue(QList<QCanBusDevice::Filter>{ range, extended }));
    report("two filters pass 0x30x and extended 0x1000, each once",
           roundTrip(a, a,
                     { frame(0x305, "a"), frame(0x315, "b"), frame(0x1000, "c", true), frame(0x1001, "d", true) },
                     { frame(0x305, "a"), frame(0x1000, "c", true) }, &detail),
           detail);

    a.device->setConfigurationParameter(QCanBusDevice::RawFilterKey,
                                        QVariant::fromValue(QList<QCanBusDevice::Filter>{}));
    report("an empty filter list passes nothing", roundTrip(a, a, { frame(0x123, "x") }, {}, &detail),
           detail);
    a.device->disconnectDevice();

#if !CANBUS_MIN_NORMAL_MODE
    std::printf("normal mode: not checked (CANBUS_MIN_NORMAL_MODE is off)\n");
#else
    // Normal mode: the controller sends to no one, so frames come back only
    // as the local echo of ReceiveOwnKey (to the sender) and LoopbackKey (to
    // the other device on the controller).
    a.device->setConfigurationParameter(QCanBusDevice::RawFilterKey, QVariant());
    a.configure(0, true);
    Device b;
    b.create();
    b.configure(0, false);
    const bool both = a.device->connectDevice() && b.device->connectDevice()
            && a.device->state() == QCanBusDevice::ConnectedState
            && b.device->state() == QCanBusDevice::ConnectedState;
    report("two devices open on one controller in normal mode", both, a.lastError + b.lastError);
    if (both) {
        b.received.clear();
        const QCanBusFrame sent = frame(0x55, "echo");
        report("ReceiveOwnKey: the sender gets its frame once", roundTrip(a, a, { sent }, { sent }, &detail)
                       && a.received.constFirst().hasLocalEcho(),
               detail);
        report("LoopbackKey: the other device got it once, as local echo",
               b.received.size() == 1 && sameFrame(b.received.constFirst(), sent)
                       && b.received.constFirst().hasLocalEcho(),
               QStringLiteral("(%1 frames)").arg(b.received.size()));
        report("without ReceiveOwnKey the sender gets nothing back",
               roundTrip(b, b, { frame(0x56, "b") }, {}, &detail), detail);

        Device c;
        c.create();
        c.configure(ZephyrModeLoopback, false);
        const bool refused = !c.device->connectDevice()
                && c.device->error() == QCanBusDevice::ConfigurationError;
        report("a third device with other settings is refused", refused, c.lastError);
    }
    b.device->disconnectDevice();
    a.device->disconnectDevice();
    report("disconnected", a.device->state() == QCanBusDevice::UnconnectedState
                   && b.device->state() == QCanBusDevice::UnconnectedState);
#endif

    std::printf("finished after %lld ms\n%s\n", elapsed.elapsed(), s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
