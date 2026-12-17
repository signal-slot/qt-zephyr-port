#!/bin/bash
# west-build-am62p.sh -- build a Qt application into a Zephyr firmware for the
# Toradex Verdin AM62P (Cortex-A53) with OpenGL ES 2.0 through YakoGL.
#
# Usage:
#   QT_APP_DIR=/path/to/qt-app [BUILD_DIR=build/qt] tools/west-build-am62p.sh [extra west/cmake args]
#
# Environment (all default to the lab layout; override as needed):
#   ZEPHYR_BASE        the Zephyr tree yakogl's west.yml pins (af17c0c8,
#                      4.4.99): a workspace made with
#                      `west init -m <yakogl> && west update`
#   YAKOGL_DIR         yakogl: the GL library at its root, and in driver/ the
#                      board, the SoC, the DSS/DSI/SN65DSI83 drivers and the
#                      GPU driver. Both are Zephyr modules. Until 2026-09-22 the
#                      board and drivers were in slint-safe-ui-zephyr and
#                      powervr-bxs-am62p.
#   QT_ZEPHYR_PREFIX   the build-qt-zephyr-am62p.sh install
#   QT_HOST_PATH       host Qt (moc, rcc, qmlimportscanner; the one Stage 1 used)
#   QT_SOURCE_DIR      the qt6-for-zephyr checkout QT_ZEPHYR_PREFIX was built from (the
#                      module compiles qtbase's deferred event dispatcher from it)
#   QT_APP_DIR         the (unmodified) Qt application directory
#   BUILD_DIR          west build directory (default build/qt-am62p)
#
# Then boot it from Torizon:
#   BOARD_HOST=torizon@<board> $YAKOGL_DIR/driver/tools/kexec-zephyr/kexec_run.sh $BUILD_DIR/zephyr/zephyr.bin
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QT_MODULE="$(cd "$HERE/.." && pwd)"

YAKOGL_DIR="${YAKOGL_DIR:-$HOME/com/github/signal-slot/yakogl}"
ZEPHYR_BASE="${ZEPHYR_BASE:?set ZEPHYR_BASE to the pinned Zephyr tree}"
export QT_ZEPHYR_PREFIX="${QT_ZEPHYR_PREFIX:-$HOME/qt-zephyr-am62p}"
QT_HOST_PATH="${QT_HOST_PATH:-$HOME/qt-x11-sim}"
QT_APP_DIR="${QT_APP_DIR:?set QT_APP_DIR to the Qt application directory}"
QT_SOURCE_DIR="${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout QT_ZEPHYR_PREFIX was built from}"
BUILD_DIR="${BUILD_DIR:-build/qt-am62p}"
export ZEPHYR_BASE ZEPHYR_TOOLCHAIN_VARIANT="${ZEPHYR_TOOLCHAIN_VARIANT:-zephyr}"

for d in "$YAKOGL_DIR/driver/boards/toradex/verdin_am62p" "$YAKOGL_DIR/include/EGL" "$ZEPHYR_BASE/include/zephyr" \
         "$QT_ZEPHYR_PREFIX/lib/cmake/Qt6" "$QT_ZEPHYR_PREFIX/yakogl-sdk" "$QT_APP_DIR/CMakeLists.txt"; do
    [ -e "$d" ] || { echo "west-build-am62p: missing $d" >&2; exit 1; }
done

# The module list is passed whole (ZEPHYR_MODULES), as yakogl's own samples
# do it: tools/cts/zephyr-modules.sh of yakogl prints the workspace's
# projects, then yakogl's driver/ and root. It leaves out a project that is
# a checkout of the old SafeUI platform, which carries a verdin_am62p board
# of its own: with it as a module, Zephyr stops with "Board(s):
# {'verdin_am62p'}, defined multiple times" (a workspace made from the
# SafeUI manifest, as yakogl's gate machines have).
WS="$(cd "$ZEPHYR_BASE/.." && pwd -P)"
MODULES="$(bash "$YAKOGL_DIR/tools/cts/zephyr-modules.sh" "$WS")" \
    || { echo "west-build-am62p: $YAKOGL_DIR/tools/cts/zephyr-modules.sh failed on the workspace $WS" >&2; exit 1; }
MODULES="$MODULES;$QT_MODULE"

# QT_TOUCH=1: the DSI display's ILI2132A touch controller (opt-in while its
# shared reset line with the panel bridge is being validated).
TOUCH_ARGS=()
if [ "${QT_TOUCH:-0}" = "1" ]; then
    TOUCH_ARGS=(-DEXTRA_DTC_OVERLAY_FILE="$QT_MODULE/qt-app/boards/verdin_am62p_am62p54_a53_touch.overlay"
                -DEXTRA_CONF_FILE="$QT_MODULE/qt-app/boards/verdin_am62p_am62p54_a53_touch.conf")
fi

set -x
west build -p auto -b verdin_am62p/am62p54/a53 -d "$BUILD_DIR" "$QT_MODULE/qt-app" -- \
    -DZEPHYR_MODULES="$MODULES" \
    -DQT_APP_DIR="$QT_APP_DIR" \
    -DQT_SOURCE_DIR="$QT_SOURCE_DIR" \
    -DQT_HOST_PATH="$QT_HOST_PATH" \
    "${TOUCH_ARGS[@]}" \
    "$@"
