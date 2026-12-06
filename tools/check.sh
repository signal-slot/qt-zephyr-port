#!/bin/bash
# check.sh: the gate of this repository. A change passes when Qt builds for
# Zephyr's native_sim with it and examples/quick-min and examples/widgets-min
# draw what they should.
#
#   tools/check.sh            every step, in order
#   tools/check.sh <step>     one step: sources, configure, build, stage1,
#                             native-sim
#
# The steps exist because a full Stage 1 takes about 15 minutes on 8 cores,
# more than one command of an unattended agent may take. Each step is safe to
# run again: the build continues where it stopped.
#
#   sources     qt6-for-zephyr at QT_BRANCH with the submodules Stage 1 needs
#   configure   Stage 1 configure (build-qt-zephyr-native-sim.sh)
#   build       build for at most BUILD_SLICE_SECS, then stop without an
#               error. Run it as often as the machine needs (3 times on 8
#               cores); once the build is complete it returns at once.
#   stage1      build what is left, install
#   native-sim  Stage 2, run under Xvfb, compare pixels (check-native-sim.sh)
#
# Environment:
#   Q6Z_WORK       directory for sources, build trees and the install
#                  (required; it is outside this checkout so that nothing of
#                  it comes back with a change)
#   QT_BRANCH      branch or tag of qt6-for-zephyr to check against. The
#                  default is the work branch: the branch with the name of
#                  the newest Qt release (6.12.1). Also: a release tag
#                  such as v6.11.3, or dev
#   QT_SOURCE_DIR  use this qt6-for-zephyr checkout as it is; `sources` then
#                  does nothing
#   QT_MODULE_DIRS for a change in a Qt fork: "qtbase=/path/to/checkout", or
#                  several, separated by spaces. `sources` puts a symbolic
#                  link to each checkout in the place of that submodule, so
#                  the build sees the checkout as it is, with what is not
#                  committed yet.
#   QT_HOST_PATH   host Qt of the same version (default: what `qt-host-path`
#                  prints for the checkout; the VM image has that command)
#   ZEPHYR_BASE    Zephyr sources
#   BUILD_SLICE_SECS  how long one `build` step may run (default 420)

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${Q6Z_WORK:?set Q6Z_WORK to a directory for sources and build trees}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
QT_BRANCH="${QT_BRANCH:-}"
SUPER_URL=https://github.com/signal-slot/qt6-for-zephyr.git
SUBMODULES="qtbase qtdeclarative qtshadertools qtsvg"
mkdir -p "$Q6Z_WORK" || exit 2
own_sources=1
[ -n "${QT_SOURCE_DIR:-}" ] && own_sources=0
QT_SOURCE_DIR="${QT_SOURCE_DIR:-$Q6Z_WORK/src}"
BUILD_DIR="$Q6Z_WORK/build"
PREFIX="$Q6Z_WORK/prefix"
export QT_SOURCE_DIR ZEPHYR_BASE

say() { echo "check: $*"; }
die() { echo "check: FAIL: $*" >&2; exit 1; }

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

host_qt() {
    if [ -z "${QT_HOST_PATH:-}" ]; then
        command -v qt-host-path > /dev/null \
            || die "set QT_HOST_PATH to a host Qt of the checkout's version"
        QT_HOST_PATH="$(qt-host-path "$QT_SOURCE_DIR")" || exit 1
    fi
    export QT_HOST_PATH
}

step_sources() {
    if [ $own_sources -eq 0 ]; then say "sources: QT_SOURCE_DIR is given: $QT_SOURCE_DIR"; return; fi
    if [ -z "$QT_BRANCH" ]; then
        # Work lands on the branch with the name of the newest Qt release.
        QT_BRANCH="$(git ls-remote --heads "$SUPER_URL" \
            | sed -n 's#.*refs/heads/\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$#\1#p' | sort -V | tail -1)"
        [ -n "$QT_BRANCH" ] || die "sources: qt6-for-zephyr has no work branch (set QT_BRANCH)"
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
            # A link left by an earlier run with QT_MODULE_DIRS.
            [ -L "$QT_SOURCE_DIR/$m" ] && rm "$QT_SOURCE_DIR/$m"
            fetch="$fetch $m"
        fi
    done
    # shellcheck disable=SC2086
    [ -z "$fetch" ] || logged "$Q6Z_WORK/sources.log" git -C "$QT_SOURCE_DIR" submodule update --init --depth 1 $fetch
    for m in $SUBMODULES; do
        dir="$(module_dir "$m")"
        [ -n "$dir" ] || continue
        [ -f "$dir/.cmake.conf" ] || die "QT_MODULE_DIRS: $dir is not a checkout of $m"
        rm -rf "${QT_SOURCE_DIR:?}/$m" && ln -s "$(cd "$dir" && pwd)" "$QT_SOURCE_DIR/$m" \
            || die "QT_MODULE_DIRS: cannot link $m"
        linked="$linked, $m is $dir"
    done
    say "sources: qt6-for-zephyr $QT_BRANCH $(git -C "$QT_SOURCE_DIR" rev-parse --short HEAD), qtbase $(git -C "$QT_SOURCE_DIR/qtbase" rev-parse --short HEAD)$linked"
}

step_configure() {
    host_qt
    PREFIX="$PREFIX" BUILD_DIR="$BUILD_DIR" CONFIGURE_ONLY=1 \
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

case "${1:-all}" in
    sources)    step_sources ;;
    configure)  step_configure ;;
    build)      step_build ;;
    stage1)     step_stage1 ;;
    native-sim) step_native_sim ;;
    all)        step_sources && step_configure && step_stage1 && step_native_sim ;;
    *)          echo "usage: check.sh [sources|configure|build|stage1|native-sim]" >&2; exit 2 ;;
esac
