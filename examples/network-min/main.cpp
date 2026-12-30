// QtNetwork over the loopback interface.
//
// Each check runs in the main thread's event loop, one after another, and
// prints one line ending in "yes" or "no":
//   - QNetworkInterface lists a loopback interface with 127.0.0.1;
//   - QHostInfo resolves the literal 127.0.0.1;
//   - TCP: a QTcpServer echoes 256 KiB back to a QTcpSocket, on 127.0.0.1
//     and on ::1;
//   - UDP: 16 datagrams of different sizes go from one QUdpSocket to another
//     and back, on 127.0.0.1 and on ::1;
//   - HTTP: QNetworkAccessManager gets a page of 64 KiB from a small server
//     made of a QTcpServer, when Qt has the http feature (it needs threads);
//     without it the line says "skipped" (tools/check-qemu-network.sh
//     requires the check where Qt has threads).
// Then PASS when every other line said yes, FAIL otherwise.  A check that does not
// end within its time prints "no (timeout)".
//
// Nothing here is specific to Zephyr.  On Zephyr, the loopback interface is
// Zephyr's (CONFIG_NET_LOOPBACK), so the bytes go through its TCP, UDP and
// IP code and its socket layer, and the event dispatcher sees the sockets.
//
// Zephyr settings: tools/check-qemu-network.conf has what it needs (CONFIG_QT_NETWORK,
// CONFIG_NET_LOOPBACK with CONFIG_NET_DRIVERS, IPv4 and IPv6, enough contexts,
// descriptors and buffers), with notes on each. On a board, leave out its
// QEMU-only lines (CONFIG_NET_TEST, CONFIG_TEST_RANDOM_GENERATOR) and keep the
// board's entropy driver (CONFIG_ENTROPY_GENERATOR); the board's Ethernet driver
// comes with CONFIG_QT_NETWORK (zephyr/Kconfig).

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QHostInfo>
#include <QNetworkDatagram>
#include <QNetworkInterface>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUdpSocket>
#include <QtNetwork/qtnetwork-config.h>
#if QT_CONFIG(http)
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#endif
#include <cstdio>
#include <functional>
#include <memory>

static bool s_allPassed = true;

static void report(const char *what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// Runs the event loop until done() returns true or timeoutMs passes.
static bool waitFor(const std::function<bool()> &done, int timeoutMs)
{
    QElapsedTimer timer;
    timer.start();
    while (!done()) {
        if (timer.elapsed() > timeoutMs)
            return false;
        QCoreApplication::processEvents(QEventLoop::WaitForMoreEvents, 50);
    }
    return true;
}

// The same bytes on every platform: a pattern that is not periodic over a
// short length, so that a lost or repeated block shows up.
static QByteArray pattern(qsizetype size, quint32 seed)
{
    QByteArray data(size, Qt::Uninitialized);
    quint32 x = seed * 2654435761u + 1;
    for (qsizetype i = 0; i < size; ++i) {
        x = x * 1664525u + 1013904223u;
        data[i] = char(x >> 24);
    }
    return data;
}

static void checkInterfaces()
{
    bool found = false;
    QStringList names;
    const auto interfaces = QNetworkInterface::allInterfaces();
    for (const QNetworkInterface &iface : interfaces) {
        names << iface.name();
        if (!(iface.flags() & QNetworkInterface::IsLoopBack))
            continue;
        for (const QNetworkAddressEntry &entry : iface.addressEntries()) {
            if (entry.ip() == QHostAddress(QHostAddress::LocalHost))
                found = true;
        }
    }
    report("QNetworkInterface lists a loopback with 127.0.0.1", found,
           QStringLiteral("(%1)").arg(names.join(QLatin1Char(' '))));
}

static void checkHostInfo()
{
    bool done = false;
    QHostInfo result;
    QHostInfo::lookupHost(QStringLiteral("127.0.0.1"), qApp, [&](const QHostInfo &info) {
        result = info;
        done = true;
    });
    const bool inTime = waitFor([&] { return done; }, 10000);
    const bool ok = inTime && result.error() == QHostInfo::NoError
            && result.addresses().contains(QHostAddress(QHostAddress::LocalHost));
    report("QHostInfo resolves 127.0.0.1", ok, inTime ? QString() : QStringLiteral("(timeout)"));
}

static void checkTcp(const char *what, const QHostAddress &address)
{
    const QByteArray sent = pattern(256 * 1024, 1);
    QTcpServer server;
    if (!server.listen(address, 0)) {
        report(what, false, QStringLiteral("(listen: %1)").arg(server.errorString()));
        return;
    }
    QTcpSocket *peer = nullptr;
    QByteArray peerReceived;
    QObject::connect(&server, &QTcpServer::newConnection, [&] {
        peer = server.nextPendingConnection();
        // Echo everything back.
        QObject::connect(peer, &QTcpSocket::readyRead, peer, [&peerReceived, p = peer] {
            const QByteArray data = p->readAll();
            peerReceived += data;
            p->write(data);
        });
    });

    QTcpSocket client;
    QByteArray received;
    QObject::connect(&client, &QTcpSocket::readyRead, [&] { received += client.readAll(); });
    QObject::connect(&client, &QTcpSocket::connected, [&] { client.write(sent); });
    client.connectToHost(address, server.serverPort());

    QElapsedTimer timer;
    timer.start();
    const bool inTime = waitFor([&] { return received.size() >= sent.size(); }, 30000);
    const bool ok = inTime && received == sent;
    QString detail;
    if (!inTime) {
        // Which side still holds data tells where the bytes stopped.
        detail = QStringLiteral("(timeout: %1 of %2 bytes back; the server got %3 and had "
                                "%4 to write, the client had %5 to write; %6)")
                         .arg(received.size()).arg(sent.size()).arg(peerReceived.size())
                         .arg(peer ? peer->bytesToWrite() : -1).arg(client.bytesToWrite())
                         .arg(client.errorString());
    } else if (!ok) {
        // Where the bytes went wrong tells a lost, repeated or reordered
        // block from a damaged one.
        // The server's copy tells which direction went wrong.
        const auto firstWrong = [&sent](const QByteArray &got) {
            qsizetype i = 0;
            while (i < sent.size() && i < got.size() && sent[i] == got[i])
                ++i;
            return i;
        };
        const qsizetype first = firstWrong(received);
        const qsizetype back = sent.indexOf(received.mid(first, 32));
        detail = QStringLiteral("(%1 bytes, the first wrong byte is at %2; the 32 bytes there "
                                "were sent at %3; the server got %4 bytes, right up to %5)")
                         .arg(received.size()).arg(first).arg(back)
                         .arg(peerReceived.size()).arg(firstWrong(peerReceived));
    } else {
        detail = QStringLiteral("(%1 bytes in %2 ms)").arg(received.size()).arg(timer.elapsed());
    }
    report(what, ok, detail);
}

static void checkUdp(const char *what, const QHostAddress &address)
{
    QUdpSocket echo;
    QUdpSocket client;
    if (!echo.bind(address, 0) || !client.bind(address, 0)) {
        report(what, false, QStringLiteral("(bind: %1 %2)").arg(echo.errorString(), client.errorString()));
        return;
    }
    QObject::connect(&echo, &QUdpSocket::readyRead, [&] {
        while (echo.hasPendingDatagrams()) {
            QNetworkDatagram datagram = echo.receiveDatagram();
            echo.writeDatagram(datagram.makeReply(datagram.data()));
        }
    });
    const int count = 16;
    QList<QByteArray> sent;
    QList<QByteArray> received;
    QObject::connect(&client, &QUdpSocket::readyRead, [&] {
        while (client.hasPendingDatagrams())
            received << client.receiveDatagram().data();
    });
    // One at a time: UDP may drop a datagram when the receiver's buffer is
    // full, which is not what this checks.
    bool ok = true;
    for (int i = 0; i < count && ok; ++i) {
        sent << pattern(1 + i * 80, 100 + i);
        client.writeDatagram(sent.last(), address, echo.localPort());
        ok = waitFor([&] { return received.size() > i; }, 5000);
    }
    ok = ok && received == sent;
    report(what, ok, QStringLiteral("(%1 of %2 datagrams back)").arg(received.size()).arg(count));
}

#if QT_CONFIG(http)
static void checkHttp()
{
    const QByteArray body = pattern(64 * 1024, 7);
    QTcpServer server;
    if (!server.listen(QHostAddress::LocalHost, 0)) {
        report("HTTP GET with QNetworkAccessManager", false, server.errorString());
        return;
    }
    // A server that answers one request: read until the empty line, then
    // send the page and close.
    QObject::connect(&server, &QTcpServer::newConnection, [&] {
        QTcpSocket *peer = server.nextPendingConnection();
        auto request = std::make_shared<QByteArray>();
        QObject::connect(peer, &QTcpSocket::readyRead, peer, [peer, request, &body] {
            *request += peer->readAll();
            if (!request->contains("\r\n\r\n"))
                return;
            peer->write("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n"
                        "Connection: close\r\nContent-Length: "
                        + QByteArray::number(body.size()) + "\r\n\r\n");
            peer->write(body);
            peer->disconnectFromHost();
        });
    });

    QNetworkAccessManager manager;
    QNetworkRequest request(QUrl(QStringLiteral("http://127.0.0.1:%1/page").arg(server.serverPort())));
    QNetworkReply *reply = manager.get(request);
    const bool inTime = waitFor([&] { return reply->isFinished(); }, 30000);
    const QByteArray got = inTime ? reply->readAll() : QByteArray();
    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    const bool ok = inTime && reply->error() == QNetworkReply::NoError && status == 200 && got == body;
    report("HTTP GET with QNetworkAccessManager", ok,
           inTime ? QStringLiteral("(status %1, %2 bytes, %3)").arg(status).arg(got.size()).arg(reply->errorString())
                  : QStringLiteral("(timeout)"));
    delete reply;
}
#endif

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, network-min\n", qVersion());
    QElapsedTimer elapsed;
    elapsed.start();

    checkInterfaces();
    checkHostInfo();
    checkTcp("TCP echo of 256 KiB on 127.0.0.1", QHostAddress(QHostAddress::LocalHost));
    checkTcp("TCP echo of 256 KiB on ::1", QHostAddress(QHostAddress::LocalHostIPv6));
    checkUdp("UDP echo of 16 datagrams on 127.0.0.1", QHostAddress(QHostAddress::LocalHost));
    checkUdp("UDP echo of 16 datagrams on ::1", QHostAddress(QHostAddress::LocalHostIPv6));
#if QT_CONFIG(http)
    checkHttp();
#else
    std::printf("HTTP GET with QNetworkAccessManager: skipped (Qt has no http feature)\n");
#endif

    std::printf("finished after %lld ms\n%s\n", elapsed.elapsed(), s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
