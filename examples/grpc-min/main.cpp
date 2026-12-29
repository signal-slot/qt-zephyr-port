// QtGrpc on Zephyr: a QGrpcHttp2Channel calls a unary method of a small gRPC
// server that this test runs (HTTP/2 without TLS on the loopback address).
// Each check prints one line ending in "yes" or "no", then PASS when all said
// yes.

#include <QByteArray>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QGrpcCallReply>
#include <QGrpcHttp2Channel>
#include <QHostAddress>
#include <QProtobufSerializer>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUrl>
#include <cstdio>
#include <functional>

#include "echo.qpb.h"
#include "echo_client.grpc.qpb.h"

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

// A gRPC server for one method, as far as a client needs (RFC 9113, gRPC over
// HTTP/2): it takes the frames of a connection, ignores the request's header
// block (the test has one method), and answers each request that ends with
//   HEADERS :status 200, content-type application/grpc
//   DATA    the message of the reply, with gRPC's 5-byte prefix
//   HEADERS grpc-status 0 (the trailers, END_STREAM).
// The header blocks are HPACK literals without Huffman coding (RFC 7541 6.2.1).
class Http2GrpcServer : public QObject
{
public:
    explicit Http2GrpcServer(std::function<QByteArray(const QByteArray &)> handler)
        : m_handler(std::move(handler))
    {
        connect(&m_server, &QTcpServer::newConnection, this, [this] {
            m_socket = m_server.nextPendingConnection();
            connect(m_socket, &QTcpSocket::readyRead, this, [this] { read(); });
            sendFrame(TypeSettings, 0, 0, {}); // our settings: none
        });
    }
    bool listen() { return m_server.listen(QHostAddress::LocalHost, 0); }
    quint16 port() const { return m_server.serverPort(); }
    int requests() const { return m_requests; }

private:
    enum { TypeData = 0, TypeHeaders = 1, TypeSettings = 4, TypePing = 6 };
    enum { FlagEndStream = 1, FlagAck = 1, FlagEndHeaders = 4 };

    void sendFrame(int type, int flags, quint32 stream, const QByteArray &payload)
    {
        QByteArray frame;
        const quint32 length = payload.size();
        frame.append(char(length >> 16)).append(char(length >> 8)).append(char(length));
        frame.append(char(type)).append(char(flags));
        for (int shift = 24; shift >= 0; shift -= 8)
            frame.append(char(stream >> shift));
        m_socket->write(frame + payload);
    }
    static QByteArray literal(const QByteArray &name, const QByteArray &value)
    {
        // "literal header field with incremental indexing, new name".
        return QByteArray(1, char(0x40)) + char(name.size()) + name + char(value.size()) + value;
    }

    void read()
    {
        m_buffer += m_socket->readAll();
        if (!m_prefaceDone) {
            static const QByteArray preface("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n");
            if (m_buffer.size() < preface.size())
                return;
            m_buffer.remove(0, preface.size());
            m_prefaceDone = true;
        }
        while (m_buffer.size() >= 9) {
            const auto *b = reinterpret_cast<const uchar *>(m_buffer.constData());
            const int length = (b[0] << 16) | (b[1] << 8) | b[2];
            if (m_buffer.size() < 9 + length)
                return;
            const int type = b[3];
            const int flags = b[4];
            const quint32 stream = ((b[5] & 0x7f) << 24) | (b[6] << 16) | (b[7] << 8) | b[8];
            const QByteArray payload = m_buffer.mid(9, length);
            m_buffer.remove(0, 9 + length);
            if (type == TypeSettings && !(flags & FlagAck))
                sendFrame(TypeSettings, FlagAck, 0, {});
            else if (type == TypePing && !(flags & FlagAck))
                sendFrame(TypePing, FlagAck, 0, payload);
            else if (type == TypeData)
                m_request[stream] += payload;
            if (type == TypeData && (flags & FlagEndStream))
                answer(stream);
        }
    }

    void answer(quint32 stream)
    {
        ++m_requests;
        const QByteArray framed = m_request.take(stream); // 1 byte flags, 4 bytes length, message
        const QByteArray message = framed.mid(5);
        const QByteArray reply = m_handler(message);
        QByteArray prefix(1, char(0));
        for (int shift = 24; shift >= 0; shift -= 8)
            prefix.append(char(quint32(reply.size()) >> shift));
        sendFrame(TypeHeaders, FlagEndHeaders, stream,
                  QByteArray(1, char(0x88)) + literal("content-type", "application/grpc"));
        sendFrame(TypeData, 0, stream, prefix + reply);
        sendFrame(TypeHeaders, FlagEndHeaders | FlagEndStream, stream, literal("grpc-status", "0"));
        m_socket->flush();
    }

    QTcpServer m_server;
    QTcpSocket *m_socket = nullptr;
    QByteArray m_buffer;
    QHash<quint32, QByteArray> m_request;
    std::function<QByteArray(const QByteArray &)> m_handler;
    bool m_prefaceDone = false;
    int m_requests = 0;
};

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    QProtobufSerializer serializer;

    // The server answers with the text it got and its length.
    Http2GrpcServer server([&](const QByteArray &message) {
        zephyr::min::Request request;
        zephyr::min::Response response;
        if (request.deserialize(&serializer, message)) {
            response.setText(request.text());
            response.setLength(request.text().size());
        }
        return response.serialize(&serializer);
    });
    report("server listens", server.listen());

    zephyr::min::Echo::Client client;
    client.attachChannel(std::make_shared<QGrpcHttp2Channel>(
        QUrl(QStringLiteral("http://127.0.0.1:%1").arg(server.port()))));

    zephyr::min::Request request;
    request.setText(QStringLiteral("hello grpc"));
    std::unique_ptr<QGrpcCallReply> reply = client.Say(request);
    bool finished = false;
    bool ok = false;
    QString what;
    QObject::connect(reply.get(), &QGrpcCallReply::finished, reply.get(),
                     [&](const QGrpcStatus &status) {
                         finished = true;
                         ok = status.isOk();
                         what = status.message();
                         if (const auto response = reply->read<zephyr::min::Response>())
                             ok = ok && response->text() == QLatin1String("hello grpc")
                                 && response->length() == 10;
                         else
                             ok = false;
                     });
    report("unary call", waitFor([&] { return finished; }, 20000) && ok, what);
    report("server saw one request", server.requests() == 1);

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
