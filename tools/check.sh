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
#   stage1      build what is left, install, remove the build tree.
#               Each Stage 1 (this one, and those of threads and
#               rt1170-link) is kept like the host Qt, under a hash of all
#               it is built from (see stage1_dir). When the one for these
#               sources is there, configure, build and stage1 return at
#               once, and threads and rt1170-link do not build it.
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
#   QT_STAGE1_ROOT where the Stage 1 installs are kept (default:
#                  /opt/qt-stage1 if it can write there, else
#                  $Q6Z_WORK/qt-stage1). Before a build, kept host Qts and
#                  Stage 1 installs that this run has not used are dropped,
#                  the oldest first, while the disk has less room than the
#                  build needs (make_room).
#   ZEPHYR_BASE    Zephyr sources
#   BUILD_SLICE_SECS  how long one `build` step may run (default 420)
#   WITH_NETWORK   1 builds QtNetwork in Stage 1, 0 does not (the default
#                  is 0, or 1 when QtSerialBus is built and needs it); see
#                  build-qt-zephyr-native-sim.sh
#   THREAD_RUNS    runs of the QEMU test in the threads step (default 10)
#   NETWORK_RUNS   runs of the QEMU network test in the threads step (default 3)
#   RT1170_MODULES the Zephyr modules of an RT1170 build, for the
#                  rt1170-link step; see check-rt1170-link.sh
#   ALLOW_CHANGED_SOURCES  1 lets a step build sources that differ from
#                  what the last `sources` step of this Q6Z_WORK left (see
#                  guard_sources)

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${Q6Z_WORK:?set Q6Z_WORK to a directory for sources and build trees}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
QT_BRANCH="${QT_BRANCH:-dev}"
SUPER_URL=https://github.com/signal-slot/qt6-for-zephyr.git
SUBMODULES="qtbase qtdeclarative qtshadertools qtsvg qtquicktimeline qtquick3d qtserialbus qtserialport qtsensors
            qtwebsockets qthttpserver qtmqtt qtcoap qtconnectivity
            qtwebchannel qtgrpc qtremoteobjects qtscxml qt5compat qtimageformats qtopcua"
# The modules Stage 1 builds (build-qt-zephyr-native-sim.sh, QT_SUBMODULES).
# Stock modules that build unmodified and work without threads: Qt State
# Machine and Qt SCXML (qtscxml), Core5Compat (qt5compat) and Qt Image
# Formats.
STAGE1_MODULES="qtbase;qtdeclarative;qtsvg;qtshadertools;qtquicktimeline;qtquick3d;qtscxml;qt5compat;qtimageformats"
mkdir -p "$Q6Z_WORK" || exit 2
own_sources=1
[ -n "${QT_SOURCE_DIR:-}" ] && own_sources=0
QT_SOURCE_DIR="${QT_SOURCE_DIR:-$Q6Z_WORK/src}"
BUILD_DIR="$Q6Z_WORK/build"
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
# - QtBluetooth (qtconnectivity) with the Zephyr backend of
#   qtconnectivity-for-zephyr.
# - QtSensors with the "zephyr" plugin of qtsensors-for-zephyr.
# - With QtNetwork, the stock QtWebSockets, QtHttpServer and QtMqtt: they
#   build unmodified and work without threads. They are QtNetwork's, so
#   they come with it (WITH_NETWORK).
# - With QtNetwork, QtCoap of qtcoap-for-zephyr. Stock QtCoap runs its
#   client in a QThread, which starts nothing in a Qt without threads, so
#   no request is ever sent; the fork keeps the client in its own thread
#   then (QT_CONFIG(thread) in qcoapclient.cpp, the mark).
# - With QtNetwork, Qt OPC UA of qtopcua-for-zephyr. Stock Qt OPC UA runs
#   its open62541 backend in a QThread, which starts nothing in a Qt
#   without threads; the fork keeps the backend in the client's thread
#   then (QT_CONFIG(thread) in qopen62541client.cpp, the mark). In the
#   threads build only when its copy of open62541 also has open62541's
#   Zephyr architecture (has_opcua_zephyr): before, it had only the POSIX
#   one, which needs headers Zephyr does not have (sys/ioctl.h,
#   ifaddrs.h); native_sim has the host's.
has_canbus() { [ -d "$QT_SOURCE_DIR/qtserialbus/src/plugins/canbus/zephyrcan" ]; }
has_serialport() { [ -f "$QT_SOURCE_DIR/qtserialport/src/serialport/qserialport_zephyr.cpp" ]; }
has_bluetooth() { [ -f "$QT_SOURCE_DIR/qtconnectivity/src/bluetooth/qlowenergycontroller_zephyr.cpp" ]; }
has_sensors() { [ -d "$QT_SOURCE_DIR/qtsensors/src/plugins/sensors/zephyr" ]; }
# QtGrpc's tools (qtprotobufgen, qtgrpcgen) are plugins of protoc: they need
# protoc and the libprotobuf and libprotoc headers on the host (Ubuntu:
# protobuf-compiler, libprotobuf-dev, libprotoc-dev). Without them there is no
# qt_add_protobuf, so QtGrpc is not built at all.
has_protobuf_host() {
    command -v protoc > /dev/null && [ -f /usr/include/google/protobuf/compiler/plugin.h ]
}
has_remoteobjects() { grep -q 'TARGET Qt::Network' "$QT_SOURCE_DIR/qtremoteobjects/src/CMakeLists.txt" 2> /dev/null; }
has_coap() { grep -q 'QT_CONFIG(thread)' "$QT_SOURCE_DIR/qtcoap/src/coap/qcoapclient.cpp" 2> /dev/null; }
has_opcua() {
    grep -q 'QT_CONFIG(thread)' "$QT_SOURCE_DIR/qtopcua/src/plugins/opcua/open62541/qopen62541client.cpp" 2> /dev/null
}
# The copy of open62541 has open62541's Zephyr architecture, which the
# firmware build compiles (CONFIG_QT_OPCUA).
has_opcua_zephyr() {
    grep -q '^/\*\*\*\* amalgamated original file "/arch/zephyr/eventloop_zephyr.c"' \
        "$QT_SOURCE_DIR/qtopcua/src/3rdparty/open62541/open62541.c" 2> /dev/null
}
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
    if [ "$(with_network)" = 1 ] && has_opcua; then modules="$modules;qtopcua"; fi
    if has_serialport; then modules="$modules;qtserialport"; fi
    modules="$modules;qtwebchannel"
    if has_protobuf_host; then modules="$modules;qtgrpc"; fi
    if [ "$(with_network)" = 1 ] && has_remoteobjects; then modules="$modules;qtremoteobjects"; fi
    if has_bluetooth; then modules="$modules;qtconnectivity"; fi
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
# shadergen, ...; QtGrpc: the protoc plugins qtprotobufgen and qtgrpcgen;
# QtRemoteObjects: repc; Qt SCXML: qscxmlc, which qt_add_statecharts
# runs; Qt OPC UA: qopcuaxmldatatypes2cpp, which its configure needs).
# QtGrpc's tools need libprotobuf and protoc on the host
# (libprotobuf-dev, libprotoc-dev, protobuf-compiler).
host_modules() {
    local modules="qtbase qtshadertools qtdeclarative qtquicktimeline qtquick3d qtscxml"
    if has_protobuf_host; then modules="$modules qtgrpc"; fi
    if has_remoteobjects; then modules="$modules qtremoteobjects"; fi
    if has_opcua; then modules="$modules qtopcua"; fi
    echo "$modules"
}

# How the host Qt is configured. Stage 1 takes only its tools (moc, rcc,
# uic, syncqt, qsb, qmlcachegen, qmltyperegistrar, ...) and their CMake
# packages, so what no tool needs is left out (QtNetwork stays: the tool repc
# of QtRemoteObjects needs its CMake package): the modules that only a
# program would link (SQL, Test, D-Bus, Print Support) and the
# Qt Quick Controls styles. A unity build (supported by Qt, built in Qt's CI)
# compiles several sources as one.
HOST_CONFIGURE="-release -unity-build -nomake examples -nomake tests
    -no-feature-xcb -no-feature-vulkan
    -no-feature-sql -no-feature-testlib -no-feature-dbus
    -no-feature-printsupport -no-feature-quick3d-assimp
    -no-feature-quickcontrols2-fusion -no-feature-quickcontrols2-imagine
    -no-feature-quickcontrols2-material -no-feature-quickcontrols2-universal
    -no-feature-quickcontrols2-fluentwinui3 -no-feature-quickcontrols2-macos
    -no-feature-quickcontrols2-ios -no-feature-quickcontrols2-windows"

qt_version() {
    local ver
    ver=$(sed -n 's/^ *set(QT_REPO_MODULE_VERSION "\(.*\)")$/\1/p' "$QT_SOURCE_DIR/qtbase/.cmake.conf" 2> /dev/null)
    [ -n "$ver" ] || die "$QT_SOURCE_DIR/qtbase/.cmake.conf has no version (run the sources step first)"
    echo "$ver"
}

# The state of the given modules of the sources as they are now, for a hash:
# each module's tree, with what is not committed yet. Fails when a module
# cannot be read.
modules_state() { # <module...>
    local m
    for m in "$@"; do
        # A QT_MODULE_DIRS copy without .git: git would answer for
        # qt6-for-zephyr, so its files are hashed.
        if [ ! -e "$QT_SOURCE_DIR/$m/.git" ]; then
            (cd "$QT_SOURCE_DIR/$m" && find . -type f ! -name .q6z-copy -print0 \
                | LC_ALL=C sort -z | xargs -0 sha1sum) || return 1
            continue
        fi
        git -C "$QT_SOURCE_DIR/$m" rev-parse "HEAD^{tree}" || return 1
        git -C "$QT_SOURCE_DIR/$m" diff HEAD
        git -C "$QT_SOURCE_DIR/$m" ls-files --others --exclude-standard
    done
}

# What the steps build, one line each: the settings that chose the sources,
# qt6-for-zephyr's commit, and per submodule that is there its commit (with
# "+<hash>" of what is not committed), or "copied <hash>" for a copy of
# QT_MODULE_DIRS.
sources_state() {
    local m state
    if [ $own_sources -eq 0 ]; then echo "QT_SOURCE_DIR=$QT_SOURCE_DIR"
    else echo "QT_BRANCH=$QT_BRANCH"
    fi
    echo "QT_MODULE_DIRS=${QT_MODULE_DIRS:-}"
    # "none" when there is no tree yet: it then differs from any record.
    state="$(git -C "$QT_SOURCE_DIR" rev-parse --short=12 HEAD 2> /dev/null)" || state=none
    echo "qt6-for-zephyr=$state"
    for m in $SUBMODULES; do
        [ -e "$QT_SOURCE_DIR/$m/.cmake.conf" ] || continue
        if [ ! -e "$QT_SOURCE_DIR/$m/.git" ]; then
            state="$(modules_state "$m")" || return 1
            echo "$m=copied $(echo "$state" | sha1sum | cut -c1-12)"
            continue
        fi
        state="$(git -C "$QT_SOURCE_DIR/$m" rev-parse --short=12 HEAD)" || return 1
        local changes
        changes="$(git -C "$QT_SOURCE_DIR/$m" diff HEAD; git -C "$QT_SOURCE_DIR/$m" ls-files --others --exclude-standard)"
        [ -z "$changes" ] || state="$state+$(echo "$changes" | sha1sum | cut -c1-12)"
        echo "$m=$state"
    done
}

# Before a step that builds or runs what the sources give: say what it
# builds, and stop when that is not what the last `sources` step of this
# Q6Z_WORK left, with the settings of this run. A step run without
# `sources` builds whatever an earlier run left in the tree (another
# branch, or an earlier QT_MODULE_DIRS copy), and its result was then read
# as one of this run's settings (2026-12-29: twice, a "before" run of a
# qtbase change and a threads run). A checkout of QT_MODULE_DIRS that
# changed after `sources` is not seen here: `sources` copies it.
guard_sources() { # <step>
    local now record="$Q6Z_WORK/sources.state"
    now="$(sources_state)" || die "$1: cannot read the sources in $QT_SOURCE_DIR (run the sources step)"
    # host-path prints only the directory on stdout, for QT_HOST_PATH=$(...).
    if [ "$1" = host-path ]; then say "$1: sources: $(echo "$now" | tr '\n' ' ')" >&2
    else say "$1: sources: $(echo "$now" | tr '\n' ' ')"
    fi
    [ "${ALLOW_CHANGED_SOURCES:-0}" = 1 ] && return
    [ -e "$record" ] || die "$1: no sources step has run in $Q6Z_WORK; run it first, or set ALLOW_CHANGED_SOURCES=1 to build the tree as it is"
    if [ "$now" != "$(cat "$record")" ]; then
        diff "$record" <(echo "$now") | sed -n 's/^< /  last sources step: /p; s/^> /  now:               /p' >&2
        die "$1: the sources or their settings differ from what the last sources step left; run it again, or set ALLOW_CHANGED_SOURCES=1 to build the tree as it is"
    fi
}

# The directory where builds of <name> are kept between runs: <variable>
# when it is set, else /opt/<name> when this machine lets us write there
# (the pool's image makes /opt/qt-host), else $Q6Z_WORK/<name>.
kept_root() { # <value of the variable> <name>
    if [ -n "$1" ]; then echo "$1"
    elif [ -w "/opt/$2" ] || mkdir "/opt/$2" 2> /dev/null; then echo "/opt/$2"
    else echo "$Q6Z_WORK/$2"
    fi
}

# Where the host Qt for the sources as they are now is kept: the version and
# a hash of the three modules' trees, with what is not committed yet.
host_qt_dir() {
    local ver key
    ver=$(qt_version) || exit 1
    key=$({ echo "$HOST_CONFIGURE"; modules_state $(host_modules) || exit 1; } | sha1sum | cut -c1-12) \
        || die "cannot read the sources of $(host_modules)"
    echo "$(kept_root "${QT_HOST_ROOT:-}" qt-host)/$ver-$key"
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
        touch "$QT_HOST_PATH/.used"
    fi
    export QT_HOST_PATH
}

# A Stage 1 install is kept between runs, like the host Qt, and built again
# only when something it is built from changed. It depends on the CPU, the
# toolchain and the features, not on the board: boards differ in Stage 2
# only. Its directory is named by a hash of all it is built from:
# - the settings the step gives the build script (the modules, WITH_*),
# - the build script and the other files of this repository it reads, which
#   hold the configure flags,
# - the toolchain, CMake and the host Qt (its tools generate code),
# - Zephyr (the scripts give Stage 1 its headers), with what is not
#   committed yet,
# - the top level of qt6-for-zephyr (its CMake files), and every module of
#   the checkout, with what is not committed yet. Every module, not only the
#   ones this Stage 1 builds: that list is the build script's, and a module
#   missing here would give a wrong PASS, while one too many only costs a
#   build.
# A build tree is about 30 to 40 GB, its install a few GB: the build tree is
# removed once installed.
stage1_dir() { # <target> <settings> <toolchain> <files of this repository...>
    local target="$1" settings="$2" toolchain="$3" ver key m modules=""
    shift 3
    ver=$(qt_version) || exit 1
    for m in $SUBMODULES; do
        [ -e "$QT_SOURCE_DIR/$m/.git" ] && modules="$modules $m"
    done
    # shellcheck disable=SC2086
    key=$({ echo "$settings"
            (cd "$LAYER" && find "$@" -type f | LC_ALL=C sort | xargs sha1sum) || exit 1
            echo "$toolchain"
            cmake --version | head -1
            echo "$QT_HOST_PATH"
            zephyr_state || exit 1
            git -C "$QT_SOURCE_DIR" ls-tree HEAD | grep -v '^160000 commit ' || exit 1
            git -C "$QT_SOURCE_DIR" diff HEAD --ignore-submodules=all
            modules_state $modules || exit 1; } | sha1sum | cut -c1-12) \
        || die "cannot read what Stage 1 for $target is built from"
    echo "$(kept_root "${QT_STAGE1_ROOT:-}" qt-stage1)/$target-$ver-$key"
}

# Zephyr as Stage 1 sees it: its commit and what is not committed yet.
zephyr_state() {
    git -C "$ZEPHYR_BASE" rev-parse "HEAD^{tree}" || return 1
    git -C "$ZEPHYR_BASE" diff HEAD
}

# The version line of the SDK's toolchain, for stage1_dir.
sdk_toolchain() { # <sdk>
    echo "$1: $(cat "$1/sdk_version" 2> /dev/null)"
}

# Kept host Qts and Stage 1 installs take a few GB each, and the cache would
# grow with each branch and each change. Before a build, drop the kept ones
# that this run has not used, the least recently used first, until the disk
# has the room the build needs. A run starts with the sources step; what is
# named here (what this build reads) is never dropped.
make_room() { # <GiB the build needs> <directories to keep...>
    local need="$1" free d dir keep oldest
    shift
    while :; do
        free=$(df -Pk "$Q6Z_WORK" | awk 'NR == 2 { print int($4 / 1048576) }')
        [ "$free" -lt "$need" ] || return 0
        oldest=""
        for d in "$(kept_root "${QT_HOST_ROOT:-}" qt-host)"/*/.done \
                 "$(kept_root "${QT_STAGE1_ROOT:-}" qt-stage1)"/*/.done; do
            [ -e "$d" ] || continue
            dir="$(dirname "$d")"
            for keep in "$@"; do [ "$dir" = "$keep" ] && continue 2; done
            [ -e "$dir/.used" ] || touch -r "$d" "$dir/.used"
            [ -e "$Q6Z_WORK/run-start" ] && [ "$dir/.used" -nt "$Q6Z_WORK/run-start" ] && continue
            # Only what is on the disk that needs the room.
            [ "$(stat -c %d "$dir")" = "$(stat -c %d "$Q6Z_WORK")" ] || continue
            if [ -z "$oldest" ] || [ "$dir/.used" -ot "$oldest/.used" ]; then oldest="$dir"; fi
        done
        if [ -z "$oldest" ]; then
            say "only $free GiB free, $need GiB wanted; nothing kept that this run has not used"
            return 0
        fi
        say "dropping $oldest (not used by this run) for room: $free GiB free, $need GiB wanted"
        rm -rf "$oldest"
    done
}

# The room each build needs on the disk, in GiB: its build tree and its
# install, with some to spare. A whole gate (all, threads, rt1170-link) of
# dev or 6.13 took at most 43 GiB more disk than before it (2026-12-28),
# with each build tree removed once installed; what it keeps is about 3 GB:
# host Qt 0.25, Stage 1 for native_sim 0.5, AArch64 0.44, RT1170 0.35,
# and the threads toolchain 1.6.
HOST_GIB=20
NATIVE_SIM_GIB=45
RT1170_GIB=35
THREADS_GIB=45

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
    # A run starts here: what it uses from now on is not dropped for room.
    touch "$Q6Z_WORK/run-start"
    if [ $own_sources -eq 0 ]; then
        sources_state > "$Q6Z_WORK/sources.state" || die "sources: cannot read $QT_SOURCE_DIR"
        say "sources: QT_SOURCE_DIR is given: $QT_SOURCE_DIR"
        return
    fi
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
    sources_state > "$Q6Z_WORK/sources.state" || die "sources: cannot read $QT_SOURCE_DIR"
    say "sources: qt6-for-zephyr $QT_BRANCH $(git -C "$QT_SOURCE_DIR" rev-parse --short HEAD), qtbase $(git -C "$QT_SOURCE_DIR/qtbase" rev-parse --short HEAD)$linked"
}

step_host() {
    if [ -n "${QT_HOST_PATH:-}" ]; then say "host: QT_HOST_PATH is given: $QT_HOST_PATH"; return; fi
    local dir hb="$Q6Z_WORK/host-build" rc=0
    dir="$(host_qt_dir)" || exit 1
    if [ -e "$dir/.done" ]; then say "host: there: $dir"; return; fi
    # A build tree of other sources (an earlier run) is not continued.
    if [ "$(cat "$hb/.for" 2> /dev/null)" != "$dir" ]; then
        rm -rf "$hb"
        make_room "$HOST_GIB"
        mkdir -p "$hb" "$(dirname "$dir")" || die "host: cannot make $hb"
        # QT_HOST_PATH in the environment would make this a cross build.
        # shellcheck disable=SC2086
        (cd "$hb" && env -u QT_HOST_PATH "$QT_SOURCE_DIR/configure" -prefix "$dir" \
            -submodules "$(host_modules | tr ' ' ',')" $HOST_CONFIGURE \
            > "$Q6Z_WORK/host-configure.log" 2>&1) || {
            tail -30 "$Q6Z_WORK/host-configure.log" >&2
            die "host: configure (log: $Q6Z_WORK/host-configure.log)"; }
        echo "$dir" > "$hb/.for"
    fi
    timeout "${BUILD_SLICE_SECS:-420}" cmake --build "$hb" --parallel "$(jobs_for_memory)" \
        > "$Q6Z_WORK/host-build.log" 2>&1 || rc=$?
    case $rc in
        0)   logged "$Q6Z_WORK/host-install.log" cmake --install "$hb"
             touch "$dir/.done" "$dir/.used"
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

# What the gate's Stage 1 (native_sim) is built with, and where it is kept.
native_sim_settings() {
    echo "QT_SUBMODULES=$(stage1_modules) WITH_NETWORK=$(with_network) WITH_XML=1 WITH_SQL=1"
}
native_sim_dir() {
    stage1_dir native-sim "$(native_sim_settings)" "$(gcc --version | head -1); $(g++ --version | head -1)" \
        build-qt-zephyr-native-sim.sh stage1-modules.sh
}

# The native_sim Stage 1 for these sources, for the steps that use it.
native_sim_prefix() {
    local dir
    dir="$(native_sim_dir)" || exit 1
    [ -e "$dir/.done" ] || die "no Stage 1 for these sources yet: run the configure and stage1 steps"
    touch "$dir/.used"
    echo "$dir"
}

# The configure, build and stage1 steps return at once when Stage 1 for these
# sources is kept already (stage1_dir).
step_configure() {
    host_qt
    local dir settings
    settings="$(native_sim_settings)"
    dir="$(native_sim_dir)" || exit 1
    if [ -e "$dir/.done" ]; then
        touch "$dir/.used"
        say "configure: not needed: Stage 1 for these sources is there: $dir"
        return
    fi
    # A build tree of other sources (an earlier run) is not continued.
    if [ "$(cat "$BUILD_DIR/.for" 2> /dev/null)" != "$dir" ]; then
        rm -rf "$BUILD_DIR"
        make_room "$NATIVE_SIM_GIB" "$QT_HOST_PATH"
    fi
    # shellcheck disable=SC2086
    logged "$Q6Z_WORK/configure.log" env $settings PREFIX="$dir" BUILD_DIR="$BUILD_DIR" CONFIGURE_ONLY=1 \
        bash "$LAYER/build-qt-zephyr-native-sim.sh"
    echo "$dir" > "$BUILD_DIR/.for"
    say "configure: ok (host Qt: $QT_HOST_PATH, install: $dir)"
}

# The native_sim Stage 1 directory when it still has to be built, after a
# check that the build tree is for it; nothing when it is there.
native_sim_to_build() {
    local dir
    dir="$(native_sim_dir)" || exit 1
    [ -e "$dir/.done" ] && return
    [ -f "$BUILD_DIR/build.ninja" ] && [ "$(cat "$BUILD_DIR/.for" 2> /dev/null)" = "$dir" ] \
        || die "run the configure step first"
    echo "$dir"
}

step_build() {
    host_qt
    local dir rc=0
    dir="$(native_sim_to_build)" || exit 1
    if [ -z "$dir" ]; then say "build: not needed: Stage 1 for these sources is there"; return; fi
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
    host_qt
    local dir
    dir="$(native_sim_to_build)" || exit 1
    if [ -z "$dir" ]; then
        dir="$(native_sim_prefix)" || exit 1
        say "stage1: there ($(find "$dir/lib" -maxdepth 1 -name '*.a' | wc -l) static libraries in $dir/lib)"
        return
    fi
    logged "$Q6Z_WORK/stage1.log" cmake --build "$BUILD_DIR" --parallel "$(nproc)"
    logged "$Q6Z_WORK/install.log" cmake --install "$BUILD_DIR"
    touch "$dir/.done" "$dir/.used"
    rm -rf "$BUILD_DIR"
    say "stage1: ok ($(find "$dir/lib" -maxdepth 1 -name '*.a' | wc -l) static libraries in $dir/lib)"
}

step_native_sim() {
    host_qt
    local prefix
    prefix="$(native_sim_prefix)" || exit 1
    rm -rf "$Q6Z_WORK/check"
    QT_ZEPHYR_PREFIX="$prefix" BUILD_DIR="$Q6Z_WORK/check" FAILED_DIR="$Q6Z_WORK/failed" bash "$HERE/check-native-sim.sh"
}

step_autotests() {
    host_qt
    local prefix
    prefix="$(native_sim_prefix)" || exit 1
    [ -e "$prefix/lib/libQt6Test.a" ] || die "autotests: no QtTest in $prefix"
    rm -rf "$Q6Z_WORK/autotests"
    QT_ZEPHYR_PREFIX="$prefix" BUILD_DIR="$Q6Z_WORK/autotests" bash "$HERE/check-autotests.sh"
}

# The toolchain with C11 threads, kept like the host Qt: under the host root,
# one per state of tools/toolchain-threads.
threads_toolchain() {
    local root key dir
    key=$(cd "$LAYER/tools/toolchain-threads" && find . -type f | sort | xargs sha1sum | sha1sum | cut -c1-12)
    root="$(kept_root "${QT_HOST_ROOT:-}" qt-host)"
    dir="$root/zephyr-sdk-c11-threads-$key"
    if [ ! -e "$dir/.done" ]; then
        mkdir -p "$root" || die "threads: cannot make $root"
        OUT="$dir" logged "$Q6Z_WORK/threads-toolchain.log" bash "$LAYER/tools/toolchain-threads/build.sh"
        rm -rf "$dir.build"
        touch "$dir/.done"
    fi
    touch "$dir/.used"
    echo "$dir"
}

# Build a Stage 1 into its kept directory (stage1_dir) unless it is there.
# The build script runs with PREFIX and BUILD_DIR set; its build tree is
# removed once it has installed.
build_kept_stage1() { # <dir> <GiB it needs> <log> <directory to keep> <command...>
    local dir="$1" need="$2" log="$3" keep="$4" tree="$Q6Z_WORK/stage1-build"
    shift 4
    if [ ! -e "$dir/.done" ]; then
        # Not continued: these scripts build and install in one go.
        rm -rf "$dir" "$tree"
        make_room "$need" "$QT_HOST_PATH" "$keep"
        PREFIX="$dir" BUILD_DIR="$tree" logged "$log" "$@"
        rm -rf "$tree"
        touch "$dir/.done"
    fi
    touch "$dir/.used"
}

step_threads() {
    # A branch the QThread support of the port was not picked to (6.8).
    if [ ! -e "$QT_SOURCE_DIR/qtbase/src/corelib/thread/qthread_zephyr.cpp" ]; then
        say "threads: not checked: this qtbase has no QThread for Zephyr (src/corelib/thread/qthread_zephyr.cpp)"
        return 0
    fi
    host_qt
    local sdk tp settings="WITH_THREADS=1 WITH_NETWORK=1 WITH_GL=0"
    : "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the Zephyr SDK 1.0.1}"
    # A build tree of the gate's Stage 1 left by a run that stopped: with Qt
    # Quick 3D it is about 35 GB, as the AArch64 one is, and both did not fit
    # on an 80 GB machine (2026-12-17).
    rm -rf "$BUILD_DIR"
    sdk="$(threads_toolchain)" || exit 1
    say "threads: toolchain $sdk"
    # The stock network modules come with QtNetwork, as in the gate's
    # Stage 1 (stage1_modules); check-qemu-network.sh runs their self-tests
    # with Zephyr's network stack and Qt's threads.
    local modules="qtbase;qtdeclarative;qtsvg;qtwebsockets;qthttpserver;qtmqtt"
    if has_coap; then modules="$modules;qtcoap"; fi
    if has_protobuf_host; then modules="$modules;qtgrpc"; fi
    if has_opcua && has_opcua_zephyr; then modules="$modules;qtopcua"; fi
    settings="$settings QT_SUBMODULES=$modules"
    tp="$(stage1_dir aarch64-threads "$settings" "$(sdk_toolchain "$sdk")" \
        build-qt-zephyr-rpi4.sh stage1-modules.sh stage1-net-shim tools/rpi4-pins.sh)" || exit 1
    # shellcheck disable=SC2086
    build_kept_stage1 "$tp" "$THREADS_GIB" "$Q6Z_WORK/threads-stage1.log" "$sdk" \
        env $settings ZEPHYR_SDK_INSTALL_DIR="$sdk" bash "$LAYER/build-qt-zephyr-rpi4.sh"
    say "threads: Stage 1 for AArch64 ok ($(find "$tp/lib" -maxdepth 1 -name '*.a' | wc -l) static libraries in $tp/lib)"
    rm -rf "$Q6Z_WORK/qemu" "$Q6Z_WORK/qemu-network"
    QT_ZEPHYR_PREFIX="$tp" ZEPHYR_SDK_INSTALL_DIR="$sdk" BUILD_DIR="$Q6Z_WORK/qemu" RUNS="${THREAD_RUNS:-10}" \
        bash "$HERE/check-qemu-threads.sh" || die "threads: QEMU (logs: $Q6Z_WORK/qemu)"
    QT_ZEPHYR_PREFIX="$tp" ZEPHYR_SDK_INSTALL_DIR="$sdk" BUILD_DIR="$Q6Z_WORK/qemu-network" RUNS="${NETWORK_RUNS:-3}" \
        bash "$HERE/check-qemu-network.sh" || die "threads: QEMU network (logs: $Q6Z_WORK/qemu-network)"
    rm -rf "$Q6Z_WORK/qemu" "$Q6Z_WORK/qemu-network"
}

step_rt1170_link() {
    # Before Stage 1, which takes most of an hour.
    PREREQUISITES_ONLY=1 bash "$HERE/check-rt1170-link.sh" || die "rt1170-link: Zephyr modules or Qt galleries missing"
    host_qt
    local rp settings="WITH_NETWORK=${WITH_NETWORK:-0}"
    : "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the Zephyr SDK 1.0.1}"
    # As in the threads step: the gate's Stage 1 tree (about 35 GB) and the
    # RT1170 one (about 28 GB) do not fit on an 80 GB machine together
    # (2026-12-27).
    rm -rf "$BUILD_DIR"
    rp="$(stage1_dir rt1170 "$settings" "$(sdk_toolchain "$ZEPHYR_SDK_INSTALL_DIR")" \
        build-qt-zephyr-rt1170.sh stage1-modules.sh stage1-net-shim)" || exit 1
    # shellcheck disable=SC2086
    build_kept_stage1 "$rp" "$RT1170_GIB" "$Q6Z_WORK/rt1170-stage1.log" "" \
        env $settings bash "$LAYER/build-qt-zephyr-rt1170.sh"
    say "rt1170-link: Stage 1 for the RT1170 ok ($(find "$rp/lib" -maxdepth 1 -name '*.a' | wc -l) static libraries in $rp/lib)"
    rm -rf "$Q6Z_WORK/rt1170"
    QT_ZEPHYR_PREFIX="$rp" BUILD_DIR="$Q6Z_WORK/rt1170" bash "$HERE/check-rt1170-link.sh" \
        || die "rt1170-link: (logs: $Q6Z_WORK/rt1170)"
}

case "${1:-all}" in
    host|host-path|configure|build|stage1|native-sim|threads|autotests|rt1170-link) guard_sources "$1" ;;
esac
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
