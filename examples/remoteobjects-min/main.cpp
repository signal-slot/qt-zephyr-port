// QtRemoteObjects on Zephyr: a QRemoteObjectHost with the source of an
// object and a QRemoteObjectNode with its replica, over TCP on the loopback
// address. Each check prints one line ending in "yes" or "no", then PASS when
// all said yes.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QRemoteObjectHost>
#include <QRemoteObjectNode>
#include <QTimer>
#include <QUrl>
#include <cstdio>
#include <functional>

#include "rep_counter_replica.h"
#include "rep_counter_source.h"

static bool s_allPassed = true;

static void report(const char *what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// Runs the event loop until done() or the timeout. It must block between
// events (see websocket-min): the timer makes sure there is one to wake up for.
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

// The source: the slot of the .rep file runs here when a replica calls it.
class Counter : public CounterSimpleSource
{
public:
    void increment(int amount) override { setCount(count() + amount); }
};

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    const QUrl address(QStringLiteral("tcp://127.0.0.1:34567"));

    Counter source;
    source.setName(QStringLiteral("boiler"));
    source.setCount(5);
    QRemoteObjectHost host(address);
    report("host enables the source", host.enableRemoting(&source));

    QRemoteObjectNode node;
    report("node connects", node.connectToNode(address));
    QSharedPointer<CounterReplica> replica(node.acquire<CounterReplica>());
    report("replica gets the state of the source",
           waitFor([&] { return replica->isInitialized(); }, 10000)
               && replica->name() == QLatin1String("boiler") && replica->count() == 5);

    // A change of the source reaches the replica.
    source.setCount(9);
    report("source change reaches the replica",
           waitFor([&] { return replica->count() == 9; }, 10000));

    // A slot called on the replica runs on the source, and the new value comes back.
    replica->increment(3);
    report("slot runs on the source", waitFor([&] { return source.count() == 12; }, 10000));
    report("slot result reaches the replica", waitFor([&] { return replica->count() == 12; }, 10000));

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
