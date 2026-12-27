// Qt's monotonic clock must be Zephyr's. QTimer runs on k_timer; if
// QElapsedTimer read another clock, code that times a QTimer, or a gap
// between two events, would measure wrong. On native_sim that other
// clock is the host's: simulated time stands still while the process
// computes, and the host's clock does not (the module's
// qzephyr_monotonic_nsecs() makes the two one clock). Each check prints
// one line ending in "yes" or "no", then PASS when all said yes.

#include <QCoreApplication>
#include <QDeadlineTimer>
#include <QElapsedTimer>
#include <QTimer>
#include <chrono>
#include <cstdio>
#include <limits>

extern "C" int64_t clock_min_uptime_us(void);

using namespace std::chrono;
using namespace std::chrono_literals;

static bool s_allPassed = true;

static void report(const char *what, bool ok, const char *detail = "")
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", *detail ? " " : "", detail);
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// Host CPU work: tens of milliseconds of real time on a PC, in which
// native_sim's simulated time does not move. Simulated time then lags the
// host's clock, and native_sim lets it catch up: the next 300 ms of
// simulated time pass in less real time.
static void compute()
{
    volatile unsigned sum = 0;
    for (unsigned i = 0; i < 30000000; ++i)
        sum = sum + i;
}

static constexpr int Runs = 5;
static constexpr int TimeoutMs = 300;
// The example runs with 1 ms ticks (check-native-sim.sh), so Zephyr's
// uptime moves in 1 ms steps.
static constexpr qint64 BoundUs = 2000;

static void timedRun(int run)
{
    if (run == Runs) {
        QCoreApplication::quit();
        return;
    }
    compute();
    auto *qt = new QElapsedTimer;
    qt->start();
    const qint64 zephyrStart = clock_min_uptime_us();
    QTimer::singleShot(TimeoutMs, Qt::PreciseTimer, [qt, zephyrStart, run] {
        const qint64 qtUs = qt->nsecsElapsed() / 1000;
        const qint64 zephyrUs = clock_min_uptime_us() - zephyrStart;
        delete qt;
        char detail[96];
        std::snprintf(detail, sizeof detail, "(QElapsedTimer %lld us, Zephyr %lld us)",
                      static_cast<long long>(qtUs), static_cast<long long>(zephyrUs));
        report("a QTimer timed by QElapsedTimer and by Zephyr agrees",
               qAbs(qtUs - zephyrUs) <= BoundUs, detail);
        timedRun(run + 1);
    });
}

// QDeadlineTimer converts to and from std::chrono::steady_clock, which
// application code reads itself. On native_sim that is the host's clock,
// not Qt's: the conversion must go through the remaining time and keep
// Forever and expired timers as they are.
static void deadlineChecks()
{
    using TP = steady_clock::time_point;

    QDeadlineTimer timer(500ms);
    const nanoseconds off = timer.deadline<steady_clock>() - (steady_clock::now() + 500ms);
    report("deadline<steady_clock>() is in steady_clock's time", qAbs(off.count()) < 50'000'000);

    QDeadlineTimer set;
    set.setDeadline(steady_clock::now() + 500ms);
    const qint64 left = set.remainingTime();
    report("setDeadline(steady_clock time) leaves that much time", left > 400 && left <= 500);

    report("Forever gives time_point::max()",
           QDeadlineTimer(QDeadlineTimer::Forever).deadline<steady_clock>() == TP::max());

    QDeadlineTimer neverExpires;
    neverExpires.setDeadline(TP::max());
    report("setDeadline(time_point::max()) gives Forever", neverExpires.isForever());

    QDeadlineTimer longPast;
    longPast.setDeadline(TP::min());
    report("setDeadline(time_point::min()) has expired",
           longPast.hasExpired() && !longPast.isForever());

    QDeadlineTimer farAway;
    farAway.setDeadline(TP::max() - 1ns);
    report("setDeadline(time_point::max() - 1 ns) has not expired and is not Forever",
           !farAway.hasExpired() && !farAway.isForever());

    const QDeadlineTimer expired(0ms);  // Qt's "expired" value
    report("an expired timer's deadline<steady_clock>() has passed",
           expired.hasExpired() && expired.deadline<steady_clock>() <= steady_clock::now());
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    deadlineChecks();
    QTimer::singleShot(0, [] { timedRun(0); });
    app.exec();
    std::puts(s_allPassed ? "PASS" : "FAIL");
    return s_allPassed ? 0 : 1;
}
