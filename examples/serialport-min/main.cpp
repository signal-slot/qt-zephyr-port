// QSerialPort on Zephyr's emulated UARTs uart-emul0 (wired back to itself)
// and uart-emul1 (not wired). Each check prints one line ending in "yes"
// or "no", then PASS when all said yes.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QTimer>
#include <QSerialPort>
#include <QSerialPortInfo>
#include <cstdio>
#include <functional>

static const char *Loop = "uart-emul0";
static const char *Open = "uart-emul1";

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

static QByteArray pattern(int size, int seed)
{
    QByteArray data(size, Qt::Uninitialized);
    for (int i = 0; i < size; ++i)
        data[i] = char((i * 7 + seed) & 0xff);
    return data;
}

static QString portState(const QSerialPort &port)
{
    return QStringLiteral("(error %1: %2)").arg(int(port.error())).arg(port.errorString());
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, serialport-min\n", qVersion());
    QElapsedTimer elapsed;
    elapsed.start();

    QStringList names;
    for (const QSerialPortInfo &info : QSerialPortInfo::availablePorts())
        names << info.portName();
    report("availablePorts lists both emulated UARTs",
           names.contains(QLatin1StringView(Loop)) && names.contains(QLatin1StringView(Open)),
           QStringLiteral("(%1)").arg(names.join(QLatin1Char(' '))));

    QSerialPort port(QString::fromLatin1(Loop));
    port.setBaudRate(QSerialPort::Baud115200);
    const bool opened = port.open(QIODevice::ReadWrite);
    report("open uart-emul0 at 115200 8N1", opened, portState(port));
    if (!opened) {
        std::printf("FAIL\n");
        return 1;
    }

    QByteArray received;
    qint64 written = 0;
    auto readConn = QObject::connect(&port, &QSerialPort::readyRead,
                                     [&] { received += port.readAll(); });
    QObject::connect(&port, &QSerialPort::bytesWritten, [&](qint64 n) { written += n; });

    // More than the ring buffers (1 KiB each) and the UART's FIFO (256).
    const QByteArray big = pattern(8192, 1);
    port.write(big);
    waitFor([&] { return received.size() >= big.size() && written >= big.size(); }, 10000);
    report("8 KiB come back in order through the event loop",
           received == big && written == big.size(),
           QStringLiteral("(received %1, written %2) %3").arg(received.size()).arg(written)
                   .arg(portState(port)));

    // A read buffer of 64 bytes: the rest waits and comes when it is read.
    QObject::disconnect(readConn);
    port.setReadBufferSize(64);
    received.clear();
    const QByteArray chunk = pattern(512, 2);
    port.write(chunk);
    waitFor([] { return false; }, 300);
    const qint64 held = port.bytesAvailable();
    waitFor([&] {
        received += port.readAll();
        return received.size() >= chunk.size();
    }, 5000);
    report("with a 64-byte read buffer, 512 bytes come as they are read",
           held == 64 && received == chunk,
           QStringLiteral("(held %1, received %2)").arg(held).arg(received.size()));
    port.setReadBufferSize(0);

    // Without the event loop.
    received.clear();
    const QByteArray small = pattern(100, 3);
    port.write(small);
    const bool sent = port.waitForBytesWritten(1000);
    while (received.size() < small.size() && port.waitForReadyRead(1000))
        received += port.readAll();
    report("waitForBytesWritten and waitForReadyRead move 100 bytes", sent && received == small,
           QStringLiteral("(received %1) %2").arg(received.size()).arg(portState(port)));
    report("waitForReadyRead times out when nothing comes",
           !port.waitForReadyRead(100) && port.error() == QSerialPort::TimeoutError);
    port.clearError();

    const bool baud = port.setBaudRate(QSerialPort::Baud9600) && port.baudRate() == 9600;
    report("the baud rate changes while open", baud, portState(port));
    port.clearError();
    const bool parity = port.setParity(QSerialPort::EvenParity) && port.parity() == QSerialPort::EvenParity
            && port.setParity(QSerialPort::NoParity);
    report("the parity changes while open", parity, portState(port));
    port.clearError();
    const bool refused = !port.setFlowControl(QSerialPort::SoftwareControl)
            && port.error() == QSerialPort::UnsupportedOperationError
            && port.flowControl() == QSerialPort::NoFlowControl;
    report("software flow control is refused", refused, portState(port));
    port.clearError();
    port.setBaudRate(QSerialPort::Baud115200);

    QSerialPort second(QString::fromLatin1(Loop));
    report("a second QSerialPort cannot open the same UART",
           !second.open(QIODevice::ReadWrite) && second.error() == QSerialPort::PermissionError,
           portState(second));

    QSerialPort other(QString::fromLatin1(Open));
    const bool otherOpen = other.open(QIODevice::ReadWrite);
    report("open uart-emul1", otherOpen, portState(other));
    if (otherOpen) {
        other.write(pattern(16, 4));
        const bool otherSent = other.waitForBytesWritten(1000);
        report("uart-emul1 sends, and nothing comes back", otherSent && !other.waitForReadyRead(200),
               portState(other));
        other.close();
    }

    port.close();
    const bool again = port.open(QIODevice::ReadWrite);
    received.clear();
    if (again) {
        port.write("again");
        port.waitForBytesWritten(1000);
        while (received.size() < 5 && port.waitForReadyRead(1000))
            received += port.readAll();
        port.close();
    }
    report("close and open again", again && received == "again", portState(port));

    std::printf("finished after %lld ms\n%s\n", elapsed.elapsed(), s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
