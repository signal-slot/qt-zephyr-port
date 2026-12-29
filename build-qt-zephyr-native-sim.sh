#!/bin/bash
# Stage 1 for Zephyr's native_sim (board native_sim/native/64): Qt as static
# archives for the simulator that runs Zephyr as a Linux process.
#
# native_sim is the first place to try a change: it needs no hardware and
# runs in a VM. It differs from the board scripts in three ways:
#
# - The compiler is the host's gcc, not the Zephyr SDK's. native_sim builds
#   the Zephyr side with the host compiler and links it into a host program.
# - The C library is the host's (Zephyr: CONFIG_EXTERNAL_LIBC, the default of
#   native_sim), so Qt sees glibc's headers. No stage1-shim directory is
#   needed: glibc has the <sys/*> headers that newlib and picolibc lack.
# - The code is -m64 -fPIC, as Zephyr compiles for this board (read from
#   compile_commands.json of a native_sim build, Zephyr 4.5.0). The board
#   scripts use -fno-pic.
#
# The display is not Qt's concern here: Zephyr's SDL display driver gives
# the same display API as a real panel, so the QPA plugin is built without
# its own SDL path (ZEPHYR_NATIVE_SIM=OFF), exactly as for a board.
#
# Environment: QT_SOURCE_DIR (required, the qt6-for-zephyr checkout),
# QT_HOST_PATH (a host Qt of the same version: moc, rcc, qsb, ...),
# ZEPHYR_BASE, PREFIX, BUILD_DIR, QT_SUBMODULES, CONFIGURE_ONLY (configure and
# stop), WITH_NETWORK (0 or 1, default 0: QtNetwork, FEATURE_network=ON),
# WITH_XML (0 or 1, default 0: QtXml), WITH_SQL (0 or 1, default 0: QtSql with
# the SQLite driver of qtbase, bundled SQLite, static).
#
# WITH_NETWORK=1 builds QtNetwork against glibc's socket headers, and the
# firmware calls glibc's sockets, not Zephyr's (CONFIG_POSIX_API=n on this
# board): it checks that QtNetwork and what needs it build and link, not
# Zephyr's network stack (tools/check-qemu-network.sh does that). QtSerialBus
# needs it for Modbus TCP only; a qtserialbus without its feature modbus-tcp
# requires Qt::Network.

set -e

QT_SOURCE_DIR="${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout to build}"
QT_SOURCE_DIR="$(cd "$QT_SOURCE_DIR" && pwd)"
PREFIX="${PREFIX:-${HOME}/qt-zephyr-native-sim}"
BUILD_DIR="${BUILD_DIR:-$QT_SOURCE_DIR/build-qt-zephyr-native-sim}"
ZEPHYR_BASE="${ZEPHYR_BASE:-${HOME}/org/zephyrproject/zephyrproject/zephyr}"
QT_HOST_PATH="${QT_HOST_PATH:-${HOME}/qt-x11-sim}"

GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'
info()  { echo -e "${GREEN}Info:${NC} $*"; }
error() { echo -e "${RED}Error:${NC} $*" >&2; exit 1; }

[ -f "$QT_SOURCE_DIR/qtbase/mkspecs/zephyr-native-sim-g++/qplatformdefs.h" ] \
    || error "QT_SOURCE_DIR ($QT_SOURCE_DIR) has no qtbase with the Zephyr port"
[ -d "$ZEPHYR_BASE/include/zephyr" ] \
    || error "Zephyr source headers not found under $ZEPHYR_BASE/include/zephyr"
[ -d "$QT_HOST_PATH" ] || error "QT_HOST_PATH (host Qt6 tools) not found at $QT_HOST_PATH"
[ "$(uname -m)" = "x86_64" ] \
    || error "native_sim/native/64 is built with the host compiler; this script expects an x86_64 host"

WITH_NETWORK="${WITH_NETWORK:-0}"
case "$WITH_NETWORK" in
    0|1) ;;
    *) error "WITH_NETWORK must be 0 or 1 (got '$WITH_NETWORK')" ;;
esac

WITH_XML="${WITH_XML:-0}"
case "$WITH_XML" in
    0|1) ;;
    *) error "WITH_XML must be 0 or 1 (got '$WITH_XML')" ;;
esac
WITH_SQL="${WITH_SQL:-0}"
case "$WITH_SQL" in
    0|1) ;;
    *) error "WITH_SQL must be 0 or 1 (got '$WITH_SQL')" ;;
esac
on_off() { [ "$1" = "1" ] && echo ON || echo OFF; }

mkdir -p "$BUILD_DIR/empty-find-root"

info "Configuring Qt6 for Zephyr native_sim (x86_64, host gcc)..."
info "  source:      $QT_SOURCE_DIR"

# The modules Stage 1 builds. Before Qt 6.11 a superbuild could not import a
# host tool (here qsb, from QT_HOST_PATH) for a module it did not build itself:
# its CMake packages were read with QT_NO_CREATE_TARGETS set, so Qt6::qsb did
# not exist and qtdeclarative built no Qt Quick at all (seen on 6.8). Upstream
# replaced that in 6.11 (2f9795aba2f). There, qtshadertools is built too.
QT_VERSION_OF_SOURCES="$(sed -n 's/^ *set(QT_REPO_MODULE_VERSION "\(.*\)")$/\1/p' "$QT_SOURCE_DIR/qtbase/.cmake.conf")"
STAGE1_SUBMODULES="qtbase;qtdeclarative;qtsvg"
case "$QT_VERSION_OF_SOURCES" in
    6.[0-9].*|6.10.*) STAGE1_SUBMODULES="$STAGE1_SUBMODULES;qtshadertools" ;;
esac
STAGE1_SUBMODULES="${QT_SUBMODULES:-$STAGE1_SUBMODULES}"
builds() { case ";$STAGE1_SUBMODULES;" in *";$1;"*) echo ON ;; *) echo OFF ;; esac; }
# BUILD_<module> for every module of QT_SOURCE_DIR: ON for those in
# STAGE1_SUBMODULES, OFF for the others. Qt's configure adds the
# dependencies of the modules it builds by itself, the optional ones
# ("recommends" in .gitmodules) too, unless BUILD_<dep> is OFF. That built
# modules nobody asked for, and some cannot build here: qtwebchannel
# recommends qtwebsockets, which needs QtNetwork, and without QtNetwork
# (tools/check.sh without WITH_NETWORK) the configure stopped
# (2026-12-29). Likewise qtdeclarative pulls qtshadertools, whose target
# libraries need libstdc++ threads that this build does not have; what
# qtdeclarative needs from it is the host qsb, from QT_HOST_PATH. A
# required dependency that is not in STAGE1_SUBMODULES now stops the
# configure with a message that names it, instead of being built.
# qtdeclarative and qtsvg are always ON (CMAKE_OPTS below).
[ -f "$QT_SOURCE_DIR/.gitmodules" ] || error "QT_SOURCE_DIR ($QT_SOURCE_DIR) has no .gitmodules"
BUILD_MODULE_OPTS=()
for m in $(sed -n 's/^\[submodule "\(.*\)"\]$/\1/p' "$QT_SOURCE_DIR/.gitmodules"); do
    case "$m" in qtdeclarative|qtsvg) continue ;; esac
    BUILD_MODULE_OPTS+=("-DBUILD_$m=$(builds "$m")")
done
info "  build:       $BUILD_DIR"
info "  prefix:      $PREFIX"
info "  ZEPHYR_BASE: $ZEPHYR_BASE"
info "  QT_HOST_PATH:$QT_HOST_PATH"

cat > "$BUILD_DIR/zephyr-native-sim-toolchain.cmake" <<EOF
set(CMAKE_SYSTEM_NAME Zephyr)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_SYSTEM_VERSION 1)

set(CMAKE_C_COMPILER   gcc)
set(CMAKE_CXX_COMPILER g++)

# What Zephyr passes for native_sim/native/64. -fPIC because the Zephyr side
# is linked into a host program that may be a PIE.
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_FLAGS_INIT   "-m64")
set(CMAKE_CXX_FLAGS_INIT "-m64")

# __ZEPHYR__ makes qsystemdetection.h pick Q_OS_ZEPHYR; Zephyr defines it in
# Stage 2. HB_NO_MT: Qt is built without threads (FEATURE_thread=OFF).
add_compile_definitions(
    __ZEPHYR__=1
    HB_NO_MT
)

# Nothing is linked into a program in Stage 1 (tools come from QT_HOST_PATH),
# and Zephyr's symbols only exist in Stage 2.
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
set(CMAKE_EXE_LINKER_FLAGS_INIT "-Wl,--unresolved-symbols=ignore-all")

set(ZEPHYR_BASE "$ZEPHYR_BASE")

# The compiler is the host's, so CMake would find the host's libraries
# (Wayland, X11, OpenSSL, ...) and Qt would enable features on them. A Zephyr
# program links none of them: look for libraries and headers only under an
# empty root. Qt's host tools are still found, through QT_HOST_PATH.
set(CMAKE_FIND_ROOT_PATH "$BUILD_DIR/empty-find-root")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)

# Qt's architecture test links and inspects a program; give the answer.
set(TEST_architecture_arch "x86_64" CACHE STRING "")
set(TEST_buildAbi "x86_64-little_endian-lp64" CACHE STRING "")
EOF

CMAKE_OPTS=(
    -DCMAKE_INSTALL_PREFIX="$PREFIX"
    -DCMAKE_TOOLCHAIN_FILE="${BUILD_DIR}/zephyr-native-sim-toolchain.cmake"
    -DCMAKE_BUILD_TYPE=Release
    -DBUILD_SHARED_LIBS=OFF
    # Static through BUILD_SHARED_LIBS alone, as configure -static does: Qt
    # derives FEATURE_static from it. Setting FEATURE_static as well stops
    # configure on Qt 6.8, whose alias check fails when an alias is given
    # (list(TRANSFORM REMOVE_DUPLICATES); upstream fixed it in 6ccee802a9a, not on 6.8).
    -DQT_HOST_PATH="$QT_HOST_PATH"
    # Stage 1 cross-build uses an AArch64-specific mkspec whose
    # qplatformdefs.h deliberately does NOT include <zephyr/kernel.h>
    # or <zephyr/posix/*>.  Those headers require Zephyr's Kconfig
    # autoconf.h / generated syscall stubs, which only exist inside
    # west build (Stage 2).
    -DQT_QMAKE_TARGET_MKSPEC=zephyr-native-sim-g++
    # Defer Zephyr-runtime-aware Qt code (corelib's qeventdispatcher_zephyr
    # and the qzephyr QPA plugin sources) to Stage 2.  See
    # qtbase/src/corelib/CMakeLists.txt:1465 for the condition.
    -DQT_DEFER_ZEPHYR_RUNTIME=ON

    # Scope: Core + Gui + Widgets (QApplication + QTabWidget +
    # QPushButton + ... for the Qt-official Widgets Gallery demo).
    -DFEATURE_gui=ON
    -DFEATURE_widgets=ON
    # PrintSupport ships moc-generated code that references a private
    # QPrintDialogPrivate but the corresponding cpp is not compiled in
    # the bare-build configuration -- we don't need printing on an MCU.
    -DFEATURE_printsupport=OFF

    # FreeType: needed for any text rendering on the qzephyr backing
    # store (no system font server on the MCU).  Use the bundled copy
    # that ships inside qtbase rather than the nonexistent system one.
    -DFEATURE_freetype=ON
    -DFEATURE_system_freetype=OFF
    # HarfBuzz: complex-script shaping the gallery / qmlsample examples
    # need on the host build too -- use the bundled fork.
    -DFEATURE_harfbuzz=ON
    -DFEATURE_system_harfbuzz=OFF
    # PNG: bundle for QImage::load() in the demos.  zlib is already
    # bundled by qtbase.
    -DFEATURE_png=ON
    -DFEATURE_system_png=OFF

    # Disable features that need OS/host services we don't have on Zephyr.
    # QtConcurrent: off. Qt's QThreadPool without threads does not run a
    # task in the calling thread: it queues the task on the event loop, so
    # a blocking call (result(), waitForFinished(), blockingMap()) of
    # QtConcurrent waits for a task that only the waiting thread could run.
    # QtConcurrent is for threads, which are checked on QEMU (tools/check.sh
    # threads), not here: QMutex and QWaitCondition call pthread, which is
    # Zephyr's POSIX layer on a board but glibc here, and a glibc lock that
    # blocks stops the simulator, which has one running thread.
    -DFEATURE_concurrent=OFF
    -DFEATURE_dbus=OFF
    -DFEATURE_dlopen=OFF
    -DFEATURE_eventfd=OFF
    -DFEATURE_filesystemwatcher=OFF
    -DFEATURE_fontconfig=OFF
    -DFEATURE_future=OFF
    -DFEATURE_glib=OFF
    -DFEATURE_icu=OFF
    -DFEATURE_jpeg=ON
    # qtimageformats (an optional dependency of qtdeclarative, built when it is
    # checked out) builds the TIFF
    # plugin, but its libtiff OS layer (tif_unix.c) is only compiled when
    # CMake's UNIX is true, which it is not under CMAKE_SYSTEM_NAME=Zephyr;
    # linking then fails with undefined _TIFFmalloc / _TIFFmemcpy / ...
    -DFEATURE_tiff=OFF
    -DFEATURE_library=OFF
    # QtNetwork: WITH_NETWORK, on glibc's sockets (see the top).
    -DFEATURE_network=$([ "$WITH_NETWORK" = "1" ] && echo ON || echo OFF)
    # OpenGL / EGL: GL_OPTS above (off, or YakoGL's headers with WITH_GL=1).
    -DFEATURE_opengl=OFF
    -DFEATURE_opengles2=OFF
    -DFEATURE_opengles3=OFF
    -DFEATURE_egl=OFF
    -DINPUT_opengl=no
    # (Matters only if EGL is turned on.)  With EGL found Qt auto-enables its Unix EGL platform plugins (eglfs,
    # minimalegl), which need the generic Unix font database / event
    # dispatcher Qt does not build on Zephyr.  The qzephyr plugin is the
    # only platform here.
    -DFEATURE_eglfs=OFF
    -DFEATURE_vulkan=OFF
    # quick_vectorimage compiles SVG resources to QML at build-time via
    # the svgtoqml host tool.  Our host Qt install does not build that
    # tool, and the regular QImage / QSvgRenderer path is enough for
    # demos like coffee that just <Image source="*.svg"/> their assets.
    -DFEATURE_quick_vectorimage=OFF
    # The V4 JS engine's JIT (qtdeclarative/src/3rdparty/masm/) requires
    # mprotect + sysconf(_SC_PAGESIZE), neither of which is available
    # under Zephyr's POSIX subset.  Disable the JIT and run the QML
    # bytecode interpreter only -- plenty fast for embedded UIs.
    -DFEATURE_qml_jit=OFF
    # The QML network loader needs QNetworkAccessManager (qtbase
    # FEATURE_network is OFF unless WITH_NETWORK=1), so cut it from QML too;
    # it stays off with WITH_NETWORK=1, where it has not been tried.  Apps
    # that ship their own qrc:/ resources do not need the network path.
    -DFEATURE_qml_network=OFF
    -DFEATURE_openssl=OFF
    -DFEATURE_pch=OFF
    -DFEATURE_pkg_config=OFF
    -DFEATURE_process=OFF
    -DFEATURE_processenvironment=OFF
    -DFEATURE_sharedmemory=OFF
    # QtSql: WITH_SQL. Only the SQLite driver, with qtbase's own SQLite: the
    # other drivers need client libraries of a database server.
    -DFEATURE_sql=$(on_off "$WITH_SQL")
    -DFEATURE_sql_sqlite=$(on_off "$WITH_SQL")
    -DFEATURE_system_sqlite=OFF
    -DFEATURE_sql_psql=OFF
    -DFEATURE_sql_mysql=OFF
    -DFEATURE_sql_odbc=OFF
    -DFEATURE_sql_oci=OFF
    -DFEATURE_sql_db2=OFF
    -DFEATURE_sql_ibase=OFF
    -DFEATURE_sql_mimer=OFF
    -DFEATURE_system_doubleconversion=OFF
    -DFEATURE_systemsemaphore=OFF
    # QtTest: Qt's own autotests run on native_sim (tools/check-autotests.sh).
    # A test program only links it when it asks for Qt::Test.
    -DFEATURE_testlib=ON
    -DFEATURE_thread=OFF
    # QtXml: WITH_XML.
    -DFEATURE_xml=$(on_off "$WITH_XML")
    -DFEATURE_zstd=OFF

    # Qt's compile-test feature detection misjudges glibc/Linux-only
    # features because newlib's headers declare the function prototype
    # (gated on _GNU_SOURCE) without providing the implementation.  The
    # compile test passes, FEATURE_xxx is set ON, then the real build
    # references the undefined function.  Explicitly OFF for everything
    # that's GNU-extension / Linux-only and would never link against
    # newlib's bare-metal libc anyway.
    -DFEATURE_dup3=OFF
    -DFEATURE_accept4=OFF
    -DFEATURE_copy_file_range=OFF
    -DFEATURE_futimens=OFF
    -DFEATURE_getauxval=OFF
    -DFEATURE_getentropy=OFF
    -DFEATURE_inotify=OFF
    -DFEATURE_linkat=OFF
    -DFEATURE_memmem=OFF
    -DFEATURE_memrchr=OFF
    -DFEATURE_ppoll=OFF
    -DFEATURE_pollts=OFF
    -DFEATURE_pthread_clockjoin=OFF
    -DFEATURE_pthread_condattr_setclock=OFF
    -DFEATURE_pthread_timedjoin=OFF
    -DFEATURE_cxa_thread_atexit=OFF
    -DFEATURE_cxa_thread_atexit_impl=OFF
    -DFEATURE_dladdr=OFF

    # qtbase: Core + Gui + Widgets statics.
    # qtdeclarative: QtQml + QtQuick + Quick Controls 2.  Includes the
    # software scene-graph adaptation we need (no GPU on this board).
    # qtsvg: QSvgPlugin (image format) + the QtSvg module for vector
    # cup/icon resources used by demos like coffee.
    #
    # NOTE: qtshadertools is intentionally NOT included here -- not
    # because it can't compile for Zephyr (the qtshadertools submodule
    # carries a patch that makes glslang's OSdependent build on
    # Zephyr via its Unix backend), but because, in the RT1170 build this
    # comment comes from, the firmware runs QtQuick's software scene-graph
    # adaptation (QPainter, no precompiled .qsb shaders at run time) and
    # never invokes the qsb / shader-pipeline code.  That reason does not
    # describe a GL build (CONFIG_QT_OPENGL=y: the GLES2 RHI with
    # precompiled .qsb shaders; read from the board settings, not run);
    # see #33.
    # qtdeclarative's *build* step does need qsb to pre-compile shaders that get
    # embedded in libQt6Quick.a's QRC, but that runs on the host via
    # QT_HOST_PATH/bin/qsb -- no need to cross-build a target qsb.
    # QT_SUBMODULES (env) extends the set: Qt Quick 3D needs
    # "qtbase;qtdeclarative;qtsvg;qtshadertools;qtquicktimeline;qtquick3d"
    # (Quick 3D links QtShaderTools for its runtime material shader
    # generation, so the target-side library is built then; see the
    # BUILD_qtshadertools note below).
    "-DQT_BUILD_SUBMODULES=$STAGE1_SUBMODULES"
    # Explicitly force these submodules ON.  An earlier Tier 2 build
    # configured this tree with -DBUILD_qtdeclarative=OFF and the cache
    # still carries it as UNINITIALIZED=OFF, which makes
    # qt5/CMakeLists.txt:71 skip the submodule dependency check.
    -DBUILD_qtdeclarative=ON
    -DBUILD_qtsvg=ON
    # Every other module: BUILD_<module> from STAGE1_SUBMODULES (see
    # BUILD_MODULE_OPTS above), so Qt builds no module it was not asked for.
    "${BUILD_MODULE_OPTS[@]}"
    # Qt Quick 3D on the target: no assimp asset importer (a host tooling
    # step; balsam converts assets on the host) and no OpenXR. Both are
    # large and thread-based; the runtime renderer needs neither.
    -DFEATURE_quick3d_assimp=OFF
    -DFEATURE_quick3dxr_openxr=OFF
    # Do NOT build target-side host tools (qml runtime, qmlscene, qml-
    # easing, etc.) -- they are huge Qt apps in their own right and the
    # default Cortex-M7 linker script obviously cannot fit a 20+ MB
    # executable into flash.  Stage 2 only consumes the static
    # libQt6Qml.a / libQt6Quick.a archives, not the qml binary.
    -DQT_BUILD_TOOLS_BY_DEFAULT=OFF
    # Cross-build: the host has SDL2 installed (for the X11 sim plugin)
    # but we don't want QZEPHYR_WITH_SDL baked into libqzephyr.a for the
    # embedded target -- otherwise flush()'s non-SDL Zephyr branch
    # becomes dead code.
    -DZEPHYR_NATIVE_SIM=OFF
    -DQT_BUILD_EXAMPLES=OFF
    -DQT_BUILD_TESTS=OFF
)

info "Running CMake configure..."
cmake -G Ninja -S "$QT_SOURCE_DIR" -B "$BUILD_DIR" "${CMAKE_OPTS[@]}"

# CONFIGURE_ONLY=1: stop here. tools/check.sh then builds in parts, each
# short enough for one command of an unattended agent.
if [ -n "${CONFIGURE_ONLY:-}" ]; then
    info "Configured $BUILD_DIR (CONFIGURE_ONLY is set: no build, no install)."
    exit 0
fi

info "Building..."
cmake --build "$BUILD_DIR" --parallel "$(nproc)"

info "Installing to $PREFIX..."
cmake --install "$BUILD_DIR"

info "Done.  Qt6 (native_sim x86_64 static libs) installed under $PREFIX/lib."
