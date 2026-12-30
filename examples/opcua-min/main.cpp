// Qt OPC UA with its open62541 backend: endpoints, connect, read, write,
// a refused write, monitoring and disconnect, against open62541's server
// (opcua_min_server.c); before that, an endpoint request and a connect to a
// server that never answers, which must time out while the event loop runs;
// after it, monitoring through a proxy that holds the subscription request
// for 1 s, while the event loop must run too. Each check prints one line
// ending in "yes" or "no", then PASS when all said yes.
//
// Where the server runs: in a Qt with threads, in this program's main
// thread, while the backend works in its own thread. In a Qt without
// threads the backend shares the main thread, and some of its open62541
// calls wait for the answer, so the server must be elsewhere: on native_sim
// tools/check-native-sim.sh runs it as a program of the host.
//
// Which sockets: on native_sim open62541 uses its POSIX architecture, on
// the host's sockets, as Qt does there. On a board or QEMU it uses its
// Zephyr architecture, on Zephyr's sockets (CONFIG_QT_OPCUA).

#include "opcua_min_server.h"

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QHostAddress>
#include <QOpcUaClient>
#include <QOpcUaConnectionSettings>
#include <QOpcUaMonitoringParameters>
#include <QOpcUaNode>
#include <QOpcUaProvider>
#include <QOpcUaUserTokenPolicy>
#include <QPointer>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <algorithm>
#include <chrono>
#include <cstdio>

// Accepts TCP connections and never answers (the silent server below).
static constexpr quint16 OPCUA_MIN_SILENT_PORT = 48401;
// Forwards to the server, and can hold what the client sends (HoldingProxy).
static constexpr quint16 OPCUA_MIN_PROXY_PORT = 48402;

static bool s_allPassed = true;

static void report(const char *what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// Runs the event loop until done() is true or 10 s have passed. It must
// block between events: processEvents(flags, maxtime) does not (it drops
// WaitForMoreEvents), and on native_sim a loop that never blocks stops the
// simulated clock, so no timer ever fires. The tick gives the loop an event
// to wake up for, to look at done() and the time.
template <typename Done>
static bool runUntil(Done done)
{
    QTimer tick;
    tick.start(10);
    QElapsedTimer timer;
    timer.start();
    while (!done() && timer.elapsed() < 10000)
        QCoreApplication::processEvents(QEventLoop::WaitForMoreEvents);
    return done();
}

// Whether the event loop ran: the ticks of a 10 ms timer, and the longest
// time between two of them. Both are needed. On native_sim the clock is
// simulated and stands still while the program waits in a call of the host
// (open62541 waiting for the network), so a blocked loop shows no gap there,
// only too few ticks.
class LoopWatch
{
public:
    LoopWatch()
    {
        QObject::connect(&m_tick, &QTimer::timeout, [this] {
            ++m_ticks;
            m_maxGap = std::max(m_maxGap, m_sinceTick.restart());
        });
        m_tick.start(10);
        m_sinceTick.start();
    }
    int ticks() const { return m_ticks; }
    qint64 maxGap() const { return std::max(m_maxGap, m_sinceTick.elapsed()); }
    // The loop ran through a wait of at least 200 ms.
    bool ran() const { return m_ticks >= 20 && maxGap() < 500; }
    QString describe() const
    {
        return QStringLiteral("%1 ticks, longest stop %2 ms").arg(m_ticks).arg(maxGap());
    }

private:
    QTimer m_tick;
    QElapsedTimer m_sinceTick;
    int m_ticks = 0;
    qint64 m_maxGap = 0;
};

// A TCP proxy in this program, to a server that answers late: it forwards
// both ways, and while held it keeps what the client sends until release().
// It runs in this thread, so it only forwards while the event loop runs.
class HoldingProxy
{
public:
    bool listen(quint16 port, quint16 serverPort)
    {
        m_serverPort = serverPort;
        QObject::connect(&m_listener, &QTcpServer::newConnection, [this] {
            while (QTcpSocket *client = m_listener.nextPendingConnection()) {
                auto server = new QTcpSocket(client);
                server->connectToHost(QHostAddress::LocalHost, m_serverPort);
                QObject::connect(client, &QTcpSocket::readyRead, client, [this, client, server] {
                    const QByteArray data = client->readAll();
                    if (m_held)
                        m_heldData.append(Held{server, data});
                    else
                        server->write(data);
                });
                QObject::connect(server, &QTcpSocket::readyRead, client, [client, server] {
                    client->write(server->readAll());
                });
                QObject::connect(client, &QTcpSocket::disconnected, client, &QObject::deleteLater);
                QObject::connect(server, &QTcpSocket::disconnected, client, &QTcpSocket::disconnectFromHost);
            }
        });
        return m_listener.listen(QHostAddress::LocalHost, port);
    }
    void hold() { m_held = true; }
    void release()
    {
        m_held = false;
        for (const Held &held : std::as_const(m_heldData)) {
            if (held.server)
                held.server->write(held.data);
        }
        m_heldData.clear();
    }

private:
    // What the client sent while held, for the socket to the server; that
    // socket is a child of the client's, which is deleted when it closes.
    struct Held
    {
        QPointer<QTcpSocket> server;
        QByteArray data;
    };
    QTcpServer m_listener;
    quint16 m_serverPort = 0;
    bool m_held = false;
    QList<Held> m_heldData;
};

static int finish()
{
    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);

#if QT_CONFIG(thread)
    UA_Server *server = opcua_min_server_new();
    report("server in this program started", server && UA_Server_run_startup(server) == UA_STATUSCODE_GOOD);
    QTimer serverTimer;
    QObject::connect(&serverTimer, &QTimer::timeout, [server] { UA_Server_run_iterate(server, false); });
    serverTimer.start(5);
#endif

    const QUrl url(QStringLiteral("opc.tcp://127.0.0.1:%1").arg(OPCUA_MIN_PORT));
    QOpcUaProvider provider;
    report("open62541 backend available",
           QOpcUaProvider::availableBackends().contains(QLatin1String("open62541")),
           QOpcUaProvider::availableBackends().join(QLatin1Char(' ')));
    QOpcUaClient *client = provider.createClient(QStringLiteral("open62541"));
    if (!client) {
        report("client created", false);
        return finish();
    }

    // First a server that takes the TCP connection and never answers. The
    // endpoint request and the connect give up after their timeouts, and the
    // event loop runs meanwhile: in a Qt without threads the backend shares
    // this thread, so a wait inside open62541 would stop it for the whole
    // timeout. These checks need no OPC UA server, so they come first.
    QTcpServer silent;
    report("silent server listens", silent.listen(QHostAddress::LocalHost, OPCUA_MIN_SILENT_PORT));
    const QUrl silentUrl(QStringLiteral("opc.tcp://127.0.0.1:%1").arg(OPCUA_MIN_SILENT_PORT));
    {
        bool done = false;
        QOpcUa::UaStatusCode status = QOpcUa::Good;
        const auto c = QObject::connect(client, &QOpcUaClient::endpointsRequestFinished,
                                        [&](const QList<QOpcUaEndpointDescription> &, QOpcUa::UaStatusCode s) {
            status = s;
            done = true;
        });
        LoopWatch watch;
        client->requestEndpoints(silentUrl);
        runUntil([&] { return done; });
        QObject::disconnect(c);
        report("silent server: endpoint request fails, the loop keeps running",
               done && status != QOpcUa::Good && watch.ran(),
               QStringLiteral("status 0x%1, %2")
                       .arg(quint32(status), 8, 16, QLatin1Char('0')).arg(watch.describe()));
    }
    {
        const QOpcUaConnectionSettings oldSettings = client->connectionSettings();
        QOpcUaConnectionSettings settings = oldSettings;
        settings.setConnectTimeout(std::chrono::seconds(1));
        client->setConnectionSettings(settings);
        QOpcUaEndpointDescription silentEndpoint;
        silentEndpoint.setEndpointUrl(silentUrl.toString());
        silentEndpoint.setSecurityPolicy(QStringLiteral("http://opcfoundation.org/UA/SecurityPolicy#None"));
        silentEndpoint.setSecurityMode(QOpcUaEndpointDescription::None);
        QOpcUaUserTokenPolicy anonymous;
        anonymous.setTokenType(QOpcUaUserTokenPolicy::TokenType::Anonymous);
        silentEndpoint.setUserIdentityTokens({anonymous});
        LoopWatch watch;
        QElapsedTimer took;
        took.start();
        client->connectToEndpoint(silentEndpoint);
        runUntil([&] {
            return client->state() == QOpcUaClient::Disconnected && client->error() != QOpcUaClient::NoError;
        });
        report("silent server: connect times out, the loop keeps running",
               client->state() == QOpcUaClient::Disconnected && client->error() != QOpcUaClient::NoError
                       && took.elapsed() < 3000 && watch.ran(),
               QStringLiteral("error %1 after %2 ms, %3")
                       .arg(int(client->error())).arg(took.elapsed()).arg(watch.describe()));
        client->setConnectionSettings(oldSettings);
    }

    // Endpoints: the one without security.
    QList<QOpcUaEndpointDescription> endpoints;
    bool endpointsDone = false;
    QObject::connect(client, &QOpcUaClient::endpointsRequestFinished,
                     [&](const QList<QOpcUaEndpointDescription> &list, QOpcUa::UaStatusCode) {
        endpoints = list;
        endpointsDone = true;
    });
    client->requestEndpoints(url);
    runUntil([&] { return endpointsDone; });
    QOpcUaEndpointDescription endpoint;
    for (const auto &e : std::as_const(endpoints)) {
        if (e.securityPolicy().endsWith(QLatin1String("#None")))
            endpoint = e;
    }
    report("endpoints: one without security", !endpoint.endpointUrl().isEmpty(),
           QStringLiteral("%1 endpoints").arg(endpoints.size()));
    if (endpoint.endpointUrl().isEmpty())
        return finish();

    client->connectToEndpoint(endpoint);
    // Wait first: the detail must show the state after the wait, and the
    // arguments of report() may be evaluated in any order.
    const bool connected = runUntil([&] { return client->state() == QOpcUaClient::Connected; });
    report("connected", connected,
           QStringLiteral("state %1, error %2").arg(int(client->state())).arg(int(client->error())));
    if (client->state() != QOpcUaClient::Connected)
        return finish();

    // Read, write, read again.
    QOpcUaNode *answer = client->node(QStringLiteral("ns=1;s=answer"));
    int reads = 0;
    QObject::connect(answer, &QOpcUaNode::attributeRead, [&](QOpcUa::NodeAttributes) { ++reads; });
    answer->readValueAttribute();
    runUntil([&] { return reads == 1; });
    report("read answer: 42", answer->valueAttribute().toInt() == 42, answer->valueAttribute().toString());

    int writes = 0;
    QOpcUa::UaStatusCode writeStatus = QOpcUa::Bad;
    QObject::connect(answer, &QOpcUaNode::attributeWritten,
                     [&](QOpcUa::NodeAttribute, QOpcUa::UaStatusCode status) { writeStatus = status; ++writes; });
    answer->writeValueAttribute(7, QOpcUa::Types::Int32);
    runUntil([&] { return writes == 1; });
    answer->readValueAttribute();
    runUntil([&] { return reads == 2; });
    report("write answer = 7, read it back", writeStatus == QOpcUa::Good && answer->valueAttribute().toInt() == 7,
           answer->valueAttribute().toString());

    // The server refuses a write to a read-only variable.
    QOpcUaNode *counter = client->node(QStringLiteral("ns=1;s=counter"));
    int counterWrites = 0;
    QOpcUa::UaStatusCode counterWriteStatus = QOpcUa::Good;
    QObject::connect(counter, &QOpcUaNode::attributeWritten,
                     [&](QOpcUa::NodeAttribute, QOpcUa::UaStatusCode status) { counterWriteStatus = status; ++counterWrites; });
    counter->writeValueAttribute(1, QOpcUa::Types::Int32);
    runUntil([&] { return counterWrites == 1; });
    report("write to the read-only counter is refused", counterWrites == 1 && counterWriteStatus != QOpcUa::Good,
           QStringLiteral("status 0x%1").arg(quint32(counterWriteStatus), 8, 16, QLatin1Char('0')));

    // Monitoring: the counter goes up every 100 ms.
    bool monitoring = false;
    QList<int> changes;
    QObject::connect(counter, &QOpcUaNode::enableMonitoringFinished,
                     [&](QOpcUa::NodeAttribute, QOpcUa::UaStatusCode status) { monitoring = status == QOpcUa::Good; });
    QObject::connect(counter, &QOpcUaNode::dataChangeOccurred,
                     [&](QOpcUa::NodeAttribute, const QVariant &value) { changes << value.toInt(); });
    counter->enableMonitoring(QOpcUa::NodeAttribute::Value, QOpcUaMonitoringParameters(100));
    runUntil([&] { return changes.size() >= 3; });
    bool increasing = changes.size() >= 3;
    for (qsizetype i = 1; i < changes.size(); ++i)
        increasing = increasing && changes[i] > changes[i - 1];
    QStringList seen;
    for (int c : std::as_const(changes))
        seen << QString::number(c);
    report("monitoring: the counter's changes arrive, going up", monitoring && increasing, seen.join(QLatin1Char(' ')));

    // A server that answers the subscription request late. A second client
    // connects through HoldingProxy; then the proxy holds what it sends for
    // 1 s while it asks for monitoring (CreateSubscription and
    // CreateMonitoredItems). The event loop must run meanwhile: in a Qt
    // without threads a call that waits inside open62541 stops it, and the
    // proxy with it, until the request timeout. The loop's ticks are counted
    // when the answer to enableMonitoring() comes: on native_sim the clock
    // stands still while the program waits in a call of the host, so a
    // blocked loop shows only too few ticks.
    HoldingProxy proxy;
    report("proxy to the server listens", proxy.listen(OPCUA_MIN_PROXY_PORT, OPCUA_MIN_PORT));
    QOpcUaClient *proxied = provider.createClient(QStringLiteral("open62541"));
    QOpcUaEndpointDescription proxiedEndpoint = endpoint;
    proxiedEndpoint.setEndpointUrl(QStringLiteral("opc.tcp://127.0.0.1:%1").arg(OPCUA_MIN_PROXY_PORT));
    proxied->connectToEndpoint(proxiedEndpoint);
    const bool proxiedConnected = runUntil([&] { return proxied->state() == QOpcUaClient::Connected; });
    report("connected through the proxy", proxiedConnected,
           QStringLiteral("state %1, error %2").arg(int(proxied->state())).arg(int(proxied->error())));
    if (proxied->state() == QOpcUaClient::Connected) {
        QOpcUaNode *heldCounter = proxied->node(QStringLiteral("ns=1;s=counter"));
        bool answered = false;
        QOpcUa::UaStatusCode monitoringStatus = QOpcUa::Bad;
        QString atAnswer;
        bool loopRan = false;
        int heldChanges = 0;
        QElapsedTimer took;
        LoopWatch watch;
        QObject::connect(heldCounter, &QOpcUaNode::enableMonitoringFinished,
                         [&](QOpcUa::NodeAttribute, QOpcUa::UaStatusCode status) {
            answered = true;
            monitoringStatus = status;
            loopRan = watch.ran();
            atAnswer = watch.describe();
        });
        QObject::connect(heldCounter, &QOpcUaNode::dataChangeOccurred, [&] { ++heldChanges; });
        proxy.hold();
        QTimer::singleShot(1000, [&] { proxy.release(); });
        took.start();
        heldCounter->enableMonitoring(QOpcUa::NodeAttribute::Value, QOpcUaMonitoringParameters(100));
        runUntil([&] { return answered && heldChanges >= 1; });
        report("subscription held for 1 s: the loop keeps running, then monitoring works",
               loopRan && monitoringStatus == QOpcUa::Good && heldChanges >= 1,
               QStringLiteral("status 0x%1 after %2 ms, %3, %4 changes")
                   .arg(quint32(monitoringStatus), 8, 16, QLatin1Char('0'))
                   .arg(took.elapsed()).arg(atAnswer).arg(heldChanges));
        proxy.release();
        delete heldCounter;
        proxied->disconnectFromEndpoint();
        runUntil([&] { return proxied->state() == QOpcUaClient::Disconnected; });
    }
    delete proxied;

    delete answer;
    delete counter;
    client->disconnectFromEndpoint();
    report("disconnected", runUntil([&] { return client->state() == QOpcUaClient::Disconnected; }));

    delete client;

#if QT_CONFIG(thread)
    serverTimer.stop();
    if (server) {
        UA_Server_run_shutdown(server);
        UA_Server_delete(server);
    }
#endif
    return finish();
}
