// Qt's default static plugins: the "svg" image-format plugin. Each check
// prints one line ending in "yes" or "no", then PASS when all said yes.

#include <QGuiApplication>
#include <QImage>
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
    report("svg is a supported image format", formats.contains(QLatin1String("svg")),
           formats.join(QLatin1Char(' ')));

    QImageReader reader(QStringLiteral(":/square.svg"));
    const QImage image = reader.read();
    report("svg file read", !image.isNull() && image.size() == QSize(100, 100),
           image.isNull() ? reader.errorString()
                          : QStringLiteral("%1x%2").arg(image.width()).arg(image.height()));
    if (!image.isNull()) {
        report("red at (25,25)", image.pixelColor(25, 25) == QColor(255, 0, 0),
               image.pixelColor(25, 25).name());
        report("white at (75,75)", image.pixelColor(75, 75) == QColor(255, 255, 255),
               image.pixelColor(75, 75).name());
    }

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
