// QtHttpServer on Zephyr: a server and a client in one application, over
// the loopback address. Each check prints one line ending in "yes" or
// "no", then PASS when all said yes.
//
// The client writes HTTP/1.1 on a QTcpSocket: QNetworkAccessManager has
// no HTTP without threads (Qt's feature "http" requires "thread", see
// qtbase/src/network/configure.cmake), and Qt is built without threads
// here.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QHostAddress>
#include <QHttpServer>
#include <QHttpServerRequest>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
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

struct Reply
{
    bool finished = false; // the whole response has arrived
    int status = 0;
    QByteArray body;
    QString error;
};

// Sends one request on a new connection and reads the response: the
// status line, the headers and a body of Content-Length bytes.
static Reply fetch(quint16 port, const QByteArray &method, const QByteArray &path,
                   const QByteArray &body = QByteArray())
{
    Reply result;
    QTcpSocket socket;
    socket.connectToHost(QHostAddress::LocalHost, port);
    if (!waitFor([&] { return socket.state() == QAbstractSocket::ConnectedState; }, 5000)) {
        result.error = socket.errorString();
        return result;
    }
    QByteArray request = method + ' ' + path + " HTTP/1.1\r\nHost: 127.0.0.1\r\n";
    if (!body.isEmpty()) {
        request += "Content-Type: application/octet-stream\r\nContent-Length: "
                + QByteArray::number(body.size()) + "\r\n";
    }
    request += "\r\n" + body;
    socket.write(request);

    QByteArray received;
    qsizetype headerEnd = -1;
    qsizetype contentLength = -1;
    waitFor([&] {
        received += socket.readAll();
        if (headerEnd < 0 && (headerEnd = received.indexOf("\r\n\r\n")) >= 0) {
            const QList<QByteArray> lines = received.left(headerEnd).split('\n');
            const QList<QByteArray> statusLine = lines.value(0).trimmed().split(' ');
            result.status = statusLine.value(1).toInt();
            contentLength = 0;
            for (const QByteArray &line : lines) {
                const qsizetype colon = line.indexOf(':');
                if (colon > 0 && line.left(colon).trimmed().toLower() == "content-length")
                    contentLength = line.mid(colon + 1).trimmed().toLongLong();
            }
        }
        return headerEnd >= 0 && received.size() >= headerEnd + 4 + contentLength;
    }, 10000);
    if (headerEnd >= 0 && received.size() >= headerEnd + 4 + contentLength) {
        result.finished = true;
        result.body = received.mid(headerEnd + 4, contentLength);
    } else {
        result.error = QStringLiteral("incomplete response (%1 bytes)").arg(received.size());
    }
    return result;
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, httpserver-min\n", qVersion());

    QHttpServer server;
    server.route(QStringLiteral("/hello"), [] { return QStringLiteral("Hello from Zephyr"); });
    server.route(QStringLiteral("/square/<arg>"), [](int n) { return QString::number(n * n); });
    server.route(QStringLiteral("/echo"), QHttpServerRequest::Method::Post,
                 [](const QHttpServerRequest &request) { return request.body(); });

    auto *tcp = new QTcpServer(&server);
    const bool listening = tcp->listen(QHostAddress::LocalHost, 0) && server.bind(tcp);
    report("the server listens on 127.0.0.1", listening,
           listening ? QStringLiteral("port %1").arg(tcp->serverPort()) : tcp->errorString());

    const quint16 port = tcp->serverPort();

    Reply r = fetch(port, "GET", "/hello");
    report("GET /hello gives 200 and the text", r.finished && r.status == 200
                   && r.body == "Hello from Zephyr",
           QStringLiteral("%1 \"%2\" %3").arg(r.status).arg(QString::fromUtf8(r.body), r.error).trimmed());

    r = fetch(port, "GET", "/square/12");
    report("GET /square/12 gives 144", r.finished && r.status == 200 && r.body == "144",
           QStringLiteral("%1 \"%2\" %3").arg(r.status).arg(QString::fromUtf8(r.body), r.error).trimmed());

    // Larger than a socket read: the server puts the body together from
    // many reads, the client the reply.
    QByteArray big(256 * 1024, Qt::Uninitialized);
    for (int i = 0; i < big.size(); ++i)
        big[i] = char((i * 7 + i / 251) & 0xff);
    r = fetch(port, "POST", "/echo", big);
    report("POST /echo of 256 KiB comes back", r.finished && r.status == 200 && r.body == big,
           QStringLiteral("%1, %2 bytes %3").arg(r.status).arg(r.body.size()).arg(r.error).trimmed());

    r = fetch(port, "GET", "/nothing-here");
    report("GET of a route that does not exist gives 404", r.finished && r.status == 404,
           QStringLiteral("%1").arg(r.status));

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
