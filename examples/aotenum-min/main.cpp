#include <QtCore/qcoreapplication.h>
#include <QtQml/qqmlcomponent.h>
#include <QtQml/qqmlengine.h>
#include <cstdio>
#include "holder.h"

static bool all = true;

static void check(QObject *o, const char *method, int expected)
{
    int r = 0;
    QMetaObject::invokeMethod(o, method, Q_RETURN_ARG(int, r));
    std::printf("  %s: %d (expected %d) %s\n", method, r, expected, r == expected ? "ok" : "WRONG");
    all = all && r == expected;
}

static void checkBool(QObject *o, const char *method)
{
    bool r = false;
    QMetaObject::invokeMethod(o, method, Q_RETURN_ARG(bool, r));
    std::printf("  %s: %s\n", method, r ? "ok" : "WRONG");
    all = all && r;
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    std::printf("  sizeof(Holder::Small) = %u, sizeof(Holder::Big) = %u\n",
                unsigned(sizeof(Holder::Small)), unsigned(sizeof(Holder::Big)));
    QQmlEngine engine;
    QQmlComponent component(&engine, "AotEnum", "Reader");
    QObject *o = component.create();
    if (!o) {
        std::printf("  create failed: %s\nFAIL\n", qPrintable(component.errorString()));
        return 1;
    }
    check(o, "readBig", 1);
    check(o, "readSmall", -1);
    checkBool(o, "isBigOne");
    checkBool(o, "isSmallMinusOne");
    check(o, "readBigFinal", 1);
    check(o, "readSmallFinal", -1);
    check(o, "readSmallMethod", -1);
    check(o, "readBigMethod", 1);
    checkBool(o, "passSmall");
    std::printf("%s\n", all ? "PASS" : "FAIL");
    return all ? 0 : 1;
}
