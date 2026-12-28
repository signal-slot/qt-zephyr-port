// Static plugins chosen by the app (no GIF) and by CONFIG_QT_SVG=n (no SVG).
// Each check prints one line ending in "yes" or "no", then PASS when all
// said yes.

#include <QGuiApplication>
#include <QImageReader>
#include <cstdio>

static bool s_allPassed = true;

static void report(const char *what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);

    QStringList formats;
    for (const QByteArray &f : QImageReader::supportedImageFormats())
        formats << QString::fromLatin1(f);
    const QString all = formats.join(QLatin1Char(' '));
    report("gif left out by the app", !formats.contains(QLatin1String("gif")), all);
    report("svg left out by CONFIG_QT_SVG=n", !formats.contains(QLatin1String("svg")));
    report("jpeg still there", formats.contains(QLatin1String("jpeg")));

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
