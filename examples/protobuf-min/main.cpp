// QtProtobuf on Zephyr: messages are serialized, compared with the bytes the
// protobuf wire format prescribes, and read back. Each check prints one line
// ending in "yes" or "no", then PASS when all said yes.

#include <QByteArray>
#include <QCoreApplication>
#include <QProtobufSerializer>
#include <cstdio>

#include "sensors.qpb.h"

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
    QCoreApplication app(argc, argv);
    QProtobufSerializer serializer;

    // sint32 -3 is the zigzag varint 5; the enum Celsius is 1. Field 1 is
    // tag 0x08, field 2 is tag 0x10.
    zephyr::min::Temperature temperature;
    temperature.setValue(-3);
    temperature.setUnits(zephyr::min::Temperature::Unit::Celsius);
    const QByteArray bytes = temperature.serialize(&serializer);
    report("temperature wire format", bytes == QByteArray::fromHex("08051001"),
           QString::fromLatin1(bytes.toHex()));

    zephyr::min::Temperature back;
    report("temperature read back",
           back.deserialize(&serializer, bytes) && back.value() == -3
               && back.units() == zephyr::min::Temperature::Unit::Celsius);

    // A nested message, a string, a double and a packed repeated field.
    zephyr::min::Reading reading;
    reading.setName(QStringLiteral("boiler"));
    reading.setLevel(0.5);
    reading.setTemperature(temperature);
    reading.setSamples({1, 150, 3});
    const QByteArray readingBytes = reading.serialize(&serializer);
    // name: tag 0x0a, length 6; level 0.5: tag 0x11 and the IEEE bits
    // 3fe0000000000000 in little endian; temperature: tag 0x1a, length 4;
    // samples, packed: tag 0x22, length 4, varints 1, 150 (0x96 0x01), 3.
    report("reading wire format",
           readingBytes
               == QByteArray::fromHex("0a06626f696c657211000000000000e03f1a04080510012204019601" "03"),
           QString::fromLatin1(readingBytes.toHex()));

    zephyr::min::Reading readingBack;
    const bool ok = readingBack.deserialize(&serializer, readingBytes);
    report("reading read back",
           ok && readingBack.name() == QLatin1String("boiler") && readingBack.level() == 0.5
               && readingBack.temperature().value() == -3
               && readingBack.samples().size() == 3 && int(readingBack.samples().at(0)) == 1
               && int(readingBack.samples().at(1)) == 150 && int(readingBack.samples().at(2)) == 3);

    // Bytes that cut a message in the middle are an error, not a message.
    zephyr::min::Reading broken;
    report("cut message is refused",
           !broken.deserialize(&serializer, readingBytes.left(readingBytes.size() - 2))
               && serializer.lastError() != QAbstractProtobufSerializer::Error::None);

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
