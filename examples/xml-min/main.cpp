// QtXml: QDomDocument and the QXmlStream classes of Qt Core. Each check
// prints one line ending in "yes" or "no", then PASS when all said yes.

#include <QCoreApplication>
#include <QDomDocument>
#include <QDomElement>
#include <QDomNodeList>
#include <QXmlStreamReader>
#include <QXmlStreamWriter>
#include <cstdio>

static bool s_allPassed = true;

static void report(const char *what, bool ok, const QString &detail = QString())
{
    std::printf("%s: %s%s%s\n", what, ok ? "yes" : "no", detail.isEmpty() ? "" : " ",
                qPrintable(detail));
    std::fflush(stdout);
    s_allPassed = s_allPassed && ok;
}

static const char Layout[] =
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
    "<screen name=\"main\" width=\"1024\">\n"
    "  <!-- two buttons and a label -->\n"
    "  <button id=\"ok\" x=\"10\">OK &amp; go</button>\n"
    "  <button id=\"cancel\" x=\"90\">Cancel</button>\n"
    "  <label id=\"title\"><![CDATA[a < b]]></label>\n"
    "  <group><button id=\"deep\" x=\"1\">\xe6\x97\xa5\xe6\x9c\xac</button></group>\n"
    "</screen>\n";

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);

    QDomDocument doc;
    const QDomDocument::ParseResult parsed = doc.setContent(QByteArray(Layout));
    report("dom parse", bool(parsed), parsed ? QString() : parsed.errorMessage);

    QDomElement root = doc.documentElement();
    report("dom root", root.tagName() == QLatin1String("screen")
                           && root.attribute("name") == QLatin1String("main")
                           && root.attribute("width").toInt() == 1024);

    const QDomNodeList buttons = root.elementsByTagName("button");
    report("dom elementsByTagName (descendants)", buttons.size() == 3,
           QString::number(buttons.size()));
    report("dom text and entities", buttons.at(0).toElement().text() == QLatin1String("OK & go"),
           buttons.at(0).toElement().text());
    report("dom cdata", root.firstChildElement("label").text() == QLatin1String("a < b"));
    report("dom utf-8", buttons.at(2).toElement().text() == QString::fromUtf8("\xe6\x97\xa5\xe6\x9c\xac"));

    // Edit: change an attribute, add an element, remove one, then write.
    QDomElement cancel = buttons.at(1).toElement();
    cancel.setAttribute("x", 95);
    QDomElement added = doc.createElement("slider");
    added.setAttribute("id", "volume");
    added.appendChild(doc.createTextNode("5 < 6"));
    root.appendChild(added);
    root.removeChild(root.firstChildElement("label"));

    const QString written = doc.toString(-1);
    report("dom write", written.contains("<slider id=\"volume\">5 &lt; 6</slider>")
                            && written.contains("x=\"95\"") && !written.contains("<label"),
           written.left(60));

    // What was written reads back the same.
    QDomDocument again;
    const QDomDocument::ParseResult second = again.setContent(written);
    report("dom round trip", bool(second)
               && again.documentElement().elementsByTagName("button").size() == 3
               && again.documentElement().lastChildElement("slider").text() == QLatin1String("5 < 6"));

    // An error has a message and a place.
    QDomDocument broken;
    const QDomDocument::ParseResult bad = broken.setContent(QByteArray("<a><b></a>"));
    report("dom error", !bad && bad.errorLine == 1 && !bad.errorMessage.isEmpty(),
           QStringLiteral("line %1: %2").arg(bad.errorLine).arg(bad.errorMessage));

    // Qt Core's stream reader reads the same text.
    QXmlStreamReader reader{QByteArray(Layout)};
    int starts = 0;
    QStringList ids;
    while (!reader.atEnd()) {
        if (reader.readNext() == QXmlStreamReader::StartElement) {
            ++starts;
            if (reader.name() == QLatin1String("button"))
                ids << reader.attributes().value("id").toString();
        }
    }
    report("stream read", !reader.hasError() && starts == 6 && ids == QStringList({"ok", "cancel", "deep"}),
           reader.hasError() ? reader.errorString() : ids.join(','));

    QString out;
    QXmlStreamWriter writer(&out);
    writer.writeStartDocument();
    writer.writeStartElement("a");
    writer.writeAttribute("k", "v\"w");
    writer.writeCharacters("x<y");
    writer.writeEndElement();
    writer.writeEndDocument();
    report("stream write", !writer.hasError() && out.contains("<a k=\"v&quot;w\">x&lt;y</a>"), out);

    std::printf("%s\n", s_allPassed ? "PASS" : "FAIL");
    std::fflush(stdout);
    return s_allPassed ? 0 : 1;
}
