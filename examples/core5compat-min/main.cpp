// Core5Compat: QTextCodec, QRegExp and QStringRef. Each check prints one
// line ending in "yes" or "no", then PASS when all said yes.

#include <QCoreApplication>
#include <QRegExp>
#include <QStringRef>
#include <QTextCodec>
#include <cstdio>

static bool s_allPassed = true;

static void report(const QByteArray &what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what.constData(), ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// Encodes text with the codec, compares the bytes, and decodes them back.
static void checkCodec(const char *name, const QString &text, const QByteArray &bytes)
{
    QTextCodec *codec = QTextCodec::codecForName(name);
    if (!codec) {
        report(QByteArray("codec ") + name, false, QStringLiteral("not found"));
        return;
    }
    const QByteArray encoded = codec->fromUnicode(text);
    const QString decoded = codec->toUnicode(bytes);
    report(QByteArray("codec ") + name, encoded == bytes && decoded == text,
           QString::fromLatin1(encoded.toHex(' ')));
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);

    const QString euro = QString(QChar(0x20AC)) + QStringLiteral("5");
    const QString nihon = QString::fromUtf8("\xe6\x97\xa5\xe6\x9c\xac"); // 日本
    checkCodec("UTF-8", nihon, QByteArray("\xe6\x97\xa5\xe6\x9c\xac"));
    // QTextCodec's UTF-16 codecs start with a byte order mark, as in Qt 5.
    checkCodec("UTF-16LE", QStringLiteral("Az"), QByteArray("\xff\xfe" "A\0z\0", 6));
    checkCodec("ISO-8859-1", QString(QChar(0xE9)), QByteArray("\xe9"));
    checkCodec("ISO-8859-15", euro, QByteArray("\xa4" "5"));
    checkCodec("Shift_JIS", nihon, QByteArray("\x93\xfa\x96\x7b"));
    report("codec for locale", QTextCodec::codecForLocale() != nullptr,
           QTextCodec::codecForLocale() ? QString::fromLatin1(QTextCodec::codecForLocale()->name())
                                        : QString());

    QRegExp date(QStringLiteral("(\\d{4})-(\\d{2})-(\\d{2})"));
    const int at = date.indexIn(QStringLiteral("log of 2026-12-28 at noon"));
    report("QRegExp captures", at == 7 && date.cap(1) == QLatin1String("2026")
                                   && date.cap(3) == QLatin1String("28"),
           date.capturedTexts().join(QLatin1Char(' ')));
    QRegExp wild(QStringLiteral("*.qml"), Qt::CaseInsensitive, QRegExp::Wildcard);
    report("QRegExp wildcard", wild.exactMatch(QStringLiteral("Main.QML"))
                                   && !wild.exactMatch(QStringLiteral("main.cpp")));

    const QString line = QStringLiteral("key=value");
    const QStringRef value = QStringRef(&line).mid(4);
    report("QStringRef", value == QLatin1String("value") && value.position() == 4,
           value.toString());

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
