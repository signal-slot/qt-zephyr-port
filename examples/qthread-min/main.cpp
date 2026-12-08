// QThread, QMutex, QWaitCondition and queued signals between threads.
//
// Four QThreads each run an event loop with a Worker moved to it.  The
// main thread starts them with a queued signal; every worker then waits on
// one QWaitCondition gate, adds to a QMutex-protected counter, and reports
// back to the main thread with a queued signal.  Then the life cycle:
// QThread::create() + wait(), terminate(), a restarted QThread, and 100
// threads one after another (each needs a stack, and gives it back).
//
// The times printed say nothing about a board when the test runs on QEMU.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QMutex>
#include <QSet>
#include <QThread>
#include <QTimer>
#include <QWaitCondition>
#include <atomic>
#include <cstdio>
#include <memory>

#ifdef __ZEPHYR__
#include <zephyr/kernel.h>
static int currentCpu()
{
#ifdef CONFIG_SMP
    unsigned int key = arch_irq_lock();
    const int id = arch_curr_cpu()->id;
    arch_irq_unlock(key);
    return id;
#else
    return 0;
#endif
}
#else
static int currentCpu() { return -1; }
#endif

// QThread::create() + wait(), terminate() of a sleeping thread, and a
// restarted QThread.  Returns true when all three behave.
static bool lifecycleChecks()
{
    bool ok = true;
    QElapsedTimer phase;
    phase.start();

    std::atomic<bool> ran = false;
    std::unique_ptr<QThread> once(QThread::create([&] { QThread::msleep(10); ran = true; }));
    once->start();
    const bool joined = once->wait(5000);
    std::printf("QThread::create + wait: %s (%lld ms)\n", joined && ran ? "yes" : "no", phase.restart());
    ok = ok && joined && ran;

    std::unique_ptr<QThread> looping(QThread::create([] {
        for (;;)
            QThread::msleep(100);
    }));
    looping->start();
    QThread::msleep(50);
    looping->terminate();
    const bool terminated = looping->wait(5000);
    std::printf("terminate + wait: %s (%lld ms)\n", terminated && looping->isFinished() ? "yes" : "no", phase.restart());
    ok = ok && terminated && looping->isFinished();

    struct Counting : QThread
    {
        std::atomic<int> runs = 0;
        void run() override { ++runs; }
    } again;
    again.start();
    again.wait();
    again.start();
    const bool restarted = again.wait(5000) && again.runs == 2;
    std::printf("restart: %s (%lld ms)\n", restarted ? "yes" : "no", phase.restart());
    ok = ok && restarted;

    // Each start allocates a stack; finished threads must give theirs back.
    int sequential = 0;
    for (int i = 0; i < 100; ++i) {
        std::unique_ptr<QThread> t(QThread::create([] {}));
        t->start();
        if (!t->wait(5000) || !t->isFinished())
            break;
        ++sequential;
    }
    std::printf("100 threads one after another: %d finished (%lld ms)\n", sequential, phase.restart());
    ok = ok && sequential == 100;

    return ok;
}

static constexpr int Workers = 4;
static constexpr int Rounds = 100000;

struct Shared
{
    QMutex mutex;
    QWaitCondition gate;
    bool open = false;
    int waiting = 0;
    long counter = 0;
    QSet<Qt::HANDLE> threadIds;
    QSet<int> cpus;
};

class Worker : public QObject
{
    Q_OBJECT
public:
    explicit Worker(Shared *shared) : m_shared(shared) {}

public slots:
    void run()
    {
        Shared &s = *m_shared;
        {
            QMutexLocker locker(&s.mutex);
            ++s.waiting;
            while (!s.open)
                s.gate.wait(&s.mutex);
        }
        for (int i = 0; i < Rounds; ++i) {
            QMutexLocker locker(&s.mutex);
            ++s.counter;
            if ((i & 0x3ff) == 0)
                s.cpus.insert(currentCpu());
        }
        {
            QMutexLocker locker(&s.mutex);
            s.threadIds.insert(QThread::currentThreadId());
        }
        emit finished(QThread::currentThread());
    }

signals:
    void finished(QThread *thread);

private:
    Shared *m_shared;
};

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    std::printf("Qt %s, QThread::idealThreadCount() %d\n", qVersion(),
                QThread::idealThreadCount());

    Shared shared;
    QList<QThread *> threads;
    int done = 0;
    bool otherThreadReported = true;
    QElapsedTimer elapsed;

    for (int i = 0; i < Workers; ++i) {
        auto *thread = new QThread;
        auto *worker = new Worker(&shared);
        worker->moveToThread(thread);
        QObject::connect(thread, &QThread::started, worker, &Worker::run);
        QObject::connect(thread, &QThread::finished, worker, &QObject::deleteLater);
        QObject::connect(worker, &Worker::finished, &app, [&](QThread *from) {
            // Queued: this runs on the main thread.
            if (QThread::currentThread() != app.thread() || from == app.thread())
                otherThreadReported = false;
            if (++done == Workers) {
                for (QThread *t : threads) {
                    t->quit();
                    t->wait();
                }
                const bool lifecycle = lifecycleChecks();
                const bool pass = lifecycle && shared.counter == long(Workers) * Rounds
                        && shared.threadIds.size() == Workers
                        && !shared.threadIds.contains(QThread::currentThreadId())
                        && otherThreadReported;
                QString cpus;
                for (int c : std::as_const(shared.cpus))
                    cpus += QString::number(c) + u' ';
                std::printf("counter %ld (expected %ld)\n", shared.counter, long(Workers) * Rounds);
                std::printf("distinct worker thread ids %lld, none is the main thread: %s\n",
                            qlonglong(shared.threadIds.size()),
                            shared.threadIds.contains(QThread::currentThreadId()) ? "no" : "yes");
                std::printf("cpus used: %s\n", qPrintable(cpus));
                std::printf("queued signals delivered on the main thread: %s\n",
                            otherThreadReported ? "yes" : "no");
                std::printf("finished after %lld ms\n%s\n", elapsed.elapsed(),
                            pass ? "PASS" : "FAIL");
                std::fflush(stdout);
                qDeleteAll(threads);
                QCoreApplication::exit(pass ? 0 : 1);
            }
        });
        threads.append(thread);
    }

    elapsed.start();
    for (QThread *t : threads)
        t->start();

    // Open the gate once every worker is waiting on it.
    QTimer poll;
    QObject::connect(&poll, &QTimer::timeout, &app, [&] {
        QMutexLocker locker(&shared.mutex);
        if (shared.waiting == Workers && !shared.open) {
            shared.open = true;
            shared.gate.wakeAll();
            poll.stop();
        }
    });
    poll.start(10);

    // QEMU (TCG) took up to 56 s for the whole test on a 20-core host.
    QTimer::singleShot(300000, &app, [] {
        std::printf("TIMEOUT\nFAIL\n");
        std::fflush(stdout);
        QCoreApplication::exit(2);
    });
    return app.exec();
}

#include "main.moc"
