#!/bin/bash
# check-native-sim.sh: the first check of a change, without hardware.
#
# Builds examples/quick-min for Zephyr's native_sim (Stage 2), runs it under a
# virtual X display, takes a screenshot and compares the colour of six points
# with what Main.qml draws. Prints one line per point and exits 0 only when
# all of them match.
#
# Needs: a Stage 1 install made by build-qt-zephyr-native-sim.sh, Zephyr's
# Python requirements on PATH (the environment `west build` runs in), SDL2
# development files, Xvfb and ImageMagick (`import`, `convert`).
#
# Environment:
#   QT_SOURCE_DIR     the qt6-for-zephyr checkout Stage 1 was built from
#   QT_ZEPHYR_PREFIX  the Stage 1 install (native_sim)
#   QT_HOST_PATH      host Qt of the same version (moc, rcc, ...)
#   ZEPHYR_BASE       Zephyr sources
#   BUILD_DIR         build directory (default: a new temporary directory)
#   XDISPLAY          X display number for Xvfb (default 77)
#
# The X server is a private Xvfb: nothing is shown on the user's screen.

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout}"
: "${QT_ZEPHYR_PREFIX:?set QT_ZEPHYR_PREFIX to the native_sim Stage 1 install}"
: "${QT_HOST_PATH:?set QT_HOST_PATH to the host Qt of the same version}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
export QT_SOURCE_DIR QT_ZEPHYR_PREFIX QT_HOST_PATH ZEPHYR_BASE
export ZEPHYR_TOOLCHAIN_VARIANT=host
BUILD_DIR="${BUILD_DIR:-$(mktemp -d)}"
mkdir -p "$BUILD_DIR" || exit 2
XDISPLAY="${XDISPLAY:-77}"

for tool in Xvfb import convert cmake ninja; do
    command -v "$tool" > /dev/null || { echo "check-native-sim: '$tool' not found" >&2; exit 2; }
done

# -DZEPHYR_MODULES, not ZEPHYR_EXTRA_MODULES: Zephyr reads the latter only
# inside a west workspace, and native_sim needs no other module.
echo "check-native-sim: building in $BUILD_DIR"
if ! { cmake -GNinja -S "$LAYER/qt-app" -B "$BUILD_DIR" -DBOARD=native_sim/native/64 \
           -DZEPHYR_MODULES="$LAYER" -DQT_APP_DIR="$LAYER/examples/quick-min" \
           -DQT_HOST_PATH="$QT_HOST_PATH" \
       && ninja -C "$BUILD_DIR"; } > "$BUILD_DIR/build.log" 2>&1; then
    grep -n "CMake Error\|FAILED\|error:\|undefined reference" "$BUILD_DIR/build.log" | head -20 >&2
    echo "check-native-sim: FAIL (build), log: $BUILD_DIR/build.log"
    exit 1
fi

# The screen has the size of the simulated display (the board overlay:
# 1024x600), so the SDL window covers it and a screenshot coordinate is a
# scene coordinate.
Xvfb ":$XDISPLAY" -screen 0 1024x600x24 > /dev/null 2>&1 &
xvfb_pid=$!
trap 'kill $xvfb_pid 2> /dev/null' EXIT
sleep 1
kill -0 $xvfb_pid 2> /dev/null || { echo "check-native-sim: Xvfb did not start on :$XDISPLAY" >&2; exit 2; }

# -stop_at: the simulator ends by itself. Killing it instead makes Zephyr
# print "programming error: nsif_cpu0_irq_raised_from_sw ...".
shot="$BUILD_DIR/quick-min.png"
DISPLAY=":$XDISPLAY" "$BUILD_DIR/zephyr/zephyr.exe" -stop_at=12 > "$BUILD_DIR/run.log" 2>&1 &
exe_pid=$!
sleep 8
DISPLAY=":$XDISPLAY" import -window root "$shot" 2>> "$BUILD_DIR/run.log"
wait $exe_pid
run_rc=$?

fail=0
check() { # x,y expected name
    local got
    got="$(convert "$shot" -format "%[pixel:p{$1}]" info: 2> /dev/null)"
    if [ "$got" = "$2" ]; then echo "  ok   $3 at $1: $got"
    else echo "  FAIL $3 at $1: $got, expected $2"; fail=1; fi
}
# examples/quick-min/Main.qml
check 512,80  "srgb(0,255,0)"   "lime rectangle"
check 200,300 "srgb(255,0,0)"   "red rectangle"
check 820,220 "srgb(0,0,255)"   "blue rectangle"
check 900,300 "srgb(255,0,0)"   "red rectangle in front of the blue one"
check 512,540 "srgb(255,255,0)" "yellow rectangle"
check 30,30   "srgb(0,0,0)"     "background"

[ $run_rc -eq 0 ] || { echo "  FAIL zephyr.exe exited with $run_rc"; fail=1; }
if grep -q "programming error\|FATAL\|ASSERT" "$BUILD_DIR/run.log"; then
    echo "  FAIL the run log has an error:"; grep "programming error\|FATAL\|ASSERT" "$BUILD_DIR/run.log" | head -5; fail=1
fi

if [ $fail -eq 0 ]; then echo "check-native-sim: PASS (screenshot: $shot)"
else echo "check-native-sim: FAIL (screenshot: $shot, log: $BUILD_DIR/run.log)"; fi
exit $fail
