// Qt Image Formats: each format is written and read back, or read from
// bytes made here. Each check prints one line ending in "yes" or "no",
// then PASS when all said yes.

#include <QBuffer>
#include <QCoreApplication>
#include <QImage>
#include <QImageReader>
#include <QImageWriter>
#include <cstdio>

static bool s_allPassed = true;

static void report(const QByteArray &what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what.constData(), ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

// A 64x64 image (ICNS takes square sizes only): left half red, right half
// blue, a white pixel at (5,5).
static QImage testImage()
{
    QImage image(64, 64, QImage::Format_RGB32);
    for (int y = 0; y < image.height(); ++y)
        for (int x = 0; x < image.width(); ++x)
            image.setPixel(x, y, x < 32 ? qRgb(255, 0, 0) : qRgb(0, 0, 255));
    image.setPixel(5, 5, qRgb(255, 255, 255));
    return image;
}

// Writes the image in the format, reads it back (the reader finds the
// format from the bytes), and compares the pixels that a lossless format
// keeps. monochrome: WBMP has one bit per pixel, so red and blue both
// become black and only the white pixel stays.
static void roundTrip(const char *format, bool monochrome = false)
{
    const QImage original = testImage();
    QByteArray bytes;
    QBuffer out(&bytes);
    out.open(QIODevice::WriteOnly);
    QImageWriter writer(&out, format);
    if (qstrcmp(format, "webp") == 0)
        writer.setQuality(100); // lossless
    const bool written = writer.write(original);
    out.close();

    QBuffer in(&bytes);
    in.open(QIODevice::ReadOnly);
    QImageReader reader(&in);
    const QByteArray found = reader.format();
    const QImage back = reader.read();
    bool same = !back.isNull() && back.size() == original.size();
    if (same && monochrome) {
        same = back.pixelColor(5, 5) == Qt::white && back.pixelColor(10, 10) == Qt::black;
    } else if (same) {
        for (const QPoint p : {QPoint(5, 5), QPoint(10, 10), QPoint(50, 20)})
            same = same && back.pixel(p) == original.pixel(p);
    }
    report(QByteArray(format) + " written and read back", written && found == format && same,
           QStringLiteral("%1 bytes, read as \"%2\"%3")
                   .arg(bytes.size()).arg(QString::fromLatin1(found))
                   .arg(written ? QString() : QStringLiteral(", ") + writer.errorString()));
}

// An uncompressed 24-bit TGA 2.0 of 2x1 pixels, bottom-up: green, then
// red. The 2.0 footer is needed: Qt's TGA handler reads an image without it
// (TGA 1.0) only since Qt 6.13 (qtimageformats 6bdb2b89c5); before, it
// fails with "Image type (non-TrueVision 2.0) not supported".
static void readTga()
{
    QByteArray tga(18, '\0');
    tga[2] = 2;              // uncompressed true colour
    tga[12] = 2;             // width 2
    tga[14] = 1;             // height 1
    tga[16] = 24;            // bits per pixel
    tga.append("\x00\xff\x00" "\x00\x00\xff", 6); // BGR: green, red
    // Footer: no extension area, no developer directory, the signature.
    tga.append(8, '\0');
    tga.append("TRUEVISION-XFILE.", 18); // with its terminating '\0'
    QBuffer in(&tga);
    in.open(QIODevice::ReadOnly);
    QImageReader reader(&in, "tga");
    const QImage image = reader.read();
    report("tga read", !image.isNull() && image.size() == QSize(2, 1)
                           && image.pixelColor(0, 0) == QColor(0, 255, 0)
                           && image.pixelColor(1, 0) == QColor(255, 0, 0),
           image.isNull() ? reader.errorString() : QString());
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);

    QStringList formats;
    for (const QByteArray &f : QImageReader::supportedImageFormats())
        formats << QString::fromLatin1(f);
    bool all = true;
    // No TIFF: build-qt-zephyr-native-sim.sh turns it off. The TIFF plugin's
    // CMakeLists.txt adds libtiff's OS layer (tif_unix.c) only when CMake's
    // UNIX is true, which it is not for Zephyr, so the plugin does not link.
    // It is kept off: TIFF is of little use on a device.
    for (const char *f : {"webp", "wbmp", "icns", "tga"})
        all = all && formats.contains(QLatin1String(f));
    report("webp, wbmp, icns and tga are supported", all, formats.join(QLatin1Char(' ')));

    roundTrip("webp");
    roundTrip("icns");
    roundTrip("wbmp", true);
    readTga();

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
