// QtSql with the SQLite driver, on an in-memory database. Each check
// prints one line ending in "yes" or "no", then PASS when all said yes.

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QSqlDatabase>
#include <QSqlDriver>
#include <QSqlError>
#include <QSqlQuery>
#include <QSqlRecord>
#include <QSqlTableModel>
#include <QVariant>
#include <cstdio>

static bool s_allPassed = true;

static void report(const char *what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

static QString lastError(const QSqlQuery &query)
{
    return query.lastError().text();
}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);

    report("driver QSQLITE is available", QSqlDatabase::drivers().contains("QSQLITE"),
           QSqlDatabase::drivers().join(','));

    QSqlDatabase db = QSqlDatabase::addDatabase("QSQLITE");
    db.setDatabaseName(":memory:");
    const bool opened = db.open();
    report("open :memory:", opened, db.lastError().text());
    if (!opened) {
        std::printf("FAIL\n");
        return 1;
    }

    QSqlQuery query(db);
    report("create table",
           query.exec("CREATE TABLE item (id INTEGER PRIMARY KEY, name TEXT NOT NULL, "
                      "price REAL, photo BLOB)"),
           lastError(query));

    // Bound values: text with quotes and a non-ASCII letter, a real, a blob
    // with a zero byte, and a null.
    const QByteArray blob("a\0b\xff", 4);
    query.prepare("INSERT INTO item (name, price, photo) VALUES (?, ?, ?)");
    query.addBindValue(QString::fromUtf8("o'brien \xc3\xa9"));
    query.addBindValue(2.5);
    query.addBindValue(blob);
    bool inserted = query.exec();
    query.addBindValue("plain");
    query.addBindValue(QVariant(QMetaType::fromType<double>()));
    query.addBindValue(QVariant(QMetaType::fromType<QByteArray>()));
    inserted = query.exec() && inserted;
    report("insert with bound values", inserted, lastError(query));

    query.exec("SELECT id, name, price, photo FROM item ORDER BY id");
    bool first = query.next();
    report("read back text, real and blob", first
               && query.value(1).toString() == QString::fromUtf8("o'brien \xc3\xa9")
               && query.value(2).toDouble() == 2.5 && query.value(3).toByteArray() == blob,
           lastError(query));
    bool second = query.next();
    report("null stays null", second && query.value(2).isNull() && query.value(3).isNull());
    report("no third row", !query.next());

    // Transactions.
    report("transaction support", db.driver()->hasFeature(QSqlDriver::Transactions));
    db.transaction();
    query.exec("INSERT INTO item (name) VALUES ('gone')");
    db.rollback();
    query.exec("SELECT COUNT(*) FROM item");
    query.next();
    const int afterRollback = query.value(0).toInt();
    db.transaction();
    query.exec("INSERT INTO item (name) VALUES ('kept')");
    const bool committed = db.commit();
    query.exec("SELECT COUNT(*) FROM item");
    query.next();
    report("rollback and commit", afterRollback == 2 && committed && query.value(0).toInt() == 3,
           QStringLiteral("%1 then %2").arg(afterRollback).arg(query.value(0).toInt()));

    // Errors say what went wrong.
    QSqlQuery bad(db);
    const bool badOk = bad.exec("SELEC nothing");
    report("syntax error", !badOk && bad.lastError().isValid(), lastError(bad));
    QSqlQuery notNull(db);
    const bool nnOk = notNull.exec("INSERT INTO item (name) VALUES (NULL)");
    report("constraint error", !nnOk && notNull.lastError().isValid(), lastError(notNull));

    // SQL functions and a larger table.
    db.transaction();
    QSqlQuery many(db);
    many.prepare("INSERT INTO item (name, price) VALUES (?, ?)");
    for (int i = 0; i < 2000; ++i) {
        many.addBindValue(QStringLiteral("n%1").arg(i));
        many.addBindValue(i * 0.5);
        many.exec();
    }
    db.commit();
    query.exec("SELECT COUNT(*), SUM(price), MAX(name), upper('abc') FROM item WHERE name LIKE 'n%'");
    query.next();
    report("2000 rows and aggregates", query.value(0).toInt() == 2000
               && query.value(1).toDouble() == 999500.0 && query.value(2).toString() == "n999"
               && query.value(3).toString() == "ABC",
           QStringLiteral("%1 %2 %3").arg(query.value(0).toInt()).arg(query.value(1).toDouble())
               .arg(query.value(2).toString()));

    // SQLite built in: JSON and full text search of the driver's SQLite.
    query.exec("SELECT json_extract('{\"a\":[1,2,{\"b\":7}]}', '$.a[2].b')");
    query.next();
    report("json_extract", query.value(0).toInt() == 7, lastError(query));

    // The model view classes of QtSql need no GUI.
    QSqlTableModel model(nullptr, db);
    model.setTable("item");
    model.setFilter("name LIKE 'n1%'");
    model.setSort(0, Qt::AscendingOrder);
    const bool selected = model.select();
    while (model.canFetchMore())
        model.fetchMore();
    report("QSqlTableModel select", selected && model.rowCount() == 1111
               && model.record(0).value("name").toString() == "n1",
           QStringLiteral("%1 rows").arg(model.rowCount()));
    model.setFilter("name = 'n7'");
    model.select();
    model.setEditStrategy(QSqlTableModel::OnManualSubmit);
    model.setData(model.index(0, 2), 123.0);
    const bool submitted = model.submitAll();
    query.exec("SELECT price FROM item WHERE name = 'n7'");
    query.next();
    report("QSqlTableModel edit", submitted && query.value(0).toDouble() == 123.0,
           model.lastError().text());

    query.finish();
    db.close();
    report("close", !db.isOpen());

#ifdef CONFIG_BOARD_NATIVE_SIM
    // A database file. On native_sim the simulator is a Linux process, so
    // SQLite writes a file of the host; that checks SQLite's file code, not
    // a Zephyr file system. A board needs a mounted one.
    {
        const QString path = QDir::tempPath() + QStringLiteral("/sql-min.db");
        QFile::remove(path);
        {
            QSqlDatabase file = QSqlDatabase::addDatabase("QSQLITE", "file");
            file.setDatabaseName(path);
            bool ok = file.open();
            QSqlQuery q(file);
            ok = ok && q.exec("CREATE TABLE t (v TEXT)");
            file.transaction();
            for (int i = 0; ok && i < 100; ++i)
                ok = q.exec(QStringLiteral("INSERT INTO t VALUES ('row %1')").arg(i));
            ok = ok && file.commit();
            report("file database: write", ok, file.lastError().text());
            q.finish();
            file.close();
        }
        QSqlDatabase::removeDatabase("file");
        {
            QSqlDatabase file = QSqlDatabase::addDatabase("QSQLITE", "file");
            file.setDatabaseName(path);
            const bool ok = file.open();
            QSqlQuery q(file);
            q.exec("SELECT COUNT(*), MAX(v) FROM t");
            const bool next = q.next();
            report("file database: open again", ok && next && q.value(0).toInt() == 100
                       && q.value(1).toString() == "row 99",
                   file.lastError().text());
            q.finish();
            file.close();
        }
        QSqlDatabase::removeDatabase("file");
        report("file database: remove", QFile::remove(path));
    }
#endif

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
