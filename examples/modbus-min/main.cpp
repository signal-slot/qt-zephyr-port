// Modbus RTU on Zephyr's emulated UARTs uart-emul0 (the client's) and
// uart-emul1 (the server's), wired to each other with the timing of a real
// line (emul_wire.c). Runs the same checks at 9600 and at 115200 baud, 8E1
// (Modbus's default). Each check prints one line ending in "yes" or "no",
// then PASS when all said yes.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QModbusDataUnit>
#include <QModbusReply>
#include <QModbusRtuSerialClient>
#include <QModbusRtuSerialServer>
#include <QSerialPort>
#include <QTimer>
#include <QVariant>
#include <cstdio>
#include <functional>

extern "C" {
// emul_wire.c
struct modbus_wire_burst {
    int line;          // 0: client to server, 1: server to client
    uint32_t start_us;
    uint32_t end_us;
    uint32_t bytes;
};
int modbus_wire_bursts(struct modbus_wire_burst *out, int max, uint32_t *lost);
}

static const char *ClientPort = "uart-emul0";
static const char *ServerPort = "uart-emul1";
static const int ServerAddress = 1;
static const int ResponseTimeout = 300; // ms

static bool s_allPassed = true;

static void report(const QString &what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", qPrintable(what), ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// Runs the event loop until done() or the timeout. It must block between
// events: processEvents(flags, maxtime) does not (it drops
// WaitForMoreEvents), and a thread that never blocks keeps Zephyr's
// lower-priority threads, such as the emulated UARTs', from running.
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

static void setSerialParameters(QModbusDevice *device, const char *port, int baud)
{
    device->setConnectionParameter(QModbusDevice::SerialPortNameParameter, QString::fromLatin1(port));
    device->setConnectionParameter(QModbusDevice::SerialBaudRateParameter, baud);
    device->setConnectionParameter(QModbusDevice::SerialDataBitsParameter, QSerialPort::Data8);
    device->setConnectionParameter(QModbusDevice::SerialParityParameter, QSerialPort::EvenParity);
    device->setConnectionParameter(QModbusDevice::SerialStopBitsParameter, QSerialPort::OneStop);
}

// Waits for the reply; it is deleted afterwards.
static QModbusDevice::Error finish(QModbusReply *reply, QModbusDataUnit *result = nullptr,
                                   QModbusPdu::ExceptionCode *exception = nullptr)
{
    if (!reply)
        return QModbusDevice::UnknownError;
    waitFor([&] { return reply->isFinished(); }, 5000);
    const QModbusDevice::Error error = reply->isFinished() ? reply->error() : QModbusDevice::TimeoutError;
    if (result)
        *result = reply->result();
    if (exception)
        *exception = reply->rawResult().exceptionCode();
    delete reply;
    return error;
}

static QString errorText(QModbusDevice::Error error)
{
    return QStringLiteral("(error %1)").arg(int(error));
}

// A Modbus RTU frame: the PDU with the server address before it and the
// CRC-16 (polynomial 0xA001, low byte first) after it.
static QByteArray rtuFrame(const QByteArray &addressAndPdu)
{
    quint16 crc = 0xffff;
    for (char c : addressAndPdu) {
        crc ^= quint8(c);
        for (int bit = 0; bit < 8; ++bit)
            crc = (crc & 1) ? (crc >> 1) ^ 0xa001 : crc >> 1;
    }
    QByteArray frame = addressAndPdu;
    frame.append(char(crc & 0xff));
    frame.append(char(crc >> 8));
    return frame;
}

static QList<modbus_wire_burst> takeBursts(uint32_t *lost = nullptr)
{
    modbus_wire_burst buf[256];
    uint32_t l = 0;
    const int n = modbus_wire_bursts(buf, 256, &l);
    if (lost)
        *lost = l;
    return QList<modbus_wire_burst>(buf, buf + n);
}

static void runAt(int baud)
{
    const QString at = QStringLiteral(" at %1").arg(baud);
    // One character is 11 bits (start, 8 data, parity, stop). The silence
    // between frames must be 3.5 characters at least; above 19200 baud the
    // specification fixes it at 1750 us.
    const int minSilenceUs = baud > 19200 ? 1750 : int(3.5 * 11 * 1000000.0 / baud);

    QModbusRtuSerialServer server;
    QModbusDataUnitMap map;
    map.insert(QModbusDataUnit::Coils, QModbusDataUnit(QModbusDataUnit::Coils, 0, 16));
    map.insert(QModbusDataUnit::HoldingRegisters,
               QModbusDataUnit(QModbusDataUnit::HoldingRegisters, 0, 16));
    server.setMap(map);
    server.setServerAddress(ServerAddress);
    setSerialParameters(&server, ServerPort, baud);

    QModbusRtuSerialClient client;
    setSerialParameters(&client, ClientPort, baud);
    client.setTimeout(ResponseTimeout);
    client.setNumberOfRetries(0);

    const bool connected = server.connectDevice() && client.connectDevice()
            && waitFor([&] {
                   return server.state() == QModbusDevice::ConnectedState
                           && client.state() == QModbusDevice::ConnectedState;
               }, 2000);
    report(QStringLiteral("server on uart-emul1 and client on uart-emul0 connect") + at, connected,
           QStringLiteral("(%1 / %2)").arg(server.errorString(), client.errorString()));
    if (!connected)
        return;
    report(QStringLiteral("the inter-frame delay is 3.5 characters at least") + at,
           client.interFrameDelay() >= minSilenceUs && server.interFrameDelay() >= minSilenceUs,
           QStringLiteral("(client %1 us, server %2 us, needed %3 us)")
                   .arg(client.interFrameDelay()).arg(server.interFrameDelay()).arg(minSilenceUs));
    takeBursts();

    // Coils.
    QModbusDataUnit coils(QModbusDataUnit::Coils, 2, 10);
    for (int i = 0; i < 10; ++i)
        coils.setValue(i, (i % 3) == 0);
    QModbusDevice::Error error = finish(client.sendWriteRequest(coils, ServerAddress));
    QModbusDataUnit onServer(QModbusDataUnit::Coils, 2, 10);
    server.data(&onServer);
    report(QStringLiteral("write 10 coils") + at,
           error == QModbusDevice::NoError && onServer.values() == coils.values(), errorText(error));
    QModbusDataUnit readBack;
    error = finish(client.sendReadRequest(QModbusDataUnit(QModbusDataUnit::Coils, 2, 10), ServerAddress),
                   &readBack);
    // QModbusClient fills the result from whole bytes of the response, so
    // it holds 16 coils here: the 10 asked for and 6 zero bits.
    report(QStringLiteral("read the 10 coils back") + at,
           error == QModbusDevice::NoError && readBack.valueCount() >= 10
                   && readBack.values().first(10) == coils.values(),
           errorText(error));

    // Holding registers: the request (25 bytes) is longer than the UART's
    // 16-byte FIFO, so it arrives in parts.
    QModbusDataUnit registers(QModbusDataUnit::HoldingRegisters, 4, 8);
    for (int i = 0; i < 8; ++i)
        registers.setValue(i, quint16(0x1111 * (i + 1) + baud));
    error = finish(client.sendWriteRequest(registers, ServerAddress));
    QModbusDataUnit registersOnServer(QModbusDataUnit::HoldingRegisters, 4, 8);
    server.data(&registersOnServer);
    report(QStringLiteral("write 8 holding registers") + at,
           error == QModbusDevice::NoError && registersOnServer.values() == registers.values(),
           errorText(error));
    error = finish(client.sendReadRequest(QModbusDataUnit(QModbusDataUnit::HoldingRegisters, 4, 8),
                                          ServerAddress), &readBack);
    report(QStringLiteral("read the 8 holding registers back") + at,
           error == QModbusDevice::NoError && readBack.values() == registers.values(), errorText(error));

    // An address the server does not have: an exception response.
    QModbusPdu::ExceptionCode exception = QModbusPdu::ExtendedException;
    error = finish(client.sendReadRequest(QModbusDataUnit(QModbusDataUnit::HoldingRegisters, 100, 2),
                                          ServerAddress), nullptr, &exception);
    report(QStringLiteral("reading a register the server does not have gives the exception "
                          "IllegalDataAddress") + at,
           error == QModbusDevice::ProtocolError && exception == QModbusPdu::IllegalDataAddress,
           QStringLiteral("%1 (exception %2)").arg(errorText(error)).arg(int(exception)));

    // A server address nobody answers: a timeout.
    QElapsedTimer clock;
    clock.start();
    error = finish(client.sendReadRequest(QModbusDataUnit(QModbusDataUnit::Coils, 0, 1), 7));
    const qint64 waited = clock.elapsed();
    report(QStringLiteral("a request to server 7, which does not exist, times out after %1 ms")
                   .arg(ResponseTimeout) + at,
           error == QModbusDevice::TimeoutError && waited >= ResponseTimeout && waited < 3 * ResponseTimeout,
           QStringLiteral("%1 after %2 ms").arg(errorText(error)).arg(waited));

    // The silence on the line between a response and the next request.
    takeBursts();
    QList<QModbusReply *> replies;
    for (int i = 0; i < 5; ++i)
        replies << client.sendReadRequest(QModbusDataUnit(QModbusDataUnit::HoldingRegisters, 0, 4),
                                          ServerAddress);
    bool allOk = true;
    for (QModbusReply *reply : replies)
        allOk = finish(reply) == QModbusDevice::NoError && allOk;
    uint32_t lost = 0;
    const QList<modbus_wire_burst> bursts = takeBursts(&lost);
    int requests = 0, responses = 0;
    qint64 minGap = -1;
    for (int i = 0; i < bursts.size(); ++i) {
        (bursts[i].line == 0 ? requests : responses)++;
        if (i > 0 && bursts[i].line == 0 && bursts[i - 1].line == 1) {
            const qint64 gap = qint64(bursts[i].start_us) - qint64(bursts[i - 1].end_us);
            minGap = minGap < 0 ? gap : qMin(minGap, gap);
        }
    }
    report(QStringLiteral("5 requests in a row: 5 frames each way, and at least 3.5 characters of "
                          "silence before each request") + at,
           allOk && requests == 5 && responses == 5 && minGap >= minSilenceUs && lost == 0,
           QStringLiteral("(%1 requests, %2 responses, shortest silence %3 us, needed %4 us, "
                          "lost bytes %5)")
                   .arg(requests).arg(responses).arg(minGap).arg(minSilenceUs).arg(lost));

    // The server answers a whole frame and drops a part of one that is
    // followed by a pause of more than 3.5 characters. A plain QSerialPort
    // on the client's UART sends "read 2 holding registers from 0".
    client.disconnectDevice();
    QSerialPort raw(QString::fromLatin1(ClientPort));
    raw.setBaudRate(baud);
    raw.setParity(QSerialPort::EvenParity);
    const bool rawOpen = raw.open(QIODevice::ReadWrite);
    const QByteArray request = rtuFrame(QByteArray::fromHex("0103" "0000" "0002"));
    auto sendAndCollect = [&](int pauseMs) {
        QByteArray received;
        takeBursts();
        raw.write(request.left(4));
        if (pauseMs > 0) {
            // the first part has arrived, then the pause
            waitFor([&] {
                uint32_t l;
                modbus_wire_burst b[8];
                return modbus_wire_bursts(b, 8, &l) > 0;
            }, 1000);
            waitFor([] { return false; }, pauseMs);
        }
        raw.write(request.mid(4));
        waitFor([&] {
            received += raw.readAll();
            return received.size() >= 9;
        }, ResponseTimeout);
        received += raw.readAll();
        return received;
    };
    const QByteArray whole = sendAndCollect(0);
    report(QStringLiteral("a request written by hand is answered") + at,
           rawOpen && whole.size() == 9 && whole.left(3) == QByteArray::fromHex("010304"),
           QStringLiteral("(%1)").arg(QString::fromLatin1(whole.toHex(' '))));
    // 50 ms is more than 3.5 characters at both baud rates.
    const QByteArray split = sendAndCollect(50);
    report(QStringLiteral("a request with a 50 ms pause inside is not answered") + at,
           rawOpen && split.isEmpty(), QStringLiteral("(%1)").arg(QString::fromLatin1(split.toHex(' '))));
    waitFor([] { return false; }, 50); // the server forgets the second part
    const QByteArray again = sendAndCollect(0);
    report(QStringLiteral("the next request is answered again") + at,
           rawOpen && again.size() == 9 && again.left(3) == QByteArray::fromHex("010304"),
           QStringLiteral("(%1)").arg(QString::fromLatin1(again.toHex(' '))));
    raw.close();
    server.disconnectDevice();
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, modbus-min\n", qVersion());
    QElapsedTimer elapsed;
    elapsed.start();

    runAt(9600);
    runAt(115200);

    std::printf("finished after %lld ms\n%s\n", elapsed.elapsed(), s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
