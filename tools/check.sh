#!/bin/bash
# check.sh: the gate of this repository. A change passes when Qt, Qt Quick 3D
# included, builds for Zephyr's native_sim with it and examples/quick-min and
# examples/widgets-min draw what they should.
#
#   tools/check.sh            every step of the gate, in order
#   tools/check.sh <step>     one step: sources, host, configure, build,
#                             stage1, native-sim
#   tools/check.sh threads    not part of the gate: QThread on QEMU (see
#                             below). tools/replay runs it after the gate.
#   tools/check.sh autotests  not part of the gate: Qt's own autotests on
#                             native_sim (see below).
#   tools/check.sh rt1170-link  not part of the gate yet: the RT1170
#                             firmwares, linked strictly (see below).
#
# The steps exist because a full Stage 1 takes about 15 minutes on 8 cores,
# more than one command of an unattended agent may take. Each step is safe to
# run again: the build continues where it stopped.
#
#   sources     qt6-for-zephyr at QT_BRANCH with the submodules Stage 1 needs
#   host        the host Qt (moc, rcc, syncqt, qsb, qmlcachegen, ...) built
#               from these same sources, as Qt's own CI does. A host Qt of
#               the same version number is not enough: a branch keeps its
#               number while its tools change (upstream 6.12 changed syncqt
#               in December 2026 and stayed 6.12.2). Built once per source
#               state and kept; like `build`, it stops after
#               BUILD_SLICE_SECS without an error, and returns at once when
#               the host Qt is there. In all it takes about 26 minutes on a
#               machine of 8 cores and 11 GiB (5 jobs; dev and 6.12,
#               2026-12-14), with what HOST_CONFIGURE leaves out; it took 70
#               with everything.
#   host-path   print the directory of the host Qt that the host step built
#               for these sources, and nothing else, so a script outside
#               the gate can take it: QT_HOST_PATH=$(tools/check.sh
#               host-path) for build-qt-zephyr-rt1170.sh or a module's
#               qt-cmake. Reads only; fails, saying to run the host step,
#               when that host Qt is not there yet. It ignores QT_HOST_PATH.
#   configure   Stage 1 configure (build-qt-zephyr-native-sim.sh)
#   build       build for at most BUILD_SLICE_SECS, then stop without an
#               error. Run it as often as the machine needs (3 times on 8
#               cores); once the build is complete it returns at once.
#   stage1      build what is left, install
#   native-sim  Stage 2, run under Xvfb, compare pixels (check-native-sim.sh)
#   threads     the toolchain with C11 threads (tools/toolchain-threads,
#               built once and kept, like the host Qt), Stage 1 for AArch64
#               with threads and QtNetwork (build-qt-zephyr-rpi4.sh
#               WITH_THREADS=1 WITH_NETWORK=1), examples/qthread-min on QEMU,
#               THREAD_RUNS times (check-qemu-threads.sh), and
#               examples/network-min on QEMU, NETWORK_RUNS times, over
#               Zephyr's loopback interface (check-qemu-network.sh), and so
#               the self-tests of the stock network modules this Stage 1
#               builds too (QtWebSockets, QtHttpServer, QtMqtt, and QtCoap
#               when it is the fork's, as for native-sim): native_sim
#               does not check QtNetwork, since there Qt calls glibc's sockets,
#               not Zephyr's. About 50 minutes, in one command:
#               too long for a command of an agent. native_sim builds Qt
#               without threads and links against glibc, so a change that
#               breaks QThread, or uses a function Zephyr's POSIX layer does
#               not have, passes the gate (2026-12-16: QLockFile's openat()
#               on dev). Needs qemu-system-aarch64. A branch whose qtbase
#               has no QThread for Zephyr (6.8) is not checked, and the
#               step says so.
#   autotests   Qt's autotests of tools/autotests.txt (qtbase/tests/auto),
#               built from the sources as they are and run on native_sim
#               against the Stage 1 install (check-autotests.sh). Needs the
#               stage1 step. Not in the gate: each test is a firmware of its
#               own, and the twelve take about 20 minutes, more than one
#               step may take. It checks what the examples do not: the
#               behaviour of Qt Core itself on Zephyr.
#   rt1170-link Stage 1 for the RT1170 (build-qt-zephyr-rt1170.sh), and
#               the module's examples and Qt's Widgets and Quick Controls
#               galleries linked for it (check-rt1170-link.sh). The link is
#               strict, so a symbol Qt calls and nothing defines on picolibc
#               and 32-bit ARM fails here; native_sim links glibc and does
#               not show it (2026-12-27: kill() in QLockFile, QPermissions
#               in QtCore). One command of about an hour, like threads, not
#               in slices. Needs the Zephyr modules of an RT1170 build
#               (RT1170_MODULES); it checks them and the galleries before
#               Stage 1 and stops when one is missing. Not in "all" until
#               the pool's image has the modules.
#
# Qt Quick 3D (qtquick3d and the qtquicktimeline it needs) is built in Stage
# 1: its fork is replayed with the others, and nothing else builds it.
# native_sim has no OpenGL, so no example draws with it.
#
# Environment:
#   Q6Z_WORK       directory for sources, build trees and the install
#                  (required; it is outside this checkout so that nothing of
#                  it comes back with a change)
#   QT_BRANCH      branch or tag of qt6-for-zephyr to check against. The
#                  default is dev, where changes of the port land
#                  first. Also: another branch (6.12), or a release tag
#                  such as v6.12.1
#   QT_SOURCE_DIR  use this qt6-for-zephyr checkout as it is; `sources` then
#                  does nothing
#   QT_MODULE_DIRS for a change in a Qt fork: "qtbase=/path/to/checkout", or
#                  several, separated by spaces. `sources` copies each
#                  checkout into the place of that submodule, as it is, with
#                  what is not committed yet; run `sources` again after a
#                  change. Not a symbolic link: qtbase's configure follows
#                  it and then finds the top level of the sources in the
#                  link's target, without the other modules (2026-12-21:
#                  "Enabling/Disabling unknown feature 'quick3d-assimp'" in
#                  the host step, since Qt Quick 3D is built).
#   QT_HOST_PATH   a host Qt to use instead of the one the host step builds
#   QT_HOST_ROOT   where the host step keeps what it built (default:
#                  /opt/qt-host if it can write there, else $Q6Z_WORK/qt-host)
#   ZEPHYR_BASE    Zephyr sources
#   BUILD_SLICE_SECS  how long one `build` step may run (default 420)
#   WITH_NETWORK   1 builds QtNetwork in Stage 1, 0 does not (the default
#                  is 0, or 1 when QtSerialBus is built and needs it); see
#                  build-qt-zephyr-native-sim.sh
#   THREAD_RUNS    runs of the QEMU test in the threads step (default 10)
#   NETWORK_RUNS   runs of the QEMU network test in the threads step (default 3)
#   RT1170_MODULES the Zephyr modules of an RT1170 build, for the
#                  rt1170-link step; see check-rt1170-link.sh

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${Q6Z_WORK:?set Q6Z_WORK to a directory for sources and build trees}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
QT_BRANCH="${QT_BRANCH:-dev}"
SUPER_URL=https://github.com/signal-slot/qt6-for-zephyr.git
SUBMODULES="qtbase qtdeclarative qtshadertools qtsvg qtquicktimeline qtquick3d qtserialbus qtserialport qtsensors
            qtwebsockets qthttpserver qtmqtt qtcoap"
# The modules Stage 1 builds (build-qt-zephyr-native-sim.sh, QT_SUBMODULES).
STAGE1_MODULES="qtbase;qtdeclarative;qtsvg;qtshadertools;qtquicktimeline;qtquick3d"
mkdir -p "$Q6Z_WORK" || exit 2
own_sources=1
[ -n "${QT_SOURCE_DIR:-}" ] && own_sources=0
QT_SOURCE_DIR="${QT_SOURCE_DIR:-$Q6Z_WORK/src}"
BUILD_DIR="$Q6Z_WORK/build"
PREFIX="$Q6Z_WORK/prefix"
export QT_SOURCE_DIR ZEPHYR_BASE

say() { echo "check: $*"; }
die() { echo "check: FAIL: $*" >&2; exit 1; }

# Modules whose fork has Zephyr support, built when it does; a branch whose
# fork does not have it yet builds what it built before. tools/check-native-sim.sh
# tests them by the same marks.
# - QtSerialBus with the "zephyrcan" plugin of qtserialbus-for-zephyr. A
#   qtserialbus without the feature modbus-tcp (QtNetwork optional) needs
#   QtNetwork, so then both come together.
# - QtSerialPort with the Zephyr backend of qtserialport-for-zephyr.
# - QtSensors with the "zephyr" plugin of qtsensors-for-zephyr.
# - With QtNetwork, the stock QtWebSockets, QtHttpServer and QtMqtt: they
#   build unmodified and work without threads. They are QtNetwork's, so
#   they come with it (WITH_NETWORK).
# - With QtNetwork, QtCoap of qtcoap-for-zephyr. Stock QtCoap runs its
#   client in a QThread, which starts nothing in a Qt without threads, so
#   no request is ever sent; the fork keeps the client in its own thread
#   then (QT_CONFIG(thread) in qcoapclient.cpp, the mark).
has_canbus() { [ -d "$QT_SOURCE_DIR/qtserialbus/src/plugins/canbus/zephyrcan" ]; }
has_serialport() { [ -f "$QT_SOURCE_DIR/qtserialport/src/serialport/qserialport_zephyr.cpp" ]; }
has_sensors() { [ -d "$QT_SOURCE_DIR/qtsensors/src/plugins/sensors/zephyr" ]; }
has_coap() { grep -q 'QT_CONFIG(thread)' "$QT_SOURCE_DIR/qtcoap/src/coap/qcoapclient.cpp" 2> /dev/null; }
canbus_needs_network() {
    has_canbus && ! grep -q '"modbus-tcp"' "$QT_SOURCE_DIR/qtserialbus/src/serialbus/configure.cmake"
}
# 1 when Stage 1 builds QtNetwork: WITH_NETWORK, or QtSerialBus needs it.
with_network() { echo "${WITH_NETWORK:-$(canbus_needs_network && echo 1 || echo 0)}"; }
stage1_modules() {
    local modules="$STAGE1_MODULES"
    if has_canbus; then modules="$modules;qtserialbus"; fi
    if [ "$(with_network)" = 1 ]; then modules="$modules;qtwebsockets;qthttpserver;qtmqtt"; fi
    if [ "$(with_network)" = 1 ] && has_coap; then modules="$modules;qtcoap"; fi
    if has_serialport; then modules="$modules;qtserialport"; fi
    if has_sensors; then modules="$modules;qtsensors"; fi
    echo "$modules"
}

# Run a command with its output in a log; on failure show the lines that
# name the fault and the end of the log.
logged() { # <log> <command...>
    local log="$1"; shift
    if ! "$@" > "$log" 2>&1; then
        grep -n "CMake Error\|FAILED\|error:\|undefined reference" "$log" | head -20 >&2
        tail -15 "$log" >&2
        die "$1 ... (log: $log)"
    fi
}

# The checkout QT_MODULE_DIRS names for a submodule, or nothing.
module_dir() { # <submodule>
    local pair
    for pair in ${QT_MODULE_DIRS:-}; do
        case "$pair" in "$1="*) echo "${pair#*=}"; return ;; esac
    done
}

# The modules whose tools a Stage 1 runs on the host (Qt Quick 3D: balsam,
# shadergen, ...).
HOST_MODULES="qtbase qtshadertools qtdeclarative qtquicktimeline qtquick3d"

# How the host Qt is configured. Stage 1 takes only its tools (moc, rcc,
# uic, syncqt, qsb, qmlcachegen, qmltyperegistrar, ...) and their CMake
# packages, so what no tool needs is left out: the modules that only a
# program would link (SQL, Test, Network, D-Bus, Print Support) and the
# Qt Quick Controls styles. A unity build (supported by Qt, built in Qt's CI)
# compiles several sources as one.
HOST_CONFIGURE="-release -unity-build -nomake examples -nomake tests
    -no-feature-xcb -no-feature-vulkan
    -no-feature-sql -no-feature-testlib -no-feature-network -no-feature-dbus
    -no-feature-printsupport -no-feature-quick3d-assimp
    -no-feature-quickcontrols2-fusion -no-feature-quickcontrols2-imagine
    -no-feature-quickcontrols2-material -no-feature-quickcontrols2-universal
    -no-feature-quickcontrols2-fluentwinui3 -no-feature-quickcontrols2-macos
    -no-feature-quickcontrols2-ios -no-feature-quickcontrols2-windows"

# Where the host Qt for the sources as they are now is kept: the version and
# a hash of the three modules' trees, with what is not committed yet.
host_qt_dir() {
    local ver root key m
    ver=$(sed -n 's/^ *set(QT_REPO_MODULE_VERSION "\(.*\)")$/\1/p' "$QT_SOURCE_DIR/qtbase/.cmake.conf" 2> /dev/null)
    [ -n "$ver" ] || die "$QT_SOURCE_DIR/qtbase/.cmake.conf has no version (run the sources step first)"
    key=$({ echo "$HOST_CONFIGURE"
            for m in $HOST_MODULES; do
                git -C "$QT_SOURCE_DIR/$m" rev-parse "HEAD^{tree}" || exit 1
                git -C "$QT_SOURCE_DIR/$m" diff HEAD
                git -C "$QT_SOURCE_DIR/$m" ls-files --others --exclude-standard
            done; } | sha1sum | cut -c1-12) || die "cannot read the sources of $HOST_MODULES"
    root="${QT_HOST_ROOT:-}"
    if [ -z "$root" ]; then
        root=/opt/qt-host
        [ -w "$root" ] || root="$Q6Z_WORK/qt-host"
    fi
    echo "$root/$ver-$key"
}

step_host_path() {
    local dir
    dir="$(host_qt_dir)" || exit 1
    [ -e "$dir/.done" ] || die "host-path: no host Qt for these sources yet ($dir): run the host step"
    echo "$dir"
}

host_qt() {
    if [ -z "${QT_HOST_PATH:-}" ]; then
        QT_HOST_PATH="$(host_qt_dir)" || exit 1
        [ -e "$QT_HOST_PATH/.done" ] || die "no host Qt for these sources yet: run the host step"
    fi
    export QT_HOST_PATH
}

# Parallel jobs a machine of this memory can take: a C++ job of Qt can take
# 2 GiB.
jobs_for_memory() {
    local gib n
    gib=$(awk '/MemTotal/ { print int($2 / 1048576) }' /proc/meminfo)
    n=$((gib / 2)); [ "$n" -ge 1 ] || n=1
    [ "$n" -le "$(nproc)" ] || n=$(nproc)
    echo "$n"
}

step_sources() {
    if [ $own_sources -eq 0 ]; then say "sources: QT_SOURCE_DIR is given: $QT_SOURCE_DIR"; return; fi
    if [ ! -d "$QT_SOURCE_DIR/.git" ]; then
        logged "$Q6Z_WORK/sources.log" git clone --depth 1 -b "$QT_BRANCH" "$SUPER_URL" "$QT_SOURCE_DIR"
    else
        # QT_BRANCH may be another branch or tag than last time.
        logged "$Q6Z_WORK/sources.log" git -C "$QT_SOURCE_DIR" fetch --depth 1 origin "$QT_BRANCH"
        logged "$Q6Z_WORK/sources.log" git -C "$QT_SOURCE_DIR" checkout --detach FETCH_HEAD
    fi
    local m dir fetch="" linked=""
    for m in $SUBMODULES; do
        dir="$(module_dir "$m")"
        if [ -z "$dir" ]; then
            # A link or a copy left by an earlier run with QT_MODULE_DIRS.
            [ -L "$QT_SOURCE_DIR/$m" ] && rm "$QT_SOURCE_DIR/$m"
            [ -e "$QT_SOURCE_DIR/$m/.q6z-copy" ] && rm -rf "${QT_SOURCE_DIR:?}/$m"
            fetch="$fetch $m"
        fi
    done
    # sync first: a checkout from an earlier run keeps each submodule's URL
    # in its config, and "submodule update" uses that, not .gitmodules. When
    # qt6-for-zephyr moved a module to its fork (qtsensors, 2026-12-27), the
    # old URL (code.qt.io) did not have the fork's commit, and the fetch
    # failed with "not our ref".
    # shellcheck disable=SC2086
    [ -z "$fetch" ] || { logged "$Q6Z_WORK/sources.log" git -C "$QT_SOURCE_DIR" submodule sync -- $fetch \
        && logged "$Q6Z_WORK/sources.log" git -C "$QT_SOURCE_DIR" submodule update --init --depth 1 $fetch; }
    for m in $SUBMODULES; do
        dir="$(module_dir "$m")"
        [ -n "$dir" ] || continue
        [ -f "$dir/.cmake.conf" ] || die "QT_MODULE_DIRS: $dir is not a checkout of $m"
        rm -rf "${QT_SOURCE_DIR:?}/$m" && cp -a "$(cd "$dir" && pwd)/." "$QT_SOURCE_DIR/$m/" \
            && echo "$dir" > "$QT_SOURCE_DIR/$m/.q6z-copy" \
            || die "QT_MODULE_DIRS: cannot copy $dir to $QT_SOURCE_DIR/$m"
        linked="$linked, $m is $dir"
    done
    say "sources: qt6-for-zephyr $QT_BRANCH $(git -C "$QT_SOURCE_DIR" rev-parse --short HEAD), qtbase $(git -C "$QT_SOURCE_DIR/qtbase" rev-parse --short HEAD)$linked"
}

step_host() {
    if [ -n "${QT_HOST_PATH:-}" ]; then say "host: QT_HOST_PATH is given: $QT_HOST_PATH"; return; fi
    local dir hb="$Q6Z_WORK/host-build" rc=0
    dir="$(host_qt_dir)" || exit 1
    if [ -e "$dir/.done" ]; then say "host: there: $dir"; return; fi
    # A build tree of other sources (an earlier run) is not continued.
    if [ "$(cat "$hb/.for" 2> /dev/null)" != "$dir" ]; then
        rm -rf "$hb" && mkdir -p "$hb" "$(dirname "$dir")" || die "host: cannot make $hb"
        # QT_HOST_PATH in the environment would make this a cross build.
        # shellcheck disable=SC2086
        (cd "$hb" && env -u QT_HOST_PATH "$QT_SOURCE_DIR/configure" -prefix "$dir" \
            -submodules "$(echo $HOST_MODULES | tr ' ' ',')" $HOST_CONFIGURE \
            > "$Q6Z_WORK/host-configure.log" 2>&1) || {
            tail -30 "$Q6Z_WORK/host-configure.log" >&2
            die "host: configure (log: $Q6Z_WORK/host-configure.log)"; }
        echo "$dir" > "$hb/.for"
    fi
    timeout "${BUILD_SLICE_SECS:-420}" cmake --build "$hb" --parallel "$(jobs_for_memory)" \
        > "$Q6Z_WORK/host-build.log" 2>&1 || rc=$?
    case $rc in
        0)   logged "$Q6Z_WORK/host-install.log" cmake --install "$hb"
             touch "$dir/.done"
             rm -rf "$hb"
             say "host: built: $dir" ;;
        124) say "host: not complete yet ($(grep -o '^\[[0-9]*/[0-9]*\]' "$Q6Z_WORK/host-build.log" | tail -1)); run the host step again" ;;
        *)   grep -n "FAILED\|error:\|Killed" "$Q6Z_WORK/host-build.log" | head -20 >&2
             tail -15 "$Q6Z_WORK/host-build.log" >&2
             die "host: build (log: $Q6Z_WORK/host-build.log)" ;;
    esac
}

# Every slice of the host build, for a run of all steps.
step_host_all() {
    step_host || return 1
    [ -z "${QT_HOST_PATH:-}" ] || return 0
    until [ -e "$(host_qt_dir)/.done" ]; do step_host || return 1; done
}

step_configure() {
    host_qt
    PREFIX="$PREFIX" BUILD_DIR="$BUILD_DIR" CONFIGURE_ONLY=1 QT_SUBMODULES="$(stage1_modules)" \
        WITH_NETWORK="$(with_network)" WITH_XML=1 WITH_SQL=1 \
        logged "$Q6Z_WORK/configure.log" bash "$LAYER/build-qt-zephyr-native-sim.sh"
    say "configure: ok (host Qt: $QT_HOST_PATH)"
}

step_build() {
    [ -f "$BUILD_DIR/build.ninja" ] || die "run the configure step first"
    local rc=0
    timeout "${BUILD_SLICE_SECS:-420}" cmake --build "$BUILD_DIR" --parallel "$(nproc)" \
        > "$Q6Z_WORK/build.log" 2>&1 || rc=$?
    case $rc in
        0)   say "build: complete" ;;
        124) say "build: not complete yet ($(grep -o '^\[[0-9]*/[0-9]*\]' "$Q6Z_WORK/build.log" | tail -1)); the next build or stage1 step continues" ;;
        *)   grep -n "FAILED\|error:" "$Q6Z_WORK/build.log" | head -20 >&2
             tail -15 "$Q6Z_WORK/build.log" >&2
             die "build (log: $Q6Z_WORK/build.log)" ;;
    esac
}

step_stage1() {
    [ -f "$BUILD_DIR/build.ninja" ] || die "run the configure step first"
    logged "$Q6Z_WORK/stage1.log" cmake --build "$BUILD_DIR" --parallel "$(nproc)"
    logged "$Q6Z_WORK/install.log" cmake --install "$BUILD_DIR"
    say "stage1: ok ($(find "$PREFIX/lib" -maxdepth 1 -name '*.a' | wc -l) static libraries in $PREFIX/lib)"
}

step_native_sim() {
    host_qt
    rm -rf "$Q6Z_WORK/check"
    QT_ZEPHYR_PREFIX="$PREFIX" BUILD_DIR="$Q6Z_WORK/check" bash "$HERE/check-native-sim.sh"
}

step_autotests() {
    host_qt
    [ -e "$PREFIX/lib/libQt6Test.a" ] || die "autotests: no QtTest in $PREFIX: run the stage1 step first"
    rm -rf "$Q6Z_WORK/autotests"
    QT_ZEPHYR_PREFIX="$PREFIX" BUILD_DIR="$Q6Z_WORK/autotests" bash "$HERE/check-autotests.sh"
}

# The toolchain with C11 threads, kept like the host Qt: under the host root,
# one per state of tools/toolchain-threads.
threads_toolchain() {
    local root key dir
    key=$(cd "$LAYER/tools/toolchain-threads" && find . -type f | sort | xargs sha1sum | sha1sum | cut -c1-12)
    root="${QT_HOST_ROOT:-}"
    if [ -z "$root" ]; then
        root=/opt/qt-host
        [ -w "$root" ] || root="$Q6Z_WORK/qt-host"
    fi
    dir="$root/zephyr-sdk-c11-threads-$key"
    if [ ! -e "$dir/.done" ]; then
        mkdir -p "$root" || die "threads: cannot make $root"
        OUT="$dir" logged "$Q6Z_WORK/threads-toolchain.log" bash "$LAYER/tools/toolchain-threads/build.sh"
        rm -rf "$dir.build"
        touch "$dir/.done"
    fi
    echo "$dir"
}

step_threads() {
    # A branch the QThread support of the port was not picked to (6.8).
    if [ ! -e "$QT_SOURCE_DIR/qtbase/src/corelib/thread/qthread_zephyr.cpp" ]; then
        say "threads: not checked: this qtbase has no QThread for Zephyr (src/corelib/thread/qthread_zephyr.cpp)"
        return 0
    fi
    host_qt
    local sdk tp="$Q6Z_WORK/threads-prefix" tb="$Q6Z_WORK/threads-build"
    : "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the Zephyr SDK 1.0.1}"
    # The gate's Stage 1 build tree is not needed once it is installed
    # (native-sim reads $PREFIX), and with Qt Quick 3D it is about 35 GB,
    # as the AArch64 one is: both did not fit on an 80 GB machine
    # (2026-12-17). A later gate step builds it again.
    rm -rf "$BUILD_DIR"
    sdk="$(threads_toolchain)" || exit 1
    say "threads: toolchain $sdk"
    rm -rf "$tp" "$tb"
    # The stock network modules come with QtNetwork, as in the gate's
    # Stage 1 (stage1_modules); check-qemu-network.sh runs their self-tests
    # with Zephyr's network stack and Qt's threads.
    local modules="qtbase;qtdeclarative;qtsvg;qtwebsockets;qthttpserver;qtmqtt"
    if has_coap; then modules="$modules;qtcoap"; fi
    ZEPHYR_SDK_INSTALL_DIR="$sdk" PREFIX="$tp" BUILD_DIR="$tb" WITH_THREADS=1 WITH_NETWORK=1 \
        QT_SUBMODULES="$modules" \
        logged "$Q6Z_WORK/threads-stage1.log" bash "$LAYER/build-qt-zephyr-rpi4.sh"
    rm -rf "$tb"
    say "threads: Stage 1 for AArch64 ok ($(find "$tp/lib" -maxdepth 1 -name '*.a' | wc -l) static libraries)"
    rm -rf "$Q6Z_WORK/qemu" "$Q6Z_WORK/qemu-network"
    QT_ZEPHYR_PREFIX="$tp" ZEPHYR_SDK_INSTALL_DIR="$sdk" BUILD_DIR="$Q6Z_WORK/qemu" RUNS="${THREAD_RUNS:-10}" \
        bash "$HERE/check-qemu-threads.sh" || die "threads: QEMU (logs: $Q6Z_WORK/qemu)"
    QT_ZEPHYR_PREFIX="$tp" ZEPHYR_SDK_INSTALL_DIR="$sdk" BUILD_DIR="$Q6Z_WORK/qemu-network" RUNS="${NETWORK_RUNS:-3}" \
        bash "$HERE/check-qemu-network.sh" || die "threads: QEMU network (logs: $Q6Z_WORK/qemu-network)"
    rm -rf "$tp" "$Q6Z_WORK/qemu" "$Q6Z_WORK/qemu-network"
}

step_rt1170_link() {
    # Before Stage 1, which takes most of an hour.
    PREREQUISITES_ONLY=1 bash "$HERE/check-rt1170-link.sh" || die "rt1170-link: Zephyr modules or Qt galleries missing"
    host_qt
    local rp="$Q6Z_WORK/rt1170-prefix" rb="$Q6Z_WORK/rt1170-build"
    : "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the Zephyr SDK 1.0.1}"
    # As in the threads step: the gate's Stage 1 tree (about 35 GB) and the
    # RT1170 one (about 28 GB) do not fit on an 80 GB machine together
    # (2026-12-27).
    rm -rf "$BUILD_DIR" "$rp" "$rb"
    PREFIX="$rp" BUILD_DIR="$rb" logged "$Q6Z_WORK/rt1170-stage1.log" bash "$LAYER/build-qt-zephyr-rt1170.sh"
    rm -rf "$rb"
    say "rt1170-link: Stage 1 for the RT1170 ok ($(find "$rp/lib" -maxdepth 1 -name '*.a' | wc -l) static libraries)"
    rm -rf "$Q6Z_WORK/rt1170"
    QT_ZEPHYR_PREFIX="$rp" BUILD_DIR="$Q6Z_WORK/rt1170" bash "$HERE/check-rt1170-link.sh" \
        || die "rt1170-link: (logs: $Q6Z_WORK/rt1170)"
    rm -rf "$rp"
}

case "${1:-all}" in
    sources)    step_sources ;;
    host)       step_host ;;
    host-path)  step_host_path ;;
    configure)  step_configure ;;
    build)      step_build ;;
    stage1)     step_stage1 ;;
    native-sim) step_native_sim ;;
    threads)    step_threads ;;
    autotests)  step_autotests ;;
    rt1170-link) step_rt1170_link ;;
    all)        step_sources && step_host_all && step_configure && step_stage1 && step_native_sim ;;
    *)          echo "usage: check.sh [sources|host|host-path|configure|build|stage1|native-sim|threads|autotests|rt1170-link]" >&2; exit 2 ;;
esac
