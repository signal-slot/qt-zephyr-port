// Qt OPC UA with its open62541 backend: endpoints, connect, read, write,
// a refused write, monitoring and disconnect, against open62541's server
// (opcua_min_server.c). Each check prints one line ending in "yes" or
// "no", then PASS when all said yes.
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
#include <QOpcUaClient>
#include <QOpcUaMonitoringParameters>
#include <QOpcUaNode>
#include <QOpcUaProvider>
#include <QTimer>
#include <cstdio>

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
    report("connected", runUntil([&] { return client->state() == QOpcUaClient::Connected; }),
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
