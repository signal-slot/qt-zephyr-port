import QtQml
import AotEnum

QtObject {
    readonly property Holder holder: Holder {}

    // Typed functions, so that qmlcachegen compiles them to C++.
    function readBig(): int { return holder.big }
    function readSmall(): int { return holder.small }
    function isBigOne(): bool { return holder.big === Holder.BigOne }
    function isSmallMinusOne(): bool { return holder.small === Holder.SmallMinusOne }
    function readBigFinal(): int { return holder.bigFinal }
    function readSmallFinal(): int { return holder.smallFinal }
    function readSmallMethod(): int { return holder.smallMethod() }
    function readBigMethod(): int { return holder.bigMethod() }
    function passSmall(): bool { return holder.takeSmall(holder.smallFinal) }
}
