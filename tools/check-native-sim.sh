#!/bin/bash
# check-native-sim.sh: the first check of a change, without hardware.
#
# Builds examples/quick-min (Qt Quick) and examples/widgets-min (Qt Widgets)
# for Zephyr's native_sim (Stage 2), runs each under a virtual X display,
# takes a screenshot and compares the colour of six points with the table in
# examples/<name>/pixels.txt. Prints one line per point and PASS or FAIL per
# example; exits 0 only when every point of every example matches.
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

# Each example is built, run and compared on its own. Its expected pixels are
# in examples/<name>/pixels.txt, one "x,y colour description" per line.
# EXTRA_CMAKE_ARGS: what the example needs beyond the defaults of qt-app/.
EXAMPLES="quick-min widgets-min"
extra_args() {
    case "$1" in
    widgets-min) echo "-DCONFIG_QT_WIDGETS=y" ;;
    esac
}

# The screen has the size of the simulated display (the board overlay:
# 1024x600), so the SDL window covers it and a screenshot coordinate is a
# scene coordinate.
Xvfb ":$XDISPLAY" -screen 0 1024x600x24 > /dev/null 2>&1 &
xvfb_pid=$!
trap 'kill $xvfb_pid 2> /dev/null' EXIT
sleep 1
kill -0 $xvfb_pid 2> /dev/null || { echo "check-native-sim: Xvfb did not start on :$XDISPLAY" >&2; exit 2; }

check_example() { # name
    local name="$1" dir bdir shot fail=0 got x_y want what
    dir="$LAYER/examples/$name"
    bdir="$BUILD_DIR/$name"
    mkdir -p "$bdir" || return 1
    shot="$bdir/$name.png"
    echo "== $name"

    # -DZEPHYR_MODULES, not ZEPHYR_EXTRA_MODULES: Zephyr reads the latter only
    # inside a west workspace, and native_sim needs no other module.
    echo "check-native-sim: building in $bdir"
    if ! { cmake -GNinja -S "$LAYER/qt-app" -B "$bdir" -DBOARD=native_sim/native/64 \
               -DZEPHYR_MODULES="$LAYER" -DQT_APP_DIR="$dir" \
               -DQT_HOST_PATH="$QT_HOST_PATH" $(extra_args "$name") \
           && ninja -C "$bdir"; } > "$bdir/build.log" 2>&1; then
        grep -n "CMake Error\|FAILED\|error:\|undefined reference" "$bdir/build.log" | head -20 >&2
        echo "check-native-sim: $name: FAIL (build), log: $bdir/build.log"
        return 1
    fi

    # -stop_at: the simulator ends by itself. Killing it instead makes Zephyr
    # print "programming error: nsif_cpu0_irq_raised_from_sw ...".
    DISPLAY=":$XDISPLAY" "$bdir/zephyr/zephyr.exe" -stop_at=12 > "$bdir/run.log" 2>&1 &
    local exe_pid=$!
    sleep 8
    DISPLAY=":$XDISPLAY" import -window root "$shot" 2>> "$bdir/run.log"
    wait $exe_pid
    local run_rc=$?

    while read -r x_y want what; do
        case "$x_y" in ""|"#"*) continue ;; esac
        got="$(convert "$shot" -format "%[pixel:p{$x_y}]" info: 2> /dev/null)"
        if [ "$got" = "$want" ]; then echo "  ok   $what at $x_y: $got"
        else echo "  FAIL $what at $x_y: $got, expected $want"; fail=1; fi
    done < "$dir/pixels.txt"

    [ $run_rc -eq 0 ] || { echo "  FAIL zephyr.exe exited with $run_rc"; fail=1; }
    if grep -q "programming error\|FATAL\|ASSERT" "$bdir/run.log"; then
        echo "  FAIL the run log has an error:"; grep "programming error\|FATAL\|ASSERT" "$bdir/run.log" | head -5; fail=1
    fi
    if [ $fail -eq 0 ]; then echo "check-native-sim: $name: PASS (screenshot: $shot)"
    else echo "check-native-sim: $name: FAIL (screenshot: $shot, log: $bdir/run.log)"; fi
    return $fail
}

status=0
for name in $EXAMPLES; do check_example "$name" || status=1; done
if [ $status -eq 0 ]; then echo "check-native-sim: PASS"; else echo "check-native-sim: FAIL"; fi
exit $status
