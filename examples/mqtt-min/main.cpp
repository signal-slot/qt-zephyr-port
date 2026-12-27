// QtMqtt on Zephyr: a QMqttClient and a small MQTT 3.1.1 broker on a
// QTcpServer, over the loopback address. Each check prints one line ending
// in "yes" or "no", then PASS when all said yes.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QHostAddress>
#include <QMqttClient>
#include <QMqttSubscription>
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

static QByteArray mqttString(const QByteArray &s)
{
    return QByteArray(1, char(s.size() >> 8)) + char(s.size() & 0xff) + s;
}

static QByteArray packet(quint8 typeAndFlags, const QByteArray &body)
{
    QByteArray p(1, char(typeAndFlags));
    qsizetype n = body.size();
    do { // remaining length: 7 bits a byte, the top bit says another follows
        quint8 b = n % 128;
        n /= 128;
        p += char(n > 0 ? b | 0x80 : b);
    } while (n > 0);
    return p + body;
}

// An MQTT 3.1.1 broker for the test, for one client: CONNECT, SUBSCRIBE
// (each filter granted QoS 0, matched by equality), PUBLISH (QoS 0 and 1,
// sent on to the subscriber with QoS 0), PINGREQ and DISCONNECT.
class Broker : public QObject
{
public:
    QTcpServer server;
    QTcpSocket *client = nullptr;
    QByteArray clientId;
    QByteArrayList filters;
    bool clientLeft = false;

    Broker()
    {
        connect(&server, &QTcpServer::newConnection, this, [this] {
            client = server.nextPendingConnection();
            connect(client, &QTcpSocket::readyRead, this, [this] { read(); });
            connect(client, &QTcpSocket::disconnected, this, [this] { clientLeft = true; });
        });
    }

private:
    QByteArray buffer;

    void read()
    {
        buffer += client->readAll();
        while (true) {
            // Fixed header: type and flags, then the remaining length.
            qsizetype length = 0, at = 1;
            int shift = 0;
            bool complete = false;
            while (at < buffer.size() && at <= 4) {
                const quint8 b = quint8(buffer[at++]);
                length |= qsizetype(b & 0x7f) << shift;
                shift += 7;
                if (!(b & 0x80)) {
                    complete = true;
                    break;
                }
            }
            if (!complete || buffer.size() < at + length)
                return;
            const quint8 type = quint8(buffer[0]) >> 4;
            const quint8 flags = quint8(buffer[0]) & 0xf;
            const QByteArray body = buffer.mid(at, length);
            buffer.remove(0, at + length);
            handle(type, flags, body);
        }
    }

    static QByteArray takeString(const QByteArray &b, qsizetype &at)
    {
        const int n = quint8(b[at]) << 8 | quint8(b[at + 1]);
        at += 2 + n;
        return b.mid(at - n, n);
    }

    void handle(quint8 type, quint8 flags, const QByteArray &body)
    {
        switch (type) {
        case 1: { // CONNECT: protocol name, level, flags, keep alive, client id
            qsizetype at = 0;
            takeString(body, at);
            at += 4;
            clientId = takeString(body, at);
            client->write(packet(0x20, QByteArray("\x00\x00", 2))); // CONNACK, accepted
            break;
        }
        case 8: { // SUBSCRIBE: packet id, then filter and QoS pairs
            QByteArray granted;
            qsizetype at = 2;
            while (at < body.size()) {
                filters << takeString(body, at);
                ++at; // requested QoS
                granted += char(0);
            }
            client->write(packet(0x90, body.left(2) + granted)); // SUBACK
            break;
        }
        case 3: { // PUBLISH: topic, packet id when QoS > 0, payload
            const int qos = (flags >> 1) & 3;
            qsizetype at = 0;
            const QByteArray topic = takeString(body, at);
            if (qos > 0) {
                client->write(packet(0x40, body.mid(at, 2))); // PUBACK
                at += 2;
            }
            if (filters.contains(topic))
                client->write(packet(0x30, mqttString(topic) + body.mid(at)));
            break;
        }
        case 12: // PINGREQ
            client->write(packet(0xd0, QByteArray()));
            break;
        case 14: // DISCONNECT
            client->disconnectFromHost();
            break;
        }
    }
};

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, mqtt-min\n", qVersion());

    Broker broker;
    const bool listening = broker.server.listen(QHostAddress::LocalHost, 0);
    report("the broker listens on 127.0.0.1", listening,
           listening ? QStringLiteral("port %1").arg(broker.server.serverPort())
                     : broker.server.errorString());

    QMqttClient client;
    client.setHostname(QStringLiteral("127.0.0.1"));
    client.setPort(broker.server.serverPort());
    client.setProtocolVersion(QMqttClient::MQTT_3_1_1);
    client.setClientId(QStringLiteral("zephyr-mqtt-min"));
    // QMqttClient refuses requestPing() while it sends the keep-alive
    // pings itself.
    client.setAutoKeepAlive(false);
    client.connectToHost();
    waitFor([&] { return client.state() == QMqttClient::Connected; }, 5000);
    report("the client connects", client.state() == QMqttClient::Connected
                   && broker.clientId == "zephyr-mqtt-min",
           QStringLiteral("state %1, error %2").arg(int(client.state())).arg(int(client.error())));

    const QMqttTopicName topic(QStringLiteral("zephyr/test"));
    QMqttSubscription *subscription = client.subscribe(QMqttTopicFilter(topic.name()), 0);
    waitFor([&] { return subscription && subscription->state() == QMqttSubscription::Subscribed; },
            5000);
    report("a subscription is acknowledged",
           subscription && subscription->state() == QMqttSubscription::Subscribed,
           subscription ? QStringLiteral("state %1").arg(int(subscription->state())) : QString());

    QByteArrayList received;
    QObject::connect(&client, &QMqttClient::messageReceived,
                     [&](const QByteArray &message, const QMqttTopicName &t) {
                         if (t == topic)
                             received << message;
                     });
    QList<qint32> sent;
    QObject::connect(&client, &QMqttClient::messageSent, [&](qint32 id) { sent << id; });

    client.publish(topic, QByteArrayLiteral("hello with QoS 0"), 0);
    waitFor([&] { return received.size() >= 1; }, 5000);
    report("a message published with QoS 0 comes back", received == QByteArrayList{"hello with QoS 0"},
           QString::fromUtf8(received.join(", ")));

    // QoS 1: the broker acknowledges it (PUBACK) and the client says so
    // with messageSent(). The payload is larger than one socket read.
    const QByteArray big(64 * 1024, 'z');
    const qint32 id = client.publish(topic, big, 1);
    waitFor([&] { return received.size() >= 2 && sent.contains(id); }, 5000);
    report("a message of 64 KiB published with QoS 1 is acknowledged and comes back",
           id > 0 && sent.contains(id) && received.size() == 2 && received.at(1) == big,
           QStringLiteral("id %1, acknowledged %2, %3 bytes back")
                   .arg(id).arg(sent.contains(id)).arg(received.value(1).size()));

    bool pong = false;
    QObject::connect(&client, &QMqttClient::pingResponseReceived, [&] { pong = true; });
    const bool pinged = client.requestPing();
    waitFor([&] { return pong; }, 5000);
    report("a ping is answered", pinged && pong, pinged ? QString() : QStringLiteral("not sent"));

    client.disconnectFromHost();
    waitFor([&] { return client.state() == QMqttClient::Disconnected && broker.clientLeft; }, 5000);
    report("the client disconnects", client.state() == QMqttClient::Disconnected && broker.clientLeft);

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
