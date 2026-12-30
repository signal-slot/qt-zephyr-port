#pragma once
#include <QtCore/qobject.h>
#include <QtQml/qqmlregistration.h>

// Two enums whose size moc does not know, read from AOT-compiled QML.
class Holder : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(Big big READ big CONSTANT)
    Q_PROPERTY(Small small READ small CONSTANT)
    // FINAL: QML cannot shadow them, so AOT reads them directly.
    Q_PROPERTY(Big bigFinal READ big CONSTANT FINAL)
    Q_PROPERTY(Small smallFinal READ small CONSTANT FINAL)
public:
    // A value beyond 32 bits: 8 bytes on every platform.
    enum Big { BigOne = 1, BigHigh = 0x100000000LL };
    Q_ENUM(Big)
    // A plain small enum: 1 byte with short enums (32-bit ARM EABI, the
    // RT1170), 4 bytes elsewhere.
    enum Small { SmallOne = 1, SmallMinusOne = -1 };
    Q_ENUM(Small)

    Big big() const { return BigOne; }
    Small small() const { return SmallMinusOne; }
    Q_INVOKABLE Holder::Small smallMethod() const { return SmallMinusOne; }
    Q_INVOKABLE Holder::Big bigMethod() const { return BigOne; }
    Q_INVOKABLE bool takeSmall(Holder::Small s) const { return s == SmallMinusOne; }
};
