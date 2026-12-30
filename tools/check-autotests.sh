#!/bin/bash
# check-autotests.sh: Qt's own autotests (qtbase/tests/auto) on Zephyr's
# native_sim, or on QEMU with two Cortex-A53 cores.
#
# Each test of the list is built from Qt's tree as it is, as a Zephyr
# application (qt-app/ with QT_APP_DIR set to the test's directory;
# cmake/QtZephyrTest.cmake gives Qt's internal test API there), and run.
# The test's main() gets QtTest arguments and the program exits with what
# main() returned (src/qzephyr_main_wrap.c): QtTest returns the number of
# failed test functions.
# - native_sim (AUTOTEST_BOARD=native_sim, the default): zephyr.exe, the
#   arguments after -testargs. List: tools/autotests.txt.
# - QEMU (AUTOTEST_BOARD=qemu): qemu_cortex_a53/qemu_cortex_a53/smp, the
#   arguments and the exit status through semihosting
#   (CONFIG_QT_MAIN_SEMIHOSTING). Qt Core only: the board has no display.
#   With a Stage 1 with threads (build-qt-zephyr-rpi4.sh WITH_THREADS=1)
#   the firmware has CONFIG_QT_THREAD, and Zephyr's stack checks are on:
#   CONFIG_STACK_SENTINEL (an overflow is a fatal error at the next context
#   switch) and the thread analyzer, which prints how much of each stack
#   was used when main() returns. List: tools/autotests-qemu.txt.
#
# Prints one line per test: build, the Totals line of QtTest, and the
# failed test functions. A test passes when it builds, runs to its Totals
# line and every function that failed is listed for it in
# tools/autotests.txt (an expected failure, with the reason there). It
# fails on a build error, a crash or a hang, a new failure, and also when a
# listed failure passes (the list is then out of date). Exits 0 when every
# test passes.
#
# Needs: a Stage 1 install with QtTest (build-qt-zephyr-native-sim.sh, or
# build-qt-zephyr-rpi4.sh for QEMU), Zephyr's Python requirements on PATH,
# cmake and ninja; Xvfb for a native_sim test that needs Qt GUI (QTEST_MAIN
# makes a QGuiApplication then, which opens the SDL display); for QEMU
# qemu-system-aarch64 and the toolchain Stage 1 was built with.
#
# Environment:
#   QT_SOURCE_DIR     the qt6-for-zephyr checkout Stage 1 was built from;
#                     the tests are read from its qtbase/tests/auto
#   QT_ZEPHYR_PREFIX  the Stage 1 install for that board
#   AUTOTEST_BOARD    native_sim (default) or qemu
#   ZEPHYR_SDK_INSTALL_DIR  for qemu: the toolchain of Stage 1
#   QT_HOST_PATH      host Qt of the same version (moc, rcc, ...)
#   ZEPHYR_BASE       Zephyr sources
#   BUILD_DIR         build directory (default: a new temporary directory)
#   AUTOTESTS         only these tests (targets, separated by spaces)
#   TEST_TIMEOUT      seconds one test may run (default 300 on native_sim,
#                     900 on QEMU, which emulates the CPU)
#   XDISPLAY          X display number for Xvfb (default 78)
#
# Not checked on native_sim: memory and stacks. Qt allocates from the host's
# glibc (CONFIG_EXTERNAL_LIBC), not from Zephyr's heap, and a Zephyr thread
# runs on its host pthread's stack (arch/posix ignores the stack size), so a
# test that needs more memory or stack than a board has passes here.

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout}"
: "${QT_ZEPHYR_PREFIX:?set QT_ZEPHYR_PREFIX to the Stage 1 install}"
: "${QT_HOST_PATH:?set QT_HOST_PATH to the host Qt of the same version}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
export QT_SOURCE_DIR QT_ZEPHYR_PREFIX QT_HOST_PATH ZEPHYR_BASE
AUTOTEST_BOARD="${AUTOTEST_BOARD:-native_sim}"
BUILD_DIR="${BUILD_DIR:-$(mktemp -d)}"
mkdir -p "$BUILD_DIR" || exit 2
XDISPLAY="${XDISPLAY:-78}"
TESTS_DIR="$QT_SOURCE_DIR/qtbase/tests/auto"
tools="cmake ninja"
case "$AUTOTEST_BOARD" in
native_sim)
    export ZEPHYR_TOOLCHAIN_VARIANT=host
    ZBOARD=native_sim/native/64
    TEST_TIMEOUT="${TEST_TIMEOUT:-300}"
    LIST="$HERE/autotests.txt"
    BOARD_ARGS="" ;;
qemu)
    : "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the toolchain Stage 1 was built with}"
    export ZEPHYR_TOOLCHAIN_VARIANT=zephyr ZEPHYR_SDK_INSTALL_DIR
    ZBOARD=qemu_cortex_a53/qemu_cortex_a53/smp
    TEST_TIMEOUT="${TEST_TIMEOUT:-900}"
    LIST="$HERE/autotests-qemu.txt"
    tools="$tools qemu-system-aarch64"
    BOARD_ARGS="-DCONFIG_SEMIHOST=y -DCONFIG_QT_MAIN_SEMIHOSTING=y
                -DCONFIG_STACK_SENTINEL=y -DCONFIG_INIT_STACKS=y
                -DCONFIG_THREAD_ANALYZER=y -DCONFIG_THREAD_ANALYZER_USE_PRINTK=y"
    # The module refuses a mismatch of CONFIG_QT_THREAD and Stage 1.
    if grep -q '^#define QT_FEATURE_thread 1' "$QT_ZEPHYR_PREFIX/include/QtCore/qconfig.h" 2> /dev/null; then
        # Qt's thread tests start many threads at once, as on a desktop
        # (tst_QThreadOnce::multipleThreads: 100 QThreads, 512 KiB of stack
        # each from the kernel heap, 50 MiB). The board has 128 MiB of RAM,
        # 32 MiB of it the malloc arena; the board's heap is for real use.
        BOARD_ARGS="$BOARD_ARGS -DCONFIG_QT_THREAD=y -DCONFIG_HEAP_MEM_POOL_SIZE=67108864"
    fi ;;
*)  echo "check-autotests: AUTOTEST_BOARD must be native_sim or qemu" >&2; exit 2 ;;
esac

for tool in $tools; do
    command -v "$tool" > /dev/null || { echo "check-autotests: '$tool' not found" >&2; exit 2; }
done
[ -e "$QT_ZEPHYR_PREFIX/lib/libQt6Test.a" ] \
    || { echo "check-autotests: no QtTest in $QT_ZEPHYR_PREFIX (FEATURE_testlib of Stage 1)" >&2; exit 2; }

# A Qt Core application, as CORE_ONLY of check-native-sim.sh.
CORE_ONLY="-DCONFIG_QT_GUI=n -DCONFIG_QT_QML=n -DCONFIG_QT_QUICK_CONTROLS=n -DCONFIG_QT_SVG=n
           -DCONFIG_QT_EMBEDDED_ROBOTO_FONT=n"
GUI="-DCONFIG_QT_QML=n -DCONFIG_QT_QUICK_CONTROLS=n -DCONFIG_QT_SVG=n"

# tools/autotests.txt: "test <target> <directory> <core|gui> [<Module>]"
# starts a test; <Module> is a Qt module it needs beyond Qt Core, Qt GUI and
# QtTest, which Stage 1 builds only sometimes (Network: with WITH_NETWORK=1);
# "fail <function> <reason>" and "crash <function> <reason>" lines after it
# are its expected failures.
#
# A keyword can carry a Qt version: "test@6.9" and "crash@6.9" count only
# for Qt 6.9 and later. The sources of 6.8 differ from those of 6.9: a test
# of 6.8 can need what 6.8 has not (QSemaphore without threads), and can
# pass where the test of 6.9 crashes.
qt_version() { sed -n 's/^ *set(QT_REPO_MODULE_VERSION "\([0-9]*\.[0-9]*\)\..*")$/\1/p' "$QT_SOURCE_DIR/qtbase/.cmake.conf" 2> /dev/null; }
list() {
    awk -v v="$(qt_version)" '
        function newer(a, b,   x, y) { split(a, x, "."); split(b, y, "."); return x[1] > y[1] || (x[1] == y[1] && x[2] >= y[2]) }
        { if (match($1, /@[0-9.]+$/)) { if (v != "" && !newer(v, substr($1, RSTART + 1))) next; $1 = substr($1, 1, RSTART - 1) } print }
    ' "$LIST"
}
tests() { list | awk '$1 == "test" { print $2, $3, $4, ($5 == "" ? "-" : $5) }'; }
expected_failures() { # <target>
    list | awk -v t="$1" '$1 == "test" { cur = $2 } ($1 == "fail" || $1 == "crash") && cur == t { print $2 }' | sort -u
}

xvfb_pid=""
start_xvfb() {
    [ -n "$xvfb_pid" ] && return 0
    command -v Xvfb > /dev/null || { echo "check-autotests: 'Xvfb' not found" >&2; return 1; }
    Xvfb ":$XDISPLAY" -screen 0 1024x600x24 > /dev/null 2>&1 &
    xvfb_pid=$!
    sleep 1
    kill -0 "$xvfb_pid" 2> /dev/null || { echo "check-autotests: Xvfb did not start on :$XDISPLAY" >&2; return 1; }
}
trap '[ -n "$xvfb_pid" ] && kill "$xvfb_pid" 2> /dev/null' EXIT

# Run a built test: run_exe <build dir> <log> [QtTest arguments...].
# Returns the program's exit status; 124 when it was stopped: it ran
# longer than TEST_TIMEOUT, or Zephyr reported a fatal error (after which
# QEMU halts instead of exiting). QtTest's own watchdog (with threads) ends
# a test function that hangs for longer than QTEST_FUNCTION_TIMEOUT.
run_exe() {
    local bdir="$1" log="$2" pid rc stopped=0; shift 2
    : > "$log"
    run_exe_args "$bdir" -maxwarnings 0 "$@" > "$log" 2>&1 &
    pid=$!
    while kill -0 $pid 2> /dev/null; do
        if grep -aq 'ZEPHYR FATAL ERROR' "$log"; then
            sleep 2   # the rest of the report
            stop_run $pid
            stopped=1
            break
        fi
        sleep 1
    done
    wait $pid
    rc=$?
    [ $stopped -eq 0 ] || rc=124
    # The serial console of QEMU ends its lines with CR LF.
    sed -i 's/\r$//' "$log"
    return $rc
}
stop_run() { # <pid of run_exe_args>
    pkill -P "$1" 2> /dev/null; kill "$1" 2> /dev/null
}
# -stop_at (native_sim): the simulator ends by itself if the test hangs in
# simulated time; timeout(1) if it hangs in real time.
run_exe_args() {
    local bdir="$1"; shift
    case "$AUTOTEST_BOARD" in
    native_sim)
        DISPLAY=":$XDISPLAY" timeout "$TEST_TIMEOUT" "$bdir/zephyr/zephyr.exe" -stop_at="$TEST_TIMEOUT" \
            -testargs "$@" ;;
    qemu)
        # Zephyr's run target, with the arguments added to its
        # -semihosting-config (QEMU passes them to SYS_GET_CMDLINE after the
        # program name).
        local cmd arg extra=""
        cmd="$(ninja -C "$bdir" -t commands run_qemu | tail -1)"
        for arg in "$@"; do extra="$extra,arg=$arg"; done
        case "$cmd" in
            *"-semihosting-config "*) ;;
            *) echo "check-autotests: no -semihosting-config in the QEMU command of $bdir" >&2; return 2 ;;
        esac
        cmd="$(echo "$cmd" | sed "s|-semihosting-config \([^ ]*\)|-semihosting-config \1,arg=zephyr$extra|")"
        timeout "$TEST_TIMEOUT" bash -c "$cmd" < /dev/null ;;
    esac
}
# The test functions with a FAIL! line in a log.
failed_functions() {
    grep -a '^FAIL!  : ' "$1" | sed 's/^FAIL!  : [^:]*::\([^(]*\)(.*/\1/' | sort -u
}

check_test() { # <target> <directory> <core|gui> <module or ->
    local target="$1" dir="$TESTS_DIR/$2" kind="$3" bdir="$BUILD_DIR/$1" args rc totals
    mkdir -p "$bdir" || return 1
    # On QEMU a module beyond Qt Core is also a Kconfig option of the
    # module. QtNetwork: Zephyr's network stack as check-qemu-network.sh
    # sets it up on this board (loopback only, no NIC, a test random
    # generator: the board has no entropy device). QtConcurrent: threads.
    local module_args=""
    if [ "$AUTOTEST_BOARD" = qemu ]; then
        case "$4" in
            Network)    module_args="-DEXTRA_CONF_FILE=$HERE/check-qemu-network.conf" ;;
            Concurrent) module_args="-DCONFIG_QT_CONCURRENT=y" ;;
        esac
    fi
    case "$kind" in
        core) args="$CORE_ONLY $BOARD_ARGS $module_args" ;;
        gui)  [ "$AUTOTEST_BOARD" = native_sim ] \
                  || { echo "check-autotests: $target: not run: needs Qt GUI, which $ZBOARD has not"; return 0; }
              args="$GUI"; start_xvfb || return 1 ;;
        *)    echo "check-autotests: $target: unknown kind '$kind' in $LIST" >&2; return 1 ;;
    esac
    # shellcheck disable=SC2086
    if ! { cmake -GNinja -S "$LAYER/qt-app" -B "$bdir" -DBOARD="$ZBOARD" \
               -DZEPHYR_MODULES="$LAYER" -DQT_APP_DIR="$dir" -DQT_APP_TARGET="$target" \
               -DQT_HOST_PATH="$QT_HOST_PATH" $args \
           && ninja -C "$bdir"; } > "$bdir/build.log" 2>&1; then
        echo "check-autotests: $target: FAIL (build), log: $bdir/build.log"
        grep -n "CMake Error\|FAILED\|error:\|undefined reference" "$bdir/build.log" | head -10 | sed 's/^/  /'
        return 1
    fi

    local failed expected new fixed crashed=""
    run_exe "$bdir" "$bdir/run.log"
    rc=$?
    totals="$(grep -a '^Totals:' "$bdir/run.log" | tail -1)"
    failed="$(failed_functions "$bdir/run.log")"

    # A crash, an abort (qFatal) or a hang ends the run, and the functions
    # after it do not run at all. Run every function on its own then, so
    # that one crash costs one function. QtTest's own exit code is at most
    # 127 (the number of failures); more is a signal, 124 is run_exe's stop
    # (a timeout or a fatal error of Zephyr).
    if [ $rc -ge 128 ] || [ $rc -eq 124 ] || [ -z "$totals" ]; then
        echo "check-autotests: $target: the run ended early (exit $rc); each function on its own"
        local fn frc n_pass=0 n_fail=0 n_skip=0 n_crash=0
        failed=""
        run_exe "$bdir" "$bdir/functions.log" -functions
        local fns
        fns="$(grep -a '^[A-Za-z_][A-Za-z0-9_]*()$' "$bdir/functions.log" \
               | sed 's/()$//' | grep -v '^initTestCase$\|^cleanupTestCase$')"
        # No list, no check: without this a test that cannot even list its
        # functions ran nothing, failed nothing, and passed.
        if [ -z "$fns" ]; then
            echo "check-autotests: $target: FAIL, -functions listed no test function, log: $bdir/functions.log"
            sed 's/^/    /' "$bdir/functions.log" | tail -5
            return 1
        fi
        for fn in $fns; do
            run_exe "$bdir" "$bdir/run-$fn.log" "$fn"
            frc=$?
            if [ $frc -ge 128 ] || [ $frc -eq 124 ] || ! grep -aq '^Totals:' "$bdir/run-$fn.log"; then
                crashed="$crashed$fn"$'\n'; n_crash=$((n_crash + 1))
                echo "  crashed: $fn (exit $frc, log: $bdir/run-$fn.log)"
                grep -a '^QFATAL\|^FAIL!' "$bdir/run-$fn.log" | head -2 | sed 's/^/    /'
            elif [ -n "$(failed_functions "$bdir/run-$fn.log")" ]; then
                failed="$failed$fn"$'\n'; n_fail=$((n_fail + 1))
            elif grep -aq "^SKIP   : [^:]*::$fn(" "$bdir/run-$fn.log" \
                    && ! grep -aq "^PASS   : [^:]*::$fn(" "$bdir/run-$fn.log"; then
                n_skip=$((n_skip + 1))
            else
                n_pass=$((n_pass + 1))
            fi
        done
        totals="Totals: functions run one by one: $n_pass passed, $n_fail failed, $n_skip skipped, $n_crash crashed"
        failed="$(printf '%s%s' "$failed" "$crashed" | sed '/^$/d' | sort -u)"
    fi

    expected="$(expected_failures "$target")"
    new="$(comm -23 <(echo "$failed" | sed '/^$/d') <(echo "$expected" | sed '/^$/d'))"
    fixed="$(comm -13 <(echo "$failed" | sed '/^$/d') <(echo "$expected" | sed '/^$/d'))"

    echo "check-autotests: $target: ${totals#Totals: }"
    [ -n "$failed" ] && echo "$failed" | sed 's/^/  failed: /'
    if [ -n "$new" ] || [ -n "$fixed" ]; then
        [ -n "$new" ] && echo "$new" | sed 's/^/  FAIL not expected to fail: /'
        [ -n "$fixed" ] && echo "$fixed" | sed "s|^|  FAIL expected to fail, but passed (update $LIST): |"
        echo "check-autotests: $target: FAIL, log: $bdir/run.log"
        return 1
    fi
    echo "check-autotests: $target: PASS"
}

status=0
selected="${AUTOTESTS:-}"
while read -r target dir kind module; do
    if [ -n "$selected" ]; then
        case " $selected " in *" $target "*) ;; *) continue ;; esac
    fi
    if [ "$module" != "-" ] && [ ! -e "$QT_ZEPHYR_PREFIX/lib/libQt6$module.a" ]; then
        echo "check-autotests: $target: not run: this Stage 1 has no Qt $module"
        continue
    fi
    check_test "$target" "$dir" "$kind" "$module" || status=1
done < <(tests)
if [ $status -eq 0 ]; then echo "check-autotests: PASS"; else echo "check-autotests: FAIL"; fi
exit $status
