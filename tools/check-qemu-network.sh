#!/bin/bash
# check-qemu-network.sh: QtNetwork on Zephyr, without hardware.
#
# Builds examples/network-min for QEMU (with check-qemu-network.conf:
# QtNetwork, Zephyr's loopback interface) and runs it RUNS times. So it does
# with each stock network module's self-test whose module the Stage 1 install
# has: websocket-min (QtWebSockets), httpserver-min (QtHttpServer), mqtt-min
# (QtMqtt), coap-min (QtCoap) and grpc-min (QtGrpc, which needs QtNetwork's
# HTTP, so threads; only here), the same examples check-native-sim.sh runs,
# and on a53 opcua-min (Qt OPC UA, with open62541's Zephyr architecture).
# On native_sim they use the host's sockets; here every byte goes through
# Zephyr's network stack, and with threads (a53) QCoapClient runs its
# worker QThread. A run passes when the test prints PASS. Exits 0 only when
# every run of every example passes.
#
# QEMU_TARGET picks the CPU:
#   a53 (default)  two Cortex-A53 cores (qemu_cortex_a53/qemu_cortex_a53/smp),
#                  with threads. Needs a Stage 1 install made by
#                  build-qt-zephyr-rpi4.sh with WITH_THREADS=1 WITH_NETWORK=1
#                  (QEMU's CPU is AArch64 like the Pi 4's), the toolchain it
#                  was built with (tools/toolchain-threads/) and
#                  qemu-system-aarch64. A run passes only if the HTTP check
#                  ran and passed too.
#   m7             a Cortex-M7 with the RT1170's FPU (tools/qemu-m7, QEMU's
#                  mps2-an500), without threads (check-qemu-network-m7.conf).
#                  Needs a Stage 1 install made by build-qt-zephyr-rt1170.sh
#                  with WITH_NETWORK=1, the Zephyr SDK, qemu-system-arm and
#                  Zephyr's CMSIS_6 module (CMSIS_6_MODULE).
# Both need Zephyr's Python requirements on PATH.
#
# Environment:
#   QT_SOURCE_DIR           the qt6-for-zephyr checkout Stage 1 was built from
#   QT_ZEPHYR_PREFIX        the Stage 1 install (see QEMU_TARGET)
#   QT_HOST_PATH            host Qt of the same version (moc, rcc, ...)
#   ZEPHYR_BASE             Zephyr sources
#   ZEPHYR_SDK_INSTALL_DIR  the toolchain Stage 1 was built with
#   QEMU_TARGET             a53 or m7 (default a53)
#   CMSIS_6_MODULE          m7 only: Zephyr's cmsis_6 module, at the revision
#                           of Zephyr's west.yml (default
#                           /opt/zephyr-modules/cmsis_6, as for rt1170-link)
#   EXTRA_CONF              more Kconfig fragments, ';'-separated, added last
#                           (for example to measure the stacks)
#   BUILD_DIR               build directory, one subdirectory per example
#                           (default: a new temporary directory)
#   EXAMPLES                the examples to run (default: network-min and the
#                           module self-tests above that the install has)
#   RUNS                    number of runs of each example (default 3)
#   RUN_SECS                time one run may take (default 240; a run that
#                           passes takes 1 to 3 s under TCG, one whose checks
#                           all time out about 100 s)

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout}"
: "${QT_ZEPHYR_PREFIX:?set QT_ZEPHYR_PREFIX to a Stage 1 install with QtNetwork (see QEMU_TARGET)}"
: "${QT_HOST_PATH:?set QT_HOST_PATH to the host Qt of the same version}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
: "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the toolchain Stage 1 was built with}"
export QT_SOURCE_DIR QT_ZEPHYR_PREFIX QT_HOST_PATH ZEPHYR_BASE ZEPHYR_SDK_INSTALL_DIR
export ZEPHYR_TOOLCHAIN_VARIANT=zephyr
BUILD_DIR="${BUILD_DIR:-$(mktemp -d)}"
RUNS="${RUNS:-3}"
RUN_SECS="${RUN_SECS:-240}"
mkdir -p "$BUILD_DIR" || exit 2

modules="$LAYER"
must=""
# The module self-tests and the library each needs in the install.
EXAMPLES_DEFAULT="network-min"
for pair in websocket-min:WebSockets httpserver-min:HttpServer mqtt-min:Mqtt coap-min:Coap grpc-min:Grpc; do
    [ -f "$QT_ZEPHYR_PREFIX/lib/libQt6${pair#*:}.a" ] && EXAMPLES_DEFAULT="$EXAMPLES_DEFAULT ${pair%%:*}"
done
# opcua-min: Qt OPC UA's client and open62541's server in the firmware,
# over Zephyr's loopback, with open62541's Zephyr architecture
# (CONFIG_QT_OPCUA). Only on a53: with threads, the backend has its own
# thread; without, some of its calls wait for the answer of a server that
# then shares their thread.
[ "${QEMU_TARGET:-a53}" = a53 ] && [ -f "$QT_ZEPHYR_PREFIX/lib/libQt6OpcUa.a" ] \
    && grep -q '^/\*\*\*\* amalgamated original file "/arch/zephyr/eventloop_zephyr.c"' \
           "$QT_SOURCE_DIR/qtopcua/src/3rdparty/open62541/open62541.c" \
    && EXAMPLES_DEFAULT="$EXAMPLES_DEFAULT opcua-min"
EXAMPLES="${EXAMPLES:-$EXAMPLES_DEFAULT}"
case "${QEMU_TARGET:-a53}" in
    a53) board=qemu_cortex_a53/qemu_cortex_a53/smp; qemu=qemu-system-aarch64
         conf="$HERE/check-qemu-network.conf"; board_args=()
         # This Qt has threads, so QNetworkAccessManager's HTTP is there and
         # network-min must not skip it.
         must="network-min:HTTP GET with QNetworkAccessManager: yes" ;;
    m7)  board=qz_mps2_an500_fpu; qemu=qemu-system-arm
         conf="$HERE/check-qemu-network.conf;$HERE/check-qemu-network-m7.conf"
         cmsis="${CMSIS_6_MODULE:-/opt/zephyr-modules/cmsis_6}"
         [ -f "$cmsis/zephyr/module.yml" ] || {
             echo "check-qemu-network: FAIL: no Zephyr module at $cmsis (CMSIS_6_MODULE)" >&2; exit 2; }
         modules="$modules;$cmsis"
         board_args=(-DBOARD_ROOT="$HERE/qemu-m7") ;;
    *)   echo "check-qemu-network: QEMU_TARGET must be a53 or m7 (got '$QEMU_TARGET')" >&2; exit 2 ;;
esac
[ -n "${EXTRA_CONF:-}" ] && conf="$conf;$EXTRA_CONF"

for tool in cmake ninja "$qemu"; do
    command -v "$tool" > /dev/null || { echo "check-qemu-network: '$tool' not found" >&2; exit 2; }
done

# check_example <name>: build it, run it RUNS times; 0 when every run passed.
check_example() {
    local name=$1 dir="$BUILD_DIR/$1" need="" pass=0 i log run_pid t xargs=()
    # opcua-min: open62541, with an event loop for the server, the client
    # and the client's endpoint request.
    [ "$name" = opcua-min ] && xargs=(-DCONFIG_QT_OPCUA=y -DCONFIG_ZVFS_EVENTFD_ADD_SIZE_QT_OPCUA=3)
    case "$must" in "$name:"*) need="${must#*:}" ;; esac
    mkdir -p "$dir" || return 1
    echo "check-qemu-network: $name: building for $board in $dir"
    # -DZEPHYR_MODULES, not ZEPHYR_EXTRA_MODULES: Zephyr reads the latter only
    # inside a west workspace.
    if ! { cmake -GNinja -S "$LAYER/qt-app" -B "$dir" \
               -DBOARD="$board" "${board_args[@]}" \
               -DZEPHYR_MODULES="$modules" -DQT_APP_DIR="$LAYER/examples/$name" \
               -DQT_HOST_PATH="$QT_HOST_PATH" -DEXTRA_CONF_FILE="$conf" "${xargs[@]}" \
           && ninja -C "$dir"; } > "$dir/build.log" 2>&1; then
        grep -n "CMake Error\|FAILED\|error:\|undefined reference" "$dir/build.log" | head -20 >&2
        echo "check-qemu-network: $name: FAIL (build), log: $dir/build.log"
        return 1
    fi
    # QEMU does not exit when the application returns: each run ends when
    # PASS or FAIL is printed, or after RUN_SECS.
    for i in $(seq 1 "$RUNS"); do
        log="$dir/run-$i.log"
        : > "$log"
        timeout "$RUN_SECS" ninja -C "$dir" run > "$log" 2>&1 &
        run_pid=$!
        while kill -0 $run_pid 2> /dev/null; do
            # The serial console ends its lines with CR LF.
            tr -d '\r' < "$log" | grep -aq '^PASS$\|^FAIL$' && break
            sleep 1
        done
        pkill -P $run_pid 2> /dev/null; kill $run_pid 2> /dev/null; wait $run_pid 2> /dev/null
        pkill -f "$qemu.*$dir/zephyr/zephyr.elf" 2> /dev/null
        if tr -d '\r' < "$log" | grep -aq '^PASS$' \
                && { [ -z "$need" ] || tr -d '\r' < "$log" | grep -aq "^$need"; }; then
            pass=$((pass + 1))
            t="$(grep -ao 'finished after [0-9]* ms' "$log")"
            echo "  run $i: PASS${t:+ ($t)}"
        else
            echo "  run $i: FAIL, log: $log"
            grep -a 'FAIL\|TIMEOUT\|failure\|FATAL\|ASSERT\|: no\|: skipped' "$log" | head -8 | sed 's/^/    /'
        fi
    done
    if [ $pass -eq "$RUNS" ]; then echo "check-qemu-network: $name: PASS ($pass of $RUNS runs)"; return 0; fi
    echo "check-qemu-network: $name: FAIL ($pass of $RUNS runs passed)"
    return 1
}

status=0
for name in $EXAMPLES; do check_example "$name" || status=1; done
if [ $status -eq 0 ]; then echo "check-qemu-network: PASS ($EXAMPLES)"; exit 0; fi
echo "check-qemu-network: FAIL"
exit 1
