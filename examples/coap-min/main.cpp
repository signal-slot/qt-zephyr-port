// QtCoap on Zephyr: a QCoapClient and a small CoAP server (RFC 7252) on a
// QUdpSocket, over the loopback address. Each check prints one line ending
// in "yes" or "no", then PASS when all said yes.

#include <QCoapClient>
#include <QCoapReply>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QHostAddress>
#include <QNetworkDatagram>
#include <QTimer>
#include <QUdpSocket>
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

// A CoAP server for the test: answers a confirmable request with a
// piggybacked acknowledgement. GET /hello gives a text, POST /echo gives
// the payload back, anything else 4.04 Not Found.
class CoapServer : public QObject
{
public:
    QUdpSocket socket;
    int requests = 0;

    CoapServer()
    {
        connect(&socket, &QUdpSocket::readyRead, this, [this] {
            while (socket.hasPendingDatagrams())
                answer(socket.receiveDatagram());
        });
    }

private:
    void answer(const QNetworkDatagram &datagram)
    {
        const QByteArray m = datagram.data();
        if (m.size() < 4 || (quint8(m[0]) >> 6) != 1)
            return;
        ++requests;
        const int type = (quint8(m[0]) >> 4) & 3; // 0: confirmable
        const int tokenLength = quint8(m[0]) & 0xf;
        const quint8 code = quint8(m[1]);         // 1: GET, 2: POST
        const QByteArray messageId = m.mid(2, 2);
        const QByteArray token = m.mid(4, tokenLength);

        // Options: only Uri-Path (11) matters here. Then 0xFF and the payload.
        QByteArrayList path;
        QByteArray payload;
        int at = 4 + tokenLength, option = 0;
        while (at < m.size()) {
            const quint8 b = quint8(m[at++]);
            if (b == 0xff) {
                payload = m.mid(at);
                break;
            }
            int delta = b >> 4, length = b & 0xf;
            auto extended = [&](int v) {
                if (v == 13)
                    return 13 + quint8(m[at++]);
                if (v == 14) {
                    const int e = (quint8(m[at]) << 8 | quint8(m[at + 1])) + 269;
                    at += 2;
                    return e;
                }
                return v;
            };
            delta = extended(delta);
            length = extended(length);
            option += delta;
            if (option == 11)
                path << m.mid(at, length);
            at += length;
        }

        quint8 responseCode = 0x84; // 4.04 Not Found
        QByteArray body;
        if (code == 1 && path == QByteArrayList{"hello"}) {
            responseCode = 0x45;    // 2.05 Content
            body = "Hello from Zephyr";
        } else if (code == 2 && path == QByteArrayList{"echo"}) {
            responseCode = 0x44;    // 2.04 Changed
            body = payload;
        }
        QByteArray reply;
        reply += char(0x40 | ((type == 0 ? 2 : 1) << 4) | tokenLength); // ACK or NON
        reply += char(responseCode);
        reply += messageId;
        reply += token;
        if (!body.isEmpty())
            reply += char(0xff) + body;
        socket.writeDatagram(datagram.makeReply(reply));
    }
};

struct Result
{
    bool finished = false;
    QtCoap::ResponseCode code = QtCoap::ResponseCode::EmptyMessage;
    QByteArray payload;
    QString error;
};

static Result finish(QCoapReply *reply)
{
    Result r;
    if (!reply) {
        r.error = QStringLiteral("no reply object");
        return r;
    }
    waitFor([&] { return reply->isFinished(); }, 5000);
    r.finished = reply->isFinished();
    r.code = reply->responseCode();
    r.payload = reply->readAll();
    if (reply->errorReceived() != QtCoap::Error::Ok)
        r.error = QStringLiteral("error %1").arg(int(reply->errorReceived()));
    else if (!r.finished)
        r.error = QStringLiteral("no answer in 5 s");
    delete reply;
    return r;
}

static QString describe(const Result &r)
{
    return QStringLiteral("code 0x%1 \"%2\" %3")
            .arg(int(r.code), 2, 16, QLatin1Char('0'))
            .arg(QString::fromUtf8(r.payload.left(40)), r.error)
            .trimmed();
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, coap-min\n", qVersion());

    CoapServer server;
    const bool bound = server.socket.bind(QHostAddress::LocalHost, 0);
    report("the server listens on 127.0.0.1", bound,
           bound ? QStringLiteral("port %1").arg(server.socket.localPort())
                 : server.socket.errorString());
    const QString base = QStringLiteral("coap://127.0.0.1:%1").arg(server.socket.localPort());

    QCoapClient client;
    Result r = finish(client.get(QUrl(base + QStringLiteral("/hello"))));
    report("GET /hello gives 2.05 Content and the text",
           r.finished && r.code == QtCoap::ResponseCode::Content && r.payload == "Hello from Zephyr",
           describe(r) + QStringLiteral(", the server saw %1 requests").arg(server.requests));

    r = finish(client.post(QUrl(base + QStringLiteral("/echo")), QByteArrayLiteral("ping 42")));
    report("POST /echo gives 2.04 Changed and the payload back",
           r.finished && r.code == QtCoap::ResponseCode::Changed && r.payload == "ping 42",
           describe(r));

    r = finish(client.get(QUrl(base + QStringLiteral("/nothing-here"))));
    report("GET of a resource that does not exist gives 4.04",
           r.finished && r.code == QtCoap::ResponseCode::NotFound, describe(r));

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
