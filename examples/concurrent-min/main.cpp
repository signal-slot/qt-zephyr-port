// QtConcurrent and QFuture. Each check prints one line ending in "yes" or
// "no", then PASS when all said yes.
//
// Qt Concurrent needs a Qt built with threads: the tasks run on the threads
// of the global QThreadPool, and the test checks that too.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QFuture>
#include <QFutureSynchronizer>
#include <QFutureWatcher>
#include <QList>
#include <QMutex>
#include <QPromise>
#include <QSemaphore>
#include <QSet>
#include <QThread>
#include <QThreadPool>
#include <QTimer>
#include <QtConcurrent>
#include <cstdio>
#include <atomic>
#include <memory>
#include <stdexcept>

static bool s_allPassed = true;

static void report(const char *what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

static int square(int x) { return x * x; }

// Counts the warnings of QWaitCondition ("QWaitCondition: mutex init
// failure: ..."), and passes all messages on.
static std::atomic<int> s_waitConditionWarnings{0};
static QtMessageHandler s_previousHandler = nullptr;

static void countWaitConditionWarnings(QtMsgType type, const QMessageLogContext &context,
                                       const QString &message)
{
    if (message.startsWith(QLatin1StringView("QWaitCondition")))
        ++s_waitConditionWarnings;
    s_previousHandler(type, context, message);
}

static QMutex s_threadsLock;
static QSet<QThread *> s_threads;

static int squareAndNote(int x)
{
    QMutexLocker locker(&s_threadsLock);
    s_threads.insert(QThread::currentThread());
    return x * x;
}

struct Counter
{
    int base = 100;
    int add(int x) const { return base + x; }
};

// Runs the event loop until done() or the timeout. It blocks between events.
template<typename Done>
static bool waitFor(Done done, int timeoutMs)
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
    QThread *const mainThread = QThread::currentThread();
    std::printf("maxThreadCount: %d\n", QThreadPool::globalInstance()->maxThreadCount());

    // run(): a function, a lambda with arguments, a member function.
    QFuture<int> f1 = QtConcurrent::run(square, 12);
    report("run function", f1.result() == 144, QString::number(f1.result()));
    QFuture<QString> f2 = QtConcurrent::run([](const QString &s, int n) { return s.repeated(n); },
                                            QStringLiteral("ab"), 3);
    report("run lambda with arguments", f2.result() == QLatin1String("ababab"));
    Counter counter;
    QFuture<int> f3 = QtConcurrent::run(&Counter::add, &counter, 5);
    report("run member function", f3.result() == 105);

    // Where the task ran.
    // result() and waitForFinished() run a task that has not started in the
    // calling thread, so the task starts first and waits for the flag.
    std::atomic<bool> go = false;
    QFuture<QThread *> where = QtConcurrent::run([&go] {
        while (!go)
            QThread::msleep(1);
        return QThread::currentThread();
    });
    QThread::msleep(200);
    go = true;
    where.waitForFinished();
    report("task runs on another thread", where.result() != mainThread);

    // mapped, filtered, mappedReduced and the blocking variants.
    QList<int> input;
    for (int i = 1; i <= 200; ++i)
        input << i;
    const QList<int> squares = QtConcurrent::mapped(input, squareAndNote).results();
    bool inOrder = squares.size() == input.size();
    for (int i = 0; inOrder && i < squares.size(); ++i)
        inOrder = squares[i] == input[i] * input[i];
    report("mapped keeps the order", inOrder, QString::number(squares.size()));
    report("mapped runs on pool threads", !s_threads.isEmpty() && !s_threads.contains(mainThread),
           QStringLiteral("%1 thread(s)").arg(s_threads.size()));

    const QList<int> even = QtConcurrent::blockingFiltered(input, [](int x) { return x % 2 == 0; });
    report("blockingFiltered", even.size() == 100 && even.first() == 2 && even.last() == 200);

    const int sum = QtConcurrent::blockingMappedReduced<int>(
        input, square, [](int &total, int x) { total += x; });
    report("blockingMappedReduced", sum == 2686700, QString::number(sum));

    QList<int> mutated = input;
    QtConcurrent::blockingMap(mutated, [](int &x) { x += 1; });
    report("blockingMap", mutated.first() == 2 && mutated.last() == 201);

    // QFutureWatcher: results arrive in the event loop of this thread.
    QFutureWatcher<int> watcher;
    int seen = 0;
    bool finished = false;
    QObject::connect(&watcher, &QFutureWatcher<int>::resultReadyAt, &watcher, [&](int) { ++seen; });
    QObject::connect(&watcher, &QFutureWatcher<int>::finished, &watcher, [&] { finished = true; });
    watcher.setFuture(QtConcurrent::mapped(input, square));
    const bool done = waitFor([&] { return finished; }, 5000);
    report("QFutureWatcher signals", done && seen == 200 && watcher.future().resultCount() == 200,
           QStringLiteral("%1 results").arg(seen));

    // QPromise: results, progress and a continuation, made by hand.
    QPromise<int> promise;
    QFuture<int> promised = promise.future();
    promise.start();
    promise.addResult(1);
    promise.addResult(2);
    promise.setProgressRange(0, 10);
    promise.setProgressValue(10);
    promise.finish();
    promised.waitForFinished();
    report("QPromise results", promised.isFinished() && promised.results() == QList<int>({1, 2})
                                   && promised.progressValue() == 10);

    QFuture<int> chained = QtConcurrent::run(square, 7).then([](int v) { return v + 1; });
    report("QFuture::then", chained.result() == 50, QString::number(chained.result()));

    // Exceptions: first plain C++ in this thread and in a QThread, then
    // through a task, which must carry it to result().
    bool plain = false;
    try {
        throw std::runtime_error("plain");
    } catch (const std::exception &) {
        plain = true;
    }
    report("exception in the main thread", plain);

    std::atomic<bool> inThread = false;
    std::unique_ptr<QThread> thrower(QThread::create([&] {
        try {
            throw std::runtime_error("in a thread");
        } catch (const std::exception &) {
            inThread = true;
        }
    }));
    thrower->start();
    thrower->wait(5000);
    report("exception in a QThread", inThread);

    bool caught = false;
    try {
        QtConcurrent::run([]() -> int { throw std::runtime_error("boom"); }).result();
    } catch (const QException &) {
        caught = true;
    } catch (const std::exception &) {
        caught = true;
    }
    report("exception reaches result()", caught);

    // Cancel: a promise that checks isCanceled().
    QPromise<int> slow;
    QFuture<int> slowFuture = slow.future();
    slow.start();
    slowFuture.cancel();
    report("cancel", slowFuture.isCanceled() && slow.isCanceled());
    slow.finish();

    QFutureSynchronizer<int> synchronizer;
    for (int i = 0; i < 8; ++i)
        synchronizer.addFuture(QtConcurrent::run(square, i));
    synchronizer.waitForFinished();
    report("QFutureSynchronizer", synchronizer.futures().size() == 8
                                      && synchronizer.futures().at(7).result() == 49);

    // Many live futures. Each QFuture has two QWaitConditions. On Zephyr they
    // must not take POSIX condition variables and mutexes, which come from
    // fixed pools (CONFIG_MAX_PTHREAD_COND_COUNT and ..._MUTEX_COUNT): when
    // they did, about the 64th live future made QWaitCondition print "mutex
    // init failure", and waiting on it did not work.
    {
        constexpr int Count = 1000;
        s_previousHandler = qInstallMessageHandler(countWaitConditionWarnings);
        QSemaphore gate;
        QList<QFuture<int>> live;
        live.reserve(Count);
        for (int i = 0; i < Count; ++i) {
            live.append(QtConcurrent::run([&gate, i] {
                gate.acquire();
                gate.release();
                return i;
            }));
        }
        gate.release();
        long long sum = 0;
        for (QFuture<int> &f : live) {
            f.waitForFinished();
            sum += f.result();
        }
        qInstallMessageHandler(s_previousHandler);
        const int warnings = s_waitConditionWarnings.load();
        report("1000 live futures", sum == 1LL * Count * (Count - 1) / 2 && warnings == 0,
               QStringLiteral("(sum %1, %2 QWaitCondition warnings)").arg(sum).arg(warnings));
    }

    QThreadPool::globalInstance()->waitForDone();
    report("pool is idle", QThreadPool::globalInstance()->activeThreadCount() == 0);

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
