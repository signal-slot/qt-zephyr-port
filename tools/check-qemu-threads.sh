#!/bin/bash
# check-qemu-threads.sh: QThread on Zephyr, without hardware.
#
# Builds examples/qthread-min and examples/concurrent-min (QtConcurrent, when
# the Stage 1 install has it) for QEMU with two Cortex-A53 cores
# (qemu_cortex_a53/qemu_cortex_a53/smp, CONFIG_QT_THREAD=y) and runs each RUNS
# times. A run passes when the test prints PASS. The test depends on the
# timing of the threads, and some faults showed up only in some runs (one in
# three, for a pool that was too small), so one run is not enough. Exits 0
# only when every run passes.
#
# Needs: a Stage 1 install made by build-qt-zephyr-rpi4.sh with
# WITH_THREADS=1 (QEMU's CPU is AArch64 like the Pi 4's), the toolchain it was
# built with (tools/toolchain-threads/), Zephyr's Python requirements on PATH
# and qemu-system-aarch64.
#
# Environment:
#   QT_SOURCE_DIR           the qt6-for-zephyr checkout Stage 1 was built from
#   QT_ZEPHYR_PREFIX        the Stage 1 install (WITH_THREADS=1)
#   QT_HOST_PATH            host Qt of the same version (moc, rcc, ...)
#   ZEPHYR_BASE             Zephyr sources
#   ZEPHYR_SDK_INSTALL_DIR  the toolchain with C11 threads
#   BUILD_DIR               build directory (default: a new temporary directory)
#   RUNS                    number of runs (default 10)
#   RUN_SECS                time one run may take (default 360; under TCG a
#                           run took up to 56 s on a 20-core host)

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout}"
: "${QT_ZEPHYR_PREFIX:?set QT_ZEPHYR_PREFIX to a WITH_THREADS=1 Stage 1 install}"
: "${QT_HOST_PATH:?set QT_HOST_PATH to the host Qt of the same version}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
: "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the toolchain with C11 threads}"
export QT_SOURCE_DIR QT_ZEPHYR_PREFIX QT_HOST_PATH ZEPHYR_BASE ZEPHYR_SDK_INSTALL_DIR
export ZEPHYR_TOOLCHAIN_VARIANT=zephyr
BUILD_DIR="${BUILD_DIR:-$(mktemp -d)}"
RUNS="${RUNS:-10}"
RUN_SECS="${RUN_SECS:-360}"
mkdir -p "$BUILD_DIR" || exit 2

for tool in cmake ninja qemu-system-aarch64; do
    command -v "$tool" > /dev/null || { echo "check-qemu-threads: '$tool' not found" >&2; exit 2; }
done

# The tests: examples/<name>, each built in its own directory and run RUNS
# times. concurrent-min needs the Stage 1 install to have QtConcurrent
# (build-qt-zephyr-rpi4.sh builds it with WITH_THREADS=1).
EXAMPLES="qthread-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Concurrent.a" ] && EXAMPLES="$EXAMPLES concurrent-min"
extra_args() {
    case "$1" in
    concurrent-min) echo "-DCONFIG_QT_CONCURRENT=y" ;;
    esac
}

overall=0
for name in $EXAMPLES; do
    bdir="$BUILD_DIR/$name"
    mkdir -p "$bdir" || exit 2
    echo "== $name"
    echo "check-qemu-threads: building in $bdir"
    # -DZEPHYR_MODULES, not ZEPHYR_EXTRA_MODULES: Zephyr reads the latter only
    # inside a west workspace.
    if ! { cmake -GNinja -S "$LAYER/qt-app" -B "$bdir" \
               -DBOARD=qemu_cortex_a53/qemu_cortex_a53/smp \
               -DZEPHYR_MODULES="$LAYER" -DQT_APP_DIR="$LAYER/examples/$name" \
               -DQT_HOST_PATH="$QT_HOST_PATH" -DCONFIG_QT_THREAD=y $(extra_args "$name") \
           && ninja -C "$bdir"; } > "$bdir/build.log" 2>&1; then
        grep -n "CMake Error\|FAILED\|error:\|undefined reference" "$bdir/build.log" | head -20 >&2
        echo "check-qemu-threads: $name: FAIL (build), log: $bdir/build.log"
        overall=1
        continue
    fi

    # QEMU does not exit when the application returns: each run ends when PASS
    # or FAIL is printed, Zephyr reports a fatal error, or after RUN_SECS.
    pass=0
    for i in $(seq 1 "$RUNS"); do
        log="$bdir/run-$i.log"
        : > "$log"
        timeout "$RUN_SECS" ninja -C "$bdir" run > "$log" 2>&1 &
        run_pid=$!
        while kill -0 $run_pid 2> /dev/null; do
            # The serial console ends its lines with CR LF.
            tr -d '\r' < "$log" | grep -aq '^PASS$\|^FAIL$\|ZEPHYR FATAL ERROR' && break
            sleep 1
        done
        pkill -P $run_pid 2> /dev/null; kill $run_pid 2> /dev/null; wait $run_pid 2> /dev/null
        pkill -f "qemu-system-aarch64.*$bdir/zephyr/zephyr.elf" 2> /dev/null
        if tr -d '\r' < "$log" | grep -aq '^PASS$'; then
            pass=$((pass + 1))
            t="$(grep -ao 'finished after [0-9]* ms' "$log")"
            echo "  run $i: PASS${t:+ ($t)}"
        else
            echo "  run $i: FAIL, log: $log"
            grep -a 'FAIL\|TIMEOUT\|failure\|FATAL\|ASSERT\|: no$' "$log" | head -5 | sed 's/^/    /'
        fi
    done
    if [ $pass -eq "$RUNS" ]; then echo "check-qemu-threads: $name: PASS ($pass of $RUNS runs)"
    else echo "check-qemu-threads: $name: FAIL ($pass of $RUNS runs passed)"; overall=1; fi
done
exit $overall
