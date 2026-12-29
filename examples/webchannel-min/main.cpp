// QtWebChannel on Zephyr: a QWebChannel and a transport of the test, which
// plays the client (in an application it is the JavaScript of a web page).
// Each check prints one line ending in "yes" or "no", then PASS when all said
// yes.

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QJsonArray>
#include <QJsonObject>
#include <QJsonValue>
#include <QObject>
#include <QTimer>
#include <QWebChannel>
#include <QWebChannelAbstractTransport>
#include <cstdio>
#include <functional>

// The message types of the channel's protocol (qmetaobjectpublisher_p.h).
constexpr int TypePropertyUpdate = 2;
constexpr int TypeInit = 3;
constexpr int TypeIdle = 4;
constexpr int TypeInvokeMethod = 6;
constexpr int TypeSetProperty = 9;
constexpr int TypeResponse = 10;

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

// The object the client sees.
class Counter : public QObject
{
    Q_OBJECT
    Q_PROPERTY(int value READ value WRITE setValue NOTIFY valueChanged)
public:
    int value() const { return m_value; }
    void setValue(int value)
    {
        if (value == m_value)
            return;
        m_value = value;
        emit valueChanged(value);
    }
    Q_INVOKABLE int add(int amount)
    {
        setValue(m_value + amount);
        return m_value;
    }
signals:
    void valueChanged(int value);

private:
    int m_value = 7;
};

// What a web view or a WebSocket gives a channel: it collects what the
// channel sends, and the test feeds it what a client would send.
class TestTransport : public QWebChannelAbstractTransport
{
    Q_OBJECT
public:
    void sendMessage(const QJsonObject &message) override { received.append(message); }
    void send(const QJsonObject &message) { emit messageReceived(message, this); }

    // The response to the request with this id, or an empty object.
    QJsonObject response(int id) const
    {
        for (const QJsonObject &message : received)
            if (message["type"].toInt() == TypeResponse && message["id"].toInt() == id)
                return message;
        return {};
    }
    bool hasPropertyUpdate(int value) const
    {
        for (const QJsonObject &message : received) {
            if (message["type"].toInt() != TypePropertyUpdate)
                continue;
            const QJsonArray data = message["data"].toArray();
            for (const QJsonValue &entry : data)
                for (const QJsonValue &property : entry["properties"].toObject())
                    if (property.toInt(-1) == value)
                        return true;
        }
        return false;
    }

    QList<QJsonObject> received;
};

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);

    Counter counter;
    TestTransport transport;
    QWebChannel channel;
    channel.registerObject(QStringLiteral("counter"), &counter);
    channel.connectTo(&transport);

    // The client starts with "init" and gets the description of the object.
    transport.send({{"type", TypeInit}, {"id", 1}});
    const QJsonObject info = transport.response(1)["data"].toObject()["counter"].toObject();
    bool hasValue = false;
    int valueIndex = -1;
    for (const QJsonValue &property : info["properties"].toArray()) {
        const QJsonArray entry = property.toArray(); // [index, name, signal, value]
        if (entry.at(1).toString() == QLatin1String("value")) {
            valueIndex = entry.at(0).toInt(-1);
            hasValue = entry.at(3).toInt(-1) == 7;
        }
    }
    bool hasAdd = false;
    for (const QJsonValue &method : info["methods"].toArray())
        hasAdd = hasAdd || method.toArray().at(0).toString() == QLatin1String("add");
    report("init describes the object", hasValue && hasAdd);

    // A method call: the response has the result.
    transport.send({{"type", TypeInvokeMethod}, {"id", 2}, {"object", "counter"},
                    {"method", "add"}, {"args", QJsonArray{5}}});
    report("method call", transport.response(2)["data"].toInt(-1) == 12 && counter.value() == 12);

    // A property written by the client.
    transport.send({{"type", TypeSetProperty}, {"object", "counter"}, {"property", valueIndex},
                    {"value", 40}});
    report("property set by the client", valueIndex >= 0 && counter.value() == 40);

    // A property changed by the application reaches an idle client.
    transport.send({{"type", TypeIdle}});
    counter.setValue(41);
    report("property update", waitFor([&] { return transport.hasPropertyUpdate(41); }, 5000));

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}

#include "main.moc"
