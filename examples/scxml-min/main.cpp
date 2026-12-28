// Qt State Machine and Qt SCXML. Each check prints one line ending in
// "yes" or "no", then PASS when all said yes.

#include "trafficlight.h"

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QFinalState>
#include <QScxmlStateMachine>
#include <QSignalTransition>
#include <QState>
#include <QStateMachine>
#include <QTimer>
#include <cstdio>

static bool s_allPassed = true;

static void report(const QByteArray &what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what.constData(), ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// Runs the event loop until done() is true or 5 s have passed. It must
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
    while (!done() && timer.elapsed() < 5000)
        QCoreApplication::processEvents(QEventLoop::WaitForMoreEvents);
    return done();
}

class Button : public QObject
{
    Q_OBJECT
signals:
    void pressed();
};

static QString active(const QScxmlStateMachine &m)
{
    return m.activeStateNames().join(QLatin1Char(','));
}

// The chart, compiled or read at run time, behaves the same.
static void checkTrafficLight(const char *kind, QScxmlStateMachine &m)
{
    const QByteArray k(kind);
    bool finished = false;
    QObject::connect(&m, &QScxmlStateMachine::finished, [&] { finished = true; });
    m.start();
    report(k + " starts in red", runUntil([&] { return m.isActive("red"); }), active(m));
    m.submitEvent("next");
    report(k + " next: green", runUntil([&] { return m.isActive("green"); }), active(m));
    m.submitEvent("next");
    report(k + " next: yellow", runUntil([&] { return m.isActive("yellow"); }), active(m));
    QElapsedTimer t;
    t.start();
    const bool back = runUntil([&] { return m.isActive("red"); });
    report(k + " delayed send: back to red after 50 ms", back && t.elapsed() >= 40,
           QStringLiteral("%1 ms").arg(t.elapsed()));
    m.submitEvent("stop");
    report(k + " stop: finished", runUntil([&] { return finished; }) && !m.isRunning());
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);

    // QStateMachine: idle -> running on a timer, running -> done on a signal.
    {
        QStateMachine machine;
        auto *idle = new QState(&machine);
        auto *running = new QState(&machine);
        auto *done = new QFinalState(&machine);
        QTimer timer;
        timer.setSingleShot(true);
        timer.setInterval(30);
        Button button;
        idle->addTransition(&timer, &QTimer::timeout, running);
        running->addTransition(&button, &Button::pressed, done);
        QObject::connect(idle, &QState::entered, &timer, qOverload<>(&QTimer::start));
        QStringList trace;
        QObject::connect(idle, &QState::entered, [&] { trace << "idle"; });
        QObject::connect(running, &QState::entered, [&] {
            trace << "running";
            QTimer::singleShot(10, &button, &Button::pressed);
        });
        bool finished = false;
        QObject::connect(&machine, &QStateMachine::finished, [&] { finished = true; });
        machine.setInitialState(idle);
        machine.start();
        report("QStateMachine: timer and signal transitions reach the final state",
               runUntil([&] { return finished; }) && trace == QStringList({"idle", "running"}),
               trace.join(QLatin1String(" -> ")));
    }

    // Compiled by qscxmlc at build time.
    {
        TrafficLight light;
        checkTrafficLight("compiled", light);
    }

    // Read from the resource at run time.
    {
        QScxmlStateMachine *m = QScxmlStateMachine::fromFile(":/trafficlight.scxml");
        const bool parsed = m && m->parseErrors().isEmpty();
        report("run time: parsed", parsed,
               m && !m->parseErrors().isEmpty() ? m->parseErrors().first().toString() : QString());
        if (parsed)
            checkTrafficLight("run time", *m);
        delete m;
    }

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}

#include "main.moc"
