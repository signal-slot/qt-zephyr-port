#!/bin/bash
# west-build-imx8mp.sh -- build a Qt application into a Zephyr firmware for an
# NXP i.MX 8M Plus board (Cortex-A53, GC7000UL) through YakoGL.
#
# Usage:
#   QT_APP_DIR=/path/to/qt-app [BOARD=...] [BUILD_DIR=...] tools/west-build-imx8mp.sh [extra west/cmake args]
#
# BOARD is one of
#   armadillo_x2/mimx8ml8/a53    Atmark Techno Armadillo-X2, HDMI, OpenGL ES
#                                (the default)
#   verdin_imx8mp/mimx8ml8/a53   Toradex Verdin iMX8M Plus on a Mallow, the
#                                DSI panel, QPainter only
#
# Environment:
#   ZEPHYR_BASE        the Zephyr tree yakogl's west.yml pins: a workspace
#                      made with `west init -m <yakogl> && west update`
#   YAKOGL_DIR         yakogl: the GL library at its root, and in driver/ the
#                      boards, the display drivers and the GPU driver. Both
#                      are Zephyr modules. Qt Quick 3D ran on the Armadillo-X2
#                      with yakogl 6b887c97 (2026-12-21); a tree of
#                      2026-12-17 (4157ca67) refuses its principled-material
#                      fragment shader with Alloc(OutOfRegisters(64)).
#   QT_ZEPHYR_PREFIX   an AArch64 Stage 1 install built with YakoGL
#                      (build-qt-zephyr-am62p.sh; it names no board)
#   QT_HOST_PATH       host Qt (moc, rcc, qmlimportscanner; the one Stage 1 used)
#   QT_SOURCE_DIR      the qt6-for-zephyr checkout QT_ZEPHYR_PREFIX was built from (the
#                      module compiles qtbase's deferred event dispatcher from it)
#   QT_APP_DIR         the (unmodified) Qt application directory
#   BUILD_DIR          west build directory (default build/qt-<board name>)
#
# Then run it with yakogl's runner, for the Armadillo-X2:
#   BOARD_HOST=root@<board> X2_TOOLS=<dir> $YAKOGL_DIR/tools/board.sh x2 run $BUILD_DIR/zephyr/zephyr.bin <logdir>
# X2_TOOLS holds kexec_zephyr and snvs_lpgpr, built for aarch64 Linux from
# $YAKOGL_DIR/driver/tools/kexec-zephyr (its README, "The Armadillo-X2").
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QT_MODULE="$(cd "$HERE/.." && pwd)"

BOARD="${BOARD:-armadillo_x2/mimx8ml8/a53}"
case "$BOARD" in
armadillo_x2/mimx8ml8/a53) BOARD_DIR=atmark/armadillo_x2 ;;
verdin_imx8mp/mimx8ml8/a53) BOARD_DIR=toradex/verdin_imx8mp ;;
*) echo "west-build-imx8mp: BOARD=$BOARD is not an i.MX 8M Plus board this module knows" >&2; exit 2 ;;
esac

YAKOGL_DIR="${YAKOGL_DIR:?set YAKOGL_DIR to the yakogl checkout}"
ZEPHYR_BASE="${ZEPHYR_BASE:?set ZEPHYR_BASE to the pinned Zephyr tree}"
export QT_ZEPHYR_PREFIX="${QT_ZEPHYR_PREFIX:?set QT_ZEPHYR_PREFIX to the Stage 1 install}"
QT_HOST_PATH="${QT_HOST_PATH:?set QT_HOST_PATH to the host Qt Stage 1 used}"
QT_APP_DIR="${QT_APP_DIR:?set QT_APP_DIR to the Qt application directory}"
QT_SOURCE_DIR="${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout QT_ZEPHYR_PREFIX was built from}"
BUILD_DIR="${BUILD_DIR:-build/qt-${BOARD%%/*}}"
export ZEPHYR_BASE ZEPHYR_TOOLCHAIN_VARIANT="${ZEPHYR_TOOLCHAIN_VARIANT:-zephyr}"

for d in "$YAKOGL_DIR/driver/boards/$BOARD_DIR" "$YAKOGL_DIR/include/EGL" "$ZEPHYR_BASE/include/zephyr" \
         "$QT_ZEPHYR_PREFIX/lib/cmake/Qt6" "$QT_ZEPHYR_PREFIX/yakogl-sdk" "$QT_APP_DIR/CMakeLists.txt"; do
    [ -e "$d" ] || { echo "west-build-imx8mp: missing $d" >&2; exit 1; }
done

# The module list is passed whole, as tools/west-build-am62p.sh does and for
# the same reason: yakogl's tools/cts/zephyr-modules.sh prints the
# workspace's projects, then yakogl's driver/ and root, and leaves out a
# checkout of the old SafeUI platform, whose boards would be defined twice.
WS="$(cd "$ZEPHYR_BASE/.." && pwd -P)"
MODULES="$(bash "$YAKOGL_DIR/tools/cts/zephyr-modules.sh" "$WS")" \
    || { echo "west-build-imx8mp: $YAKOGL_DIR/tools/cts/zephyr-modules.sh failed on the workspace $WS" >&2; exit 1; }
MODULES="$MODULES;$QT_MODULE"

set -x
west build -p auto -b "$BOARD" -d "$BUILD_DIR" "$QT_MODULE/qt-app" -- \
    -DZEPHYR_MODULES="$MODULES" \
    -DQT_APP_DIR="$QT_APP_DIR" \
    -DQT_SOURCE_DIR="$QT_SOURCE_DIR" \
    -DQT_HOST_PATH="$QT_HOST_PATH" \
    "$@"
