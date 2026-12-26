#!/bin/bash
# check-qemu-network.sh: QtNetwork on Zephyr, without hardware.
#
# Builds examples/network-min for QEMU with two Cortex-A53 cores
# (qemu_cortex_a53/qemu_cortex_a53/smp, with check-qemu-network.conf: QtNetwork,
# threads, Zephyr's loopback interface) and runs it RUNS times. A run passes
# when the test prints PASS. Exits 0 only when every run passes.
#
# Needs: a Stage 1 install made by build-qt-zephyr-rpi4.sh with
# WITH_THREADS=1 WITH_NETWORK=1 (QEMU's CPU is AArch64 like the Pi 4's), the
# toolchain it was built with (tools/toolchain-threads/), Zephyr's Python
# requirements on PATH and qemu-system-aarch64.
#
# Environment:
#   QT_SOURCE_DIR           the qt6-for-zephyr checkout Stage 1 was built from
#   QT_ZEPHYR_PREFIX        the Stage 1 install (WITH_THREADS=1 WITH_NETWORK=1)
#   QT_HOST_PATH            host Qt of the same version (moc, rcc, ...)
#   ZEPHYR_BASE             Zephyr sources
#   ZEPHYR_SDK_INSTALL_DIR  the toolchain with C11 threads
#   BUILD_DIR               build directory (default: a new temporary directory)
#   RUNS                    number of runs (default 3)
#   RUN_SECS                time one run may take (default 240; a run that
#                           passes takes 1 to 3 s under TCG, one whose checks
#                           all time out about 100 s)

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout}"
: "${QT_ZEPHYR_PREFIX:?set QT_ZEPHYR_PREFIX to a WITH_THREADS=1 WITH_NETWORK=1 Stage 1 install}"
: "${QT_HOST_PATH:?set QT_HOST_PATH to the host Qt of the same version}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
: "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the toolchain with C11 threads}"
export QT_SOURCE_DIR QT_ZEPHYR_PREFIX QT_HOST_PATH ZEPHYR_BASE ZEPHYR_SDK_INSTALL_DIR
export ZEPHYR_TOOLCHAIN_VARIANT=zephyr
BUILD_DIR="${BUILD_DIR:-$(mktemp -d)}"
RUNS="${RUNS:-3}"
RUN_SECS="${RUN_SECS:-240}"
mkdir -p "$BUILD_DIR" || exit 2

for tool in cmake ninja qemu-system-aarch64; do
    command -v "$tool" > /dev/null || { echo "check-qemu-network: '$tool' not found" >&2; exit 2; }
done

echo "check-qemu-network: building in $BUILD_DIR"
# -DZEPHYR_MODULES, not ZEPHYR_EXTRA_MODULES: Zephyr reads the latter only
# inside a west workspace.
if ! { cmake -GNinja -S "$LAYER/qt-app" -B "$BUILD_DIR" \
           -DBOARD=qemu_cortex_a53/qemu_cortex_a53/smp \
           -DZEPHYR_MODULES="$LAYER" -DQT_APP_DIR="$LAYER/examples/network-min" \
           -DQT_HOST_PATH="$QT_HOST_PATH" -DEXTRA_CONF_FILE="$HERE/check-qemu-network.conf" \
       && ninja -C "$BUILD_DIR"; } > "$BUILD_DIR/build.log" 2>&1; then
    grep -n "CMake Error\|FAILED\|error:\|undefined reference" "$BUILD_DIR/build.log" | head -20 >&2
    echo "check-qemu-network: FAIL (build), log: $BUILD_DIR/build.log"
    exit 1
fi

# QEMU does not exit when the application returns: each run ends when PASS or
# FAIL is printed, or after RUN_SECS.
pass=0
for i in $(seq 1 "$RUNS"); do
    log="$BUILD_DIR/run-$i.log"
    : > "$log"
    timeout "$RUN_SECS" ninja -C "$BUILD_DIR" run > "$log" 2>&1 &
    run_pid=$!
    while kill -0 $run_pid 2> /dev/null; do
        # The serial console ends its lines with CR LF.
        tr -d '\r' < "$log" | grep -aq '^PASS$\|^FAIL$' && break
        sleep 1
    done
    pkill -P $run_pid 2> /dev/null; kill $run_pid 2> /dev/null; wait $run_pid 2> /dev/null
    pkill -f "qemu-system-aarch64.*$BUILD_DIR/zephyr/zephyr.elf" 2> /dev/null
    if tr -d '\r' < "$log" | grep -aq '^PASS$'; then
        pass=$((pass + 1))
        echo "  run $i: PASS ($(grep -ao 'finished after [0-9]* ms' "$log"))"
    else
        echo "  run $i: FAIL, log: $log"
        grep -a 'FAIL\|TIMEOUT\|failure\|FATAL\|ASSERT\|: no' "$log" | head -8 | sed 's/^/    /'
    fi
done
if [ $pass -eq "$RUNS" ]; then echo "check-qemu-network: PASS ($pass of $RUNS runs)"; exit 0; fi
echo "check-qemu-network: FAIL ($pass of $RUNS runs passed)"
exit 1
