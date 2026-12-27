// QtWebSockets on Zephyr: a server and a client in one application, over
// the loopback address. Each check prints one line ending in "yes" or
// "no", then PASS when all said yes.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QHostAddress>
#include <QTimer>
#include <QWebSocket>
#include <QWebSocketServer>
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
// event to wake up for: the event dispatcher looks at the sockets when it
// wakes up.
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

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, websocket-min\n", qVersion());

    // The server echoes what it receives and remembers how the client
    // closed the connection.
    QWebSocketServer server(QStringLiteral("websocket-min"), QWebSocketServer::NonSecureMode);
    QWebSocket *peer = nullptr;
    QString requestPath;
    bool peerDisconnected = false;
    QWebSocketProtocol::CloseCode peerCloseCode = QWebSocketProtocol::CloseCodeNormal;
    QObject::connect(&server, &QWebSocketServer::newConnection, [&] {
        peer = server.nextPendingConnection();
        if (!peer)
            return;
        requestPath = peer->requestUrl().path();
        QObject::connect(peer, &QWebSocket::textMessageReceived, peer,
                         [&](const QString &message) { peer->sendTextMessage(message); });
        QObject::connect(peer, &QWebSocket::binaryMessageReceived, peer,
                         [&](const QByteArray &message) { peer->sendBinaryMessage(message); });
        QObject::connect(peer, &QWebSocket::disconnected, peer, [&] {
            peerDisconnected = true;
            peerCloseCode = peer->closeCode();
        });
    });
    const bool listening = server.listen(QHostAddress::LocalHost, 0);
    report("the server listens on 127.0.0.1", listening,
           listening ? QStringLiteral("port %1").arg(server.serverPort()) : server.errorString());

    QWebSocket client;
    bool connected = false;
    QString text;
    QByteArray binary;
    int texts = 0, binaries = 0;
    QObject::connect(&client, &QWebSocket::connected, [&] { connected = true; });
    QObject::connect(&client, &QWebSocket::textMessageReceived, [&](const QString &m) {
        text = m;
        ++texts;
    });
    QObject::connect(&client, &QWebSocket::binaryMessageReceived, [&](const QByteArray &m) {
        binary = m;
        ++binaries;
    });

    client.open(QUrl(QStringLiteral("ws://127.0.0.1:%1/echo").arg(server.serverPort())));
    waitFor([&] { return connected && peer; }, 5000);
    report("the client connects and the server accepts it", connected && peer != nullptr,
           connected ? QString() : client.errorString());
    report("the server sees the path of the request", requestPath == QLatin1String("/echo"),
           requestPath);

    // Text, with characters outside ASCII: the frame carries UTF-8.
    const QString hello = QStringLiteral("hello from Zephyr éこんにちは");
    client.sendTextMessage(hello);
    waitFor([&] { return texts > 0; }, 5000);
    report("a text message comes back", texts == 1 && text == hello, text);

    // A binary message larger than a socket read (256 KiB): it arrives in
    // many reads and is put together again.
    QByteArray big(256 * 1024, Qt::Uninitialized);
    for (int i = 0; i < big.size(); ++i)
        big[i] = char((i * 7 + i / 251) & 0xff);
    client.sendBinaryMessage(big);
    waitFor([&] { return binaries > 0; }, 10000);
    report("a binary message of 256 KiB comes back", binaries == 1 && binary == big,
           QStringLiteral("%1 bytes").arg(binary.size()));

    bool pong = false;
    QByteArray pongPayload;
    QObject::connect(&client, &QWebSocket::pong, [&](quint64, const QByteArray &payload) {
        pong = true;
        pongPayload = payload;
    });
    client.ping(QByteArrayLiteral("are you there"));
    waitFor([&] { return pong; }, 5000);
    report("a ping is answered with its payload", pong && pongPayload == "are you there",
           QString::fromLatin1(pongPayload));

    bool clientDisconnected = false;
    QObject::connect(&client, &QWebSocket::disconnected, [&] { clientDisconnected = true; });
    client.close(QWebSocketProtocol::CloseCodeGoingAway, QStringLiteral("done"));
    waitFor([&] { return clientDisconnected && peerDisconnected; }, 5000);
    report("a close reaches the server with its code", clientDisconnected && peerDisconnected
                   && peerCloseCode == QWebSocketProtocol::CloseCodeGoingAway,
           QStringLiteral("code %1").arg(int(peerCloseCode)));

    server.close();
    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
