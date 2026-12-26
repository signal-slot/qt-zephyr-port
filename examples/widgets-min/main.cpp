// SPDX-License-Identifier: BSD-3-Clause
// Four flat rectangles on a black widget, drawn with QPainter. The expected
// pixels are in tools/check-native-sim.sh:
//   (512,80)   lime
//   (200,300)  red
//   (820,220)  blue, with a smaller red rectangle drawn after it:
//   (900,300)  red
//   (512,540)  yellow
//   (30,30)    black background
#include <QtGui/QPainter>
#include <QtWidgets/QApplication>
#include <QtWidgets/QWidget>
#include <QtCore/QTimer>

class Canvas : public QWidget
{
public:
    Canvas()
    {
        // keeps frames coming: a small square moving in the bottom-right
        // corner, away from the sampled points. Why frames must keep coming:
        // see the comment in examples/quick-min/Main.qml.
        auto *timer = new QTimer(this);
        connect(timer, &QTimer::timeout, this, [this]() {
            m_x = m_x == 990 ? 1010 : 990;
            update(QRect(985, 565, 40, 30));
        });
        timer->start(500);
    }

protected:
    void paintEvent(QPaintEvent *) override
    {
        QPainter p(this);
        p.fillRect(rect(), Qt::black);
        p.fillRect(412, 30, 200, 100, QColor(0, 255, 0));
        p.fillRect(100, 200, 200, 200, Qt::red);
        p.fillRect(800, 200, 200, 200, Qt::blue);
        p.fillRect(850, 250, 100, 100, Qt::red);
        p.fillRect(412, 490, 200, 100, Qt::yellow);
        p.fillRect(m_x, 570, 12, 12, Qt::white);
    }

private:
    int m_x = 990;
};

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    Canvas w;
    w.resize(1024, 600);
    w.showFullScreen();
    return app.exec();
}
