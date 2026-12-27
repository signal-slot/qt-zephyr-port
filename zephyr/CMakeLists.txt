# Qt 6 on Zephyr -- module CMakeLists.
#
# Zephyr invokes this when CONFIG_QT=y.  Pulls in every per-app shim
# that used to be copy-pasted into each examples/zephyr-rt1170-*/
# directory: the qzephyr QPA plugin's static archive, the Stage 2
# Zephyr-runtime TUs (display + touch bridges, event-dispatcher
# factory), the libc stubs that need <zephyr/kernel.h>, the embedded
# Roboto-Regular TTF, and the static QML plugins demos.coffee /
# Widgets Gallery / qmlsample all need.
#
# User-side overhead reduces to: drop the example into a workspace,
# point west at it, run `west build`.

# Drivers that do not depend on Qt (see the Kconfig after `endif # QT`).
if(CONFIG_INPUT_RPI_FW_TOUCH)
    zephyr_library_named(qt_zephyr_port_drivers)
    zephyr_library_sources(${CMAKE_CURRENT_LIST_DIR}/../drivers/input/input_rpi_fw_touch.c)
endif()

if(NOT CONFIG_QT)
    return()
endif()

# Make `include(QtZephyrApp)` resolvable from the user wrapper.
list(APPEND CMAKE_MODULE_PATH "${CMAKE_CURRENT_LIST_DIR}/../cmake")
set(CMAKE_MODULE_PATH "${CMAKE_MODULE_PATH}" CACHE STRING "" FORCE)

if(NOT DEFINED ENV{QT_ZEPHYR_PREFIX})
    message(FATAL_ERROR
        "CONFIG_QT=y but QT_ZEPHYR_PREFIX is not set; point it at the "
        "Stage 1 cross-build install (e.g. $HOME/qt-zephyr-rt1170).")
endif()
set(QT_ZEPHYR_PREFIX "$ENV{QT_ZEPHYR_PREFIX}" CACHE PATH "Qt 6 install root")

# Stage 1 was compiled with the toolchain's <stdint.h>; with Zephyr's
# (CONFIG_ENFORCE_ZEPHYR_STDINT) the C++ names of Qt functions that take
# int64_t or int32_t, std::chrono durations among them, differ between Qt and
# the application. The module Kconfig turns the option off; this catches a
# configuration that turns it back on.
if(CONFIG_ENFORCE_ZEPHYR_STDINT)
    message(FATAL_ERROR
        "qt-zephyr-port: CONFIG_ENFORCE_ZEPHYR_STDINT=y gives the application "
        "other int64_t/int32_t types than the Qt archives were built with, so "
        "calls such as QTimer::singleShot(std::chrono::...) do not link. Remove "
        "it from the configuration (Qt builds default to n).")
endif()

# Enum sizes: Qt, Zephyr and the toolchain's prebuilt C and C++
# libraries all use the compiler's default. Do not add -fno-short-enums
# here: on 32-bit ARM the default is short enums, picolibc and libstdc++
# of the Zephyr SDK were built with them, and NXP's HAL relies on them.
# A Stage 1 built with -fno-short-enums (before qtbase-for-zephyr's
# "QJsonValue::Type : int") does not match: code that includes
# qjsonvalue.h stops at its static_assert, other code does not notice.
# Build Stage 1 again.

# Both Stage 1 deferred TUs and QML cache loaders carry Q_OBJECT.
set_target_properties(app PROPERTIES AUTOMOC ON)

# The Qt sources Stage 1 was built from (a qt6-for-zephyr checkout). This
# module is a repository of its own, so the checkout is named, not found by
# a relative path: QT_SOURCE_DIR as a CMake variable (-DQT_SOURCE_DIR=...) or
# in the environment. It is cached, so a later reconfigure does not depend on
# the environment of that shell.
set(QT_SOURCE_DIR "$ENV{QT_SOURCE_DIR}" CACHE PATH "The qt6-for-zephyr checkout Stage 1 was built from")
if(NOT EXISTS "${QT_SOURCE_DIR}/qtbase/src/corelib/kernel/qeventdispatcher_zephyr.cpp")
    message(FATAL_ERROR
        "qt-zephyr-port: QT_SOURCE_DIR ('${QT_SOURCE_DIR}') is not a qt6-for-zephyr "
        "checkout with qtbase: set it (CMake variable or environment) to the Qt "
        "sources QT_ZEPHYR_PREFIX was built from.")
endif()
set(QT_QTBASE_SOURCE "${QT_SOURCE_DIR}/qtbase")

# Core-only glue: the event dispatcher is required whenever Qt is in
# use (CONFIG_QT=y), regardless of GUI / input choices.  Stage 2
# builds qeventdispatcher_zephyr.cpp inside the Zephyr app so it can
# include <zephyr/kernel.h>.
target_sources(app PRIVATE
    "${QT_QTBASE_SOURCE}/src/corelib/kernel/qeventdispatcher_zephyr.cpp"
)

# QEventDispatcherZephyr's Q_OBJECT lives in qeventdispatcher_zephyr_p.h, and
# the moc of that header carries the metaobject AND the dispatcher's vtable.
# qtbase's own AUTOMOC would produce it, but this TU is deferred to the Stage-2
# Zephyr app build (QT_DEFER_ZEPHYR_RUNTIME=ON) and the `app` target's AUTOMOC
# is disabled there ("no valid Qt version"), so generate it here.
#
# The upstream idiom is for the .cpp to end with #include "moc_..._p.cpp",
# with the moc on the include path.  qtbase-for-zephyr's
# qeventdispatcher_zephyr.cpp has that line since 117ef730 ("emit
# QEventDispatcherZephyr vtable via moc include"); before it the moc had to be
# a translation unit of its own (6b30e797 here).  Both fixes met when qtbase's
# 6.11.0 line was merged with its zephyr branch, and compiling the moc twice is
# a link error (multiple definition of QEventDispatcherZephyr::metaObject and
# friends).  So the moc is always generated and put on the include path, and
# compiled on its own only when the .cpp does not include it.  Without the moc
# in the build at all the vtable is undefined.  The link stops at it now; when
# the Cortex-M link ignored unresolved symbols, the firmware faulted on the
# first virtual call instead (wakeUp() from QCoreApplication::postEvent).
# Only directories that are set go into the hints: an empty QT_HOST_PATH
# (it is often given as an environment variable only) would make "/libexec" and
# "/bin" the first hints, and a Qt 5 moc in /bin was found before the real one.
set(_qz_moc_hints)
foreach(_qz_qt_dir "${QT_HOST_PATH}" "$ENV{QT_HOST_PATH}" "${QT_ZEPHYR_PREFIX}")
    if(_qz_qt_dir)
        list(APPEND _qz_moc_hints "${_qz_qt_dir}/libexec" "${_qz_qt_dir}/bin")
    endif()
endforeach()
find_program(QZ_MOC NAMES moc
    HINTS ${_qz_moc_hints}
          /usr/lib64/qt6/libexec /usr/lib/qt6/libexec /usr/lib/qt6/bin)
if(NOT QZ_MOC)
    message(FATAL_ERROR "qt-zephyr-port: a host 'moc' is required to build "
        "qeventdispatcher_zephyr_p.h but none was found.")
endif()
set(_qz_disp_hdr "${QT_QTBASE_SOURCE}/src/corelib/kernel/qeventdispatcher_zephyr_p.h")
set(_qz_moc_dir "${CMAKE_CURRENT_BINARY_DIR}/qz_moc")
file(MAKE_DIRECTORY "${_qz_moc_dir}")
# Generate at configure time (re-runs on reconfigure, e.g. header mtime change).
execute_process(
    COMMAND "${QZ_MOC}" "${_qz_disp_hdr}"
            -o "${_qz_moc_dir}/moc_qeventdispatcher_zephyr_p.cpp"
    RESULT_VARIABLE _qz_moc_rc)
if(NOT _qz_moc_rc EQUAL 0)
    message(FATAL_ERROR "qt-zephyr-port: moc failed (${_qz_moc_rc}) for "
        "${_qz_disp_hdr}")
endif()
target_include_directories(app PRIVATE "${_qz_moc_dir}")
file(STRINGS "${QT_QTBASE_SOURCE}/src/corelib/kernel/qeventdispatcher_zephyr.cpp"
     _qz_moc_included REGEX "^#include \"moc_qeventdispatcher_zephyr_p\\.cpp\"")
if(NOT _qz_moc_included)
    target_sources(app PRIVATE "${_qz_moc_dir}/moc_qeventdispatcher_zephyr_p.cpp")
endif()

# Threads (CONFIG_QT_THREAD, Kconfig): the Qt of QT_ZEPHYR_PREFIX and the
# configuration must agree, or QThread is missing or Qt's mutexes run without
# the POSIX objects behind them.
file(STRINGS "${QT_ZEPHYR_PREFIX}/include/QtCore/qconfig.h" _qz_thread_feature
     REGEX "^#define QT_FEATURE_thread 1")
if(_qz_thread_feature AND NOT CONFIG_QT_THREAD)
    message(FATAL_ERROR "qt-zephyr-port: ${QT_ZEPHYR_PREFIX} was built with "
        "FEATURE_thread=ON; set CONFIG_QT_THREAD=y.")
elseif(CONFIG_QT_THREAD AND NOT _qz_thread_feature)
    message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_THREAD=y, but ${QT_ZEPHYR_PREFIX} "
        "was built without threads (build-qt-zephyr-rpi4.sh: WITH_THREADS=1).")
endif()
if(CONFIG_QT_THREAD)
    # The Kconfig raises both pools to 128; an application may lower them.
    foreach(_qz_pool CONFIG_MAX_PTHREAD_COND_COUNT CONFIG_MAX_PTHREAD_MUTEX_COUNT)
        if(${_qz_pool} LESS 64)
            message(FATAL_ERROR "qt-zephyr-port: ${_qz_pool}=${${_qz_pool}} is too "
                "small for a Qt with threads (QReadWriteLock alone takes 32 "
                "condition variables and 16 mutexes); use 64 or more.")
        endif()
    endforeach()
    # QThread on k_threads needs <zephyr/kernel.h>, so it is built here, like
    # the event dispatcher. Stage 1 compiled QMutex against stand-ins for
    # <pthread.h> and <semaphore.h>; the ABI check compares them with this
    # Zephyr's.
    target_sources(app PRIVATE
        "${QT_QTBASE_SOURCE}/src/corelib/thread/qthread_zephyr.cpp"
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_thread_abi_check.c"
    )
    # QWaitCondition on k_mutex and k_condvar, built here for the same
    # reason. Zephyr's POSIX mutexes and condition variables come from fixed
    # pools, and Qt makes two QWaitConditions per QFuture: on the POSIX ones
    # (qwaitcondition_unix.cpp) a few hundred futures used the pools up. A
    # qtbase without this file has the Unix one in Stage 1.
    if(EXISTS "${QT_QTBASE_SOURCE}/src/corelib/thread/qwaitcondition_zephyr.cpp")
        target_sources(app PRIVATE
            "${QT_QTBASE_SOURCE}/src/corelib/thread/qwaitcondition_zephyr.cpp")
    endif()
    # libstdc++ on C11 threads includes Zephyr's <threads.h>, which is
    # written for C: g++ has no _Noreturn, and its `#define thread_local
    # _Thread_local` (C++ has the keyword, not a macro) breaks every later
    # thread_local, picolibc's errno among them. Defining thread_local as
    # itself keeps the header from defining it.
    zephyr_compile_options(
        "$<$<COMPILE_LANGUAGE:CXX>:-D_Noreturn=__attribute__((__noreturn__))>"
        "$<$<COMPILE_LANGUAGE:CXX>:-Dthread_local=thread_local>"
    )
endif()

# Idle keep-alive thread (src/qzephyr_keepalive.c): prevents the silent
# idle/SysTick clock-gating hang seen on long GUI soaks (collidingmice).
# Force-linked with -u because the TU's only symbols are a K_THREAD_DEFINE
# registration the linker would otherwise drop as unreferenced.
if(CONFIG_QT_GUI)
    target_sources(app PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_keepalive.c"
    )
    target_link_options(app PRIVATE "-Wl,-u,qz_keepalive_link_anchor")
endif()

# Zephyr calls main() with no arguments; give the Qt application's
# main(int, char **) a real argc/argv (see src/qzephyr_main_wrap.c).
target_sources(app PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_main_wrap.c")
# Weak libc fallbacks (fopen64/fseeko64/ftello64/chdir/getpwnam) for Qt code
# that is linked but not used meaningfully on the target: the Quick 3D asset
# importer plugin and QFileDialog. See the file for why the link needs them.
target_sources(app PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_libc_compat.c")
# Qt's monotonic clock is Zephyr's (see src/qzephyr_clock.c): QElapsedTimer
# and QTimer must read one clock, which they do not on native_sim otherwise.
target_sources(app PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_clock.c")
zephyr_link_libraries("-Wl,--wrap=main")

if(CONFIG_QT_RESET_ON_FATAL)
    target_sources(app PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_fatal_reset.c")
endif()

# The event-dispatcher factory the qzephyr QPA calls through its weak
# hook (it cannot `new QEventDispatcherZephyr` itself: the class header
# includes <zephyr/kernel.h>).  Needed by every QGuiApplication.
target_sources(app PRIVATE
    "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_dispatcher_glue.cpp"
)
# The glue includes the dispatcher's private header, which is not installed
# (the dispatcher is deferred to Stage 2). Only this file sees the directory:
# on the include path of all of `app` its headers would be found by bare name.
# TARGET_DIRECTORY: a source property is read in the directory of the target,
# and `app` is created by the application, not here.
set_property(SOURCE "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_dispatcher_glue.cpp"
    TARGET_DIRECTORY app
    APPEND PROPERTY INCLUDE_DIRECTORIES "${QT_QTBASE_SOURCE}/src/corelib/kernel")

# QPA plugin import + display-side glue (QZephyrScreen format / size,
# QPainter frame output, and with CONFIG_QT_OPENGL the scan-out buffers
# the GPU renders into).  Only relevant when QtGui is in use; a
# Core-only firmware needs neither a platform integration nor a display.
if(CONFIG_QT_GUI)
    target_sources(app PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_plugin_import.cpp"
    )
    if(CONFIG_QT_DISPLAY_ZEPHYR_API)
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_display_zephyr.cpp"
        )
    elseif(CONFIG_QT_DISPLAY_AM62P_DSS)
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_display_dss.cpp"
        )
        if(CONFIG_QT_DEBUG_LOG AND DEFINED ZEPHYR_YAKOGL_MODULE_DIR)
            # the backend's debug option lives in a private YakoGL header
            target_include_directories(app PRIVATE "${ZEPHYR_YAKOGL_MODULE_DIR}/src/pvr")
        endif()
    elseif(CONFIG_QT_DISPLAY_RPI4_V3D)
        # The property mailbox code of YakoGL's Pi 4 board layer (not the
        # board layer: it carries a watchdog that resets the board).
        if(NOT DEFINED ZEPHYR_YAKOGL_MODULE_DIR)
            message(FATAL_ERROR
                "CONFIG_QT_DISPLAY_RPI4_V3D=y needs YakoGL on ZEPHYR_EXTRA_MODULES "
                "(it supplies rpi_mbox.c and the V3D).")
        endif()
        set(_qz_rpi4_board "${ZEPHYR_YAKOGL_MODULE_DIR}/driver/zephyr/lib/board/rpi4")
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_display_rpi4_v3d.cpp"
            "${_qz_rpi4_board}/rpi_mbox.c"
        )
        target_include_directories(app PRIVATE
            "${_qz_rpi4_board}"
            "${ZEPHYR_YAKOGL_MODULE_DIR}/src/osal"
        )
        if(CONFIG_QT_RPI4_BOUNDED_RUN)
            # The board layer's PM watchdog alone, with this module's bound
            # (rpi_wdog.h takes RPI_WDOG_HOLD_S from the compiler).
            target_sources(app PRIVATE
                "${_qz_rpi4_board}/rpi_wdog.c"
                "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_rpi4_bounded_run.c"
            )
            target_include_directories(app PRIVATE
                "${ZEPHYR_YAKOGL_MODULE_DIR}/driver/zephyr/lib/board/common"
            )
            # Source file properties belong to a directory: TARGET_DIRECTORY
            # puts this one where app is defined, or app's compile of
            # rpi_wdog.c never sees it (the image then said "~60 s", the
            # header's default of 50 s plus one arm).
            set_source_files_properties("${_qz_rpi4_board}/rpi_wdog.c" TARGET_DIRECTORY app PROPERTIES
                COMPILE_DEFINITIONS "RPI_WDOG_HOLD_S=${CONFIG_QT_RPI4_BOUNDED_RUN_SECONDS}")
        endif()
        if(CONFIG_QT_FBDUMP)
            target_sources(app PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_fbdump.cpp")
        endif()
    elseif(CONFIG_QT_DISPLAY_IMX8MP)
        # imx8mp_display.h comes from YakoGL's driver module, which puts
        # driver/src/display on the include path when it builds the display
        # library (CONFIG_YAKOGL_DRV_DISPLAY_IMX8MP).
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_display_imx8mp.cpp"
        )
    endif()
endif()

# OpenGL ES 2.0 through YakoGL.  Stage 1 must have been built against
# YakoGL's headers (build-qt-zephyr-am62p.sh leaves its stand-in GL SDK
# under the prefix as the marker); the GL entry points themselves come
# from YakoGL's Zephyr module (CONFIG_YAKOGL), which Zephyr links whole.
if(CONFIG_QT_OPENGL)
    if(NOT EXISTS "${QT_ZEPHYR_PREFIX}/yakogl-sdk/lib/libEGL.a")
        message(FATAL_ERROR
            "CONFIG_QT_OPENGL=y but ${QT_ZEPHYR_PREFIX} was not built with "
            "OpenGL ES support (no yakogl-sdk/ under the prefix): run "
            "build-qt-zephyr-am62p.sh, or build-qt-zephyr-rpi4.sh with "
            "WITH_GL=1, or point QT_ZEPHYR_PREFIX at its install.")
    endif()
    if(NOT CONFIG_QT_DISPLAY_AM62P_DSS AND NOT CONFIG_QT_DISPLAY_IMX8MP
       AND NOT CONFIG_QT_DISPLAY_RPI4_V3D)
        message(FATAL_ERROR
            "CONFIG_QT_OPENGL=y needs a display glue that provides scan-out "
            "buffers (CONFIG_QT_DISPLAY_AM62P_DSS, CONFIG_QT_DISPLAY_IMX8MP "
            "or CONFIG_QT_DISPLAY_RPI4_V3D).")
    endif()
endif()

# Temporary heap diagnostics (2026-06-12): fill-on-free via --wrap=free so
# use-after-free reads surface as 0xDBDBDBDB in crash registers.  Rides the
# CONFIG_SYS_HEAP_VALIDATE diagnostic gate; absent from normal builds.
if(CONFIG_SYS_HEAP_VALIDATE)
    target_sources(app PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_heap_diag.c"
    )
    target_link_options(app PRIVATE "-Wl,--wrap=free" "-Wl,--wrap=realloc")
endif()

# Touch-side glue.  Requires CONFIG_INPUT (Zephyr's input subsystem)
# AND CONFIG_QT_GUI (QWindowSystemInterface routes pointer events to
# a QWindow).  A headless or input-less board skips this entirely.
if(CONFIG_QT_GUI AND CONFIG_INPUT)
    target_sources(app PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_touch_zephyr.cpp"
    )
endif()

# Embedded Roboto font -- needs QtGui (QFontDatabase) and the explicit
# user opt-in.
if(CONFIG_QT_GUI AND CONFIG_QT_EMBEDDED_ROBOTO_FONT)
    target_sources(app PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/../src/embedded_font.c"
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_font_loader.cpp"
    )
    target_compile_definitions(app PRIVATE QT_HAS_EMBEDDED_FONT)
endif()

# Locate Qt6's private-header version dirs.  Qt installs them under
# <module>/<X.Y.Z>/<Module>/private/...; the X.Y.Z component is the
# Qt patch version and floats over releases.  Glob it per module so a
# Qt 6.11.1 / 6.12.0 / etc. patch/minor bump does not require an edit
# here.  FATAL_ERROR with a clear diagnostic when the glob comes back
# empty -- the silent list(GET ... 0) on an empty list yields
# "<var>-NOTFOUND" which gets stuffed into target_include_directories
# and produces an opaque later failure.
function(_qza_module_private_dir _qza_mod _qza_out)
    file(GLOB _qza_dirs LIST_DIRECTORIES TRUE
        "${QT_ZEPHYR_PREFIX}/include/${_qza_mod}/[0-9]*.[0-9]*.[0-9]*")
    if(NOT _qza_dirs)
        message(FATAL_ERROR
            "qt-zephyr-port: cannot find ${_qza_mod} private-header version "
            "directory under ${QT_ZEPHYR_PREFIX}/include/${_qza_mod}/.  "
            "Check that QT_ZEPHYR_PREFIX points at a Cortex-M7 Stage 1 "
            "install that included ${_qza_mod}.")
    endif()
    list(GET _qza_dirs 0 _qza_first)
    set(${_qza_out} "${_qza_first}" PARENT_SCOPE)
endfunction()

_qza_module_private_dir(QtCore _qza_core_private)

target_include_directories(app PRIVATE
    "${QT_ZEPHYR_PREFIX}/include"
    "${QT_ZEPHYR_PREFIX}/include/QtCore"
    "${_qza_core_private}"
    "${_qza_core_private}/QtCore"
)

if(CONFIG_QT_GUI)
    _qza_module_private_dir(QtGui _qza_gui_private)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtGui"
        "${_qza_gui_private}"
        "${_qza_gui_private}/QtGui"
    )
endif()

if(CONFIG_QT_QML)
    _qza_module_private_dir(QtQml _qza_qml_private)
    _qza_module_private_dir(QtQuick _qza_quick_private)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtQml"
        "${QT_ZEPHYR_PREFIX}/include/QtQuick"
        "${_qza_qml_private}"
        "${_qza_qml_private}/QtQml"
        "${_qza_quick_private}"
        "${_qza_quick_private}/QtQuick"
    )
endif()

# QSG vglite adaptation -- registers itself with qtdeclarative via the
# weak `qt_zephyr_qsg_external_adaptation` hook (patched into
# qtdeclarative/src/quick/scenegraph/qsgcontextplugin.cpp).  Compiled
# only when CONFIG_QT_VGLITE=y, so a Qt firmware without the opt-in
# leaves the weak symbol unresolved and the patch is a no-op.
if(CONFIG_QT_VGLITE)
    # The vglite QtQuick scenegraph backend: adaptation entry point, the
    # node + render-context factory, the renderer, the basic render loop,
    # and one source per QSGVGLite* node type.  Fully software-independent
    # (no QSGSoftware* symbol) -- see src/qsg_vglite/qsgvglitecontext_p.h.
    target_include_directories(app PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../src")

    # RT1170 GC355 GPU2D bring-up (clock + __nocache pools + IRQ + vg_lite_init).
    # Opt-in: the __nocache region alone perturbs display-DMA timing, so the
    # default vglite firmware (CPU-composite) does not pay for it.
    if(CONFIG_QT_VGLITE_GPU)
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_vglite_init.c"
        )
    endif()

    # vg_lite QPaintEngine for QtWidgets / QPainter content: offloads the CPU
    # QRasterPaintEngine fills (collidingmice ~88 ms paint) to the GC355.  The
    # Stage-1 plugin's backing store picks it up via the weak hook
    # qzephyr_make_vglite_paint_device().  Opt-in (needs the GPU bring-up).
    if(CONFIG_QT_VGLITE_QPAINTENGINE)
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_vglite_paintengine.cpp"
        )
    endif()

    set(_qsgv_dir "${CMAKE_CURRENT_LIST_DIR}/../src/qsg_vglite")
    target_sources(app PRIVATE
        "${_qsgv_dir}/qsg_vglite_adaptation.cpp"
        "${_qsgv_dir}/qsgvglitecontext.cpp"
        "${_qsgv_dir}/qsgvgliterenderloop.cpp"
        "${_qsgv_dir}/qsgvgliterenderer.cpp"
        "${_qsgv_dir}/qsgvglitetexture.cpp"
        "${_qsgv_dir}/qsgvglitelayer.cpp"
        "${_qsgv_dir}/qsgvgliterectanglenode.cpp"
        "${_qsgv_dir}/qsgvgliteimagenode.cpp"
        "${_qsgv_dir}/qsgvgliteglyphnode.cpp"
        "${_qsgv_dir}/qsgvglitepainternode.cpp"
        "${_qsgv_dir}/qsgvglitepublicnodes.cpp"
        "${_qsgv_dir}/qsgvglitespritenode.cpp"
    )

    # Vivante vg_lite library (vendored from LVGL's bundle, which itself
    # mirrors NXP MCUXpresso's `middleware/vglite`).  The LV_USE_VG_LITE_DRIVER
    # / LV_VG_LITE_HAL_GPU_* defines come from us, not LVGL -- we sed'd the
    # `#include "../../../lv_conf_internal.h"` line out of every source file
    # so the library compiles standalone without LVGL.
    set(_vg_lite_dir "${CMAKE_CURRENT_LIST_DIR}/../vg_lite")
    target_sources(app PRIVATE
        "${_vg_lite_dir}/VGLite/vg_lite.c"
        "${_vg_lite_dir}/VGLite/vg_lite_image.c"
        "${_vg_lite_dir}/VGLite/vg_lite_matrix.c"
        "${_vg_lite_dir}/VGLite/vg_lite_path.c"
        "${_vg_lite_dir}/VGLite/vg_lite_stroke.c"
        "${_vg_lite_dir}/VGLiteKernel/vg_lite_kernel.c"
        "${_vg_lite_dir}/hal/vg_lite_hal_zephyr.c"
    )
    target_include_directories(app PRIVATE
        "${_vg_lite_dir}"
        "${_vg_lite_dir}/inc"
        "${_vg_lite_dir}/VGLite"
        "${_vg_lite_dir}/VGLiteKernel"
        "${_vg_lite_dir}/hal"
    )
    target_compile_definitions(app PRIVATE
        LV_USE_VG_LITE_DRIVER=1
        # Variant selection.  GC355 with revision 0x0_1216 is what the
        # RT1176 ships per Slint memory + LVGL convention.  Confirm
        # against the actual GPU CHIPID/REVISION readback at probe time.
        LV_VG_LITE_HAL_GPU_SERIES=gc355
        LV_VG_LITE_HAL_GPU_REVISION=0x0_1216
        # GC355 register window base on iMX RT1176.  Placeholder until we
        # wire this from the device tree -- the NXP reference manual
        # places GPU2D at 0x41800000 on RT1170/RT1176.
        LV_VG_LITE_HAL_GPU_BASE_ADDRESS=0x41800000U
    )
endif()

if(CONFIG_QT_WIDGETS)
    _qza_module_private_dir(QtWidgets _qza_widgets_private)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtWidgets"
        "${_qza_widgets_private}"
        "${_qza_widgets_private}/QtWidgets"
    )
endif()

if(CONFIG_QT_QUICK_WIDGETS)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtQuickWidgets"
    )
endif()

if(CONFIG_QT_XML)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtXml"
    )
endif()

if(CONFIG_QT_CONCURRENT)
    if(NOT EXISTS "${QT_ZEPHYR_PREFIX}/lib/libQt6Concurrent.a")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_CONCURRENT=y needs QtConcurrent in "
            "${QT_ZEPHYR_PREFIX}; build Stage 1 with FEATURE_concurrent=ON (WITH_CONCURRENT=1).")
    endif()
    target_include_directories(app PRIVATE "${QT_ZEPHYR_PREFIX}/include/QtConcurrent")
endif()

if(CONFIG_QT_SQL)
    _qza_module_private_dir(QtSql _qza_sql_private)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtSql"
        "${_qza_sql_private}"
        "${_qza_sql_private}/QtSql"
    )
    target_link_libraries(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/lib/libQt6Sql.a"
        "${QT_ZEPHYR_PREFIX}/plugins/sqldrivers/libqsqlite.a"
        "${QT_ZEPHYR_PREFIX}/plugins/sqldrivers/objects-Release/QSQLiteDriverPlugin_init/QSQLiteDriverPlugin_init.cpp.obj"
    )
    target_sources(app PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_sqlite_plugin_import.cpp"
    )
endif()

# CAN (CONFIG_QT_CANBUS): QtSerialBus and the "zephyrcan" QCanBus plugin of
# qtserialbus-for-zephyr. The plugin needs Zephyr's headers, so qtserialbus's
# own build (Stage 1) leaves it out and it is compiled here, like the event
# dispatcher, with its moc made at configure time.
if(CONFIG_QT_CANBUS)
    set(_qz_canbus_dir "${QT_SOURCE_DIR}/qtserialbus/src/plugins/canbus/zephyrcan")
    if(NOT EXISTS "${_qz_canbus_dir}/main.cpp")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_CANBUS=y needs the zephyrcan "
            "plugin of qtserialbus-for-zephyr, which ${QT_SOURCE_DIR}/qtserialbus "
            "does not have (${_qz_canbus_dir}).")
    endif()
    if(NOT EXISTS "${QT_ZEPHYR_PREFIX}/lib/libQt6SerialBus.a")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_CANBUS=y needs QtSerialBus in "
            "${QT_ZEPHYR_PREFIX}; build Stage 1 with qtserialbus in QT_SUBMODULES.")
    endif()
    # QtSerialBus links QtNetwork only for Modbus TCP (its feature
    # modbus-tcp, on when Stage 1 had QtNetwork). A qtserialbus without
    # that feature always needs QtNetwork. Checked here, so that the
    # message names the cause instead of a list of undefined symbols.
    file(STRINGS "${QT_ZEPHYR_PREFIX}/include/QtSerialBus/qtserialbus-config.h"
        _qz_modbus_tcp REGEX "^#define QT_FEATURE_modbus_tcp ")
    if(NOT _qz_modbus_tcp OR _qz_modbus_tcp MATCHES " 1$")
        if(NOT EXISTS "${QT_ZEPHYR_PREFIX}/lib/libQt6Network.a")
            message(FATAL_ERROR "qt-zephyr-port: the QtSerialBus in ${QT_ZEPHYR_PREFIX} "
                "needs QtNetwork (Modbus TCP), which is not there.")
        endif()
        set(_qz_canbus_network "${QT_ZEPHYR_PREFIX}/lib/libQt6Network.a")
    else()
        set(_qz_canbus_network "")
    endif()
    set(_qz_canbus_moc "${CMAKE_CURRENT_BINARY_DIR}/qz_moc_canbus")
    file(MAKE_DIRECTORY "${_qz_canbus_moc}")
    # moc reads the headers for Q_INTERFACES (QCanBusFactory's
    # Q_DECLARE_INTERFACE), so it needs their paths.
    execute_process(
        COMMAND "${QZ_MOC}" "${_qz_canbus_dir}/main.cpp" -o "${_qz_canbus_moc}/main.moc"
                "-I${_qz_canbus_dir}" "-I${QT_ZEPHYR_PREFIX}/include"
                "-I${QT_ZEPHYR_PREFIX}/include/QtCore" "-I${QT_ZEPHYR_PREFIX}/include/QtSerialBus"
        RESULT_VARIABLE _qz_moc_rc)
    if(NOT _qz_moc_rc EQUAL 0)
        message(FATAL_ERROR "qt-zephyr-port: moc failed (${_qz_moc_rc}) for "
            "${_qz_canbus_dir}/main.cpp")
    endif()
    # A change of the plugin's main.cpp or plugin.json runs moc again.
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
        "${_qz_canbus_dir}/main.cpp" "${_qz_canbus_dir}/plugin.json")
    set_property(SOURCE "${_qz_canbus_dir}/main.cpp" TARGET_DIRECTORY app
        APPEND PROPERTY INCLUDE_DIRECTORIES "${_qz_canbus_moc}")
    # A static plugin: moc's code then defines qt_static_plugin_<class>(),
    # which Q_IMPORT_PLUGIN refers to.
    set_property(SOURCE "${_qz_canbus_dir}/main.cpp" TARGET_DIRECTORY app
        APPEND PROPERTY COMPILE_DEFINITIONS QT_STATICPLUGIN)
    target_include_directories(app PRIVATE "${QT_ZEPHYR_PREFIX}/include/QtSerialBus")
    target_sources(app PRIVATE
        "${_qz_canbus_dir}/main.cpp"
        "${_qz_canbus_dir}/zephyrcanbackend.cpp"
        "${_qz_canbus_dir}/zephyrcan_devices.c"
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_canbus_plugin_import.cpp"
    )
    target_link_libraries(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/lib/libQt6SerialBus.a"
        ${_qz_canbus_network}
    )
endif()

if(CONFIG_QT_BLUETOOTH)
    # Qt Bluetooth's Zephyr backend needs Zephyr's headers, whose structures
    # depend on this firmware's Kconfig, so it is compiled here; Stage 1
    # builds the rest of QtBluetooth.
    set(_qz_bluetooth_dir "${QT_SOURCE_DIR}/qtconnectivity/src/bluetooth")
    if(NOT EXISTS "${_qz_bluetooth_dir}/qlowenergycontroller_zephyr.cpp")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_BLUETOOTH=y needs the Zephyr "
            "backend of qtconnectivity-for-zephyr, which ${QT_SOURCE_DIR}/qtconnectivity "
            "does not have (${_qz_bluetooth_dir}/qlowenergycontroller_zephyr.cpp).")
    endif()
    if(NOT EXISTS "${QT_ZEPHYR_PREFIX}/lib/libQt6Bluetooth.a")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_BLUETOOTH=y needs QtBluetooth in "
            "${QT_ZEPHYR_PREFIX}; build Stage 1 with qtconnectivity in QT_SUBMODULES.")
    endif()
    _qza_module_private_dir(QtBluetooth _qza_bluetooth_private)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtBluetooth"
        "${_qza_bluetooth_private}"
        "${_qza_bluetooth_private}/QtBluetooth"
    )
    target_sources(app PRIVATE
        "${_qz_bluetooth_dir}/zephyr/qzephyrbluetooth.cpp"
        "${_qz_bluetooth_dir}/qbluetoothdevicediscoveryagent_zephyr.cpp"
        "${_qz_bluetooth_dir}/qbluetoothlocaldevice_zephyr.cpp"
        "${_qz_bluetooth_dir}/qlowenergycontroller_zephyr.cpp"
    )
    target_link_libraries(app PRIVATE "${QT_ZEPHYR_PREFIX}/lib/libQt6Bluetooth.a")
endif()

if(CONFIG_QT_SERIALPORT)
    # QSerialPort's Zephyr backend needs Zephyr's headers, so it is compiled
    # here; Stage 1 builds the rest of QtSerialPort.
    set(_qz_serialport_dir "${QT_SOURCE_DIR}/qtserialport/src/serialport")
    if(NOT EXISTS "${_qz_serialport_dir}/qserialport_zephyr.cpp")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_SERIALPORT=y needs the Zephyr "
            "backend of qtserialport-for-zephyr, which ${QT_SOURCE_DIR}/qtserialport "
            "does not have (${_qz_serialport_dir}/qserialport_zephyr.cpp).")
    endif()
    if(NOT EXISTS "${QT_ZEPHYR_PREFIX}/lib/libQt6SerialPort.a")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_SERIALPORT=y needs QtSerialPort in "
            "${QT_ZEPHYR_PREFIX}; build Stage 1 with qtserialport in QT_SUBMODULES.")
    endif()
    _qza_module_private_dir(QtSerialPort _qza_serialport_private)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtSerialPort"
        "${_qza_serialport_private}"
        "${_qza_serialport_private}/QtSerialPort"
    )
    target_sources(app PRIVATE
        "${_qz_serialport_dir}/qserialport_zephyr.cpp"
        "${_qz_serialport_dir}/qserialport_zephyr_devices.c"
    )
    target_link_libraries(app PRIVATE "${QT_ZEPHYR_PREFIX}/lib/libQt6SerialPort.a")
endif()

if(CONFIG_QT_SENSORS)
    set(_qz_sensors_dir "${QT_SOURCE_DIR}/qtsensors/src/plugins/sensors/zephyr")
    if(NOT EXISTS "${_qz_sensors_dir}/main.cpp")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_SENSORS=y needs the zephyr "
            "plugin of qtsensors-for-zephyr, which ${QT_SOURCE_DIR}/qtsensors "
            "does not have (${_qz_sensors_dir}).")
    endif()
    if(NOT EXISTS "${QT_ZEPHYR_PREFIX}/lib/libQt6Sensors.a")
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_SENSORS=y needs QtSensors in "
            "${QT_ZEPHYR_PREFIX}; build Stage 1 with qtsensors in QT_SUBMODULES.")
    endif()
    set(_qz_sensors_moc "${CMAKE_CURRENT_BINARY_DIR}/qz_moc_sensors")
    file(MAKE_DIRECTORY "${_qz_sensors_moc}")
    # moc reads the headers for Q_INTERFACES (QSensorPluginInterface's
    # Q_DECLARE_INTERFACE), so it needs their paths.
    execute_process(
        COMMAND "${QZ_MOC}" "${_qz_sensors_dir}/main.cpp" -o "${_qz_sensors_moc}/main.moc"
                "-I${_qz_sensors_dir}" "-I${QT_ZEPHYR_PREFIX}/include"
                "-I${QT_ZEPHYR_PREFIX}/include/QtCore" "-I${QT_ZEPHYR_PREFIX}/include/QtSensors"
        RESULT_VARIABLE _qz_moc_rc)
    if(NOT _qz_moc_rc EQUAL 0)
        message(FATAL_ERROR "qt-zephyr-port: moc failed (${_qz_moc_rc}) for "
            "${_qz_sensors_dir}/main.cpp")
    endif()
    # A change of the plugin's main.cpp or plugin.json runs moc again.
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
        "${_qz_sensors_dir}/main.cpp" "${_qz_sensors_dir}/plugin.json")
    set_property(SOURCE "${_qz_sensors_dir}/main.cpp" TARGET_DIRECTORY app
        APPEND PROPERTY INCLUDE_DIRECTORIES "${_qz_sensors_moc}")
    # A static plugin: moc's code then defines qt_static_plugin_<class>(),
    # which Q_IMPORT_PLUGIN refers to.
    set_property(SOURCE "${_qz_sensors_dir}/main.cpp" TARGET_DIRECTORY app
        APPEND PROPERTY COMPILE_DEFINITIONS QT_STATICPLUGIN)
    target_include_directories(app PRIVATE "${QT_ZEPHYR_PREFIX}/include/QtSensors")
    target_sources(app PRIVATE
        "${_qz_sensors_dir}/main.cpp"
        "${_qz_sensors_dir}/zephyrsensorbackend.cpp"
        "${_qz_sensors_dir}/zephyrsensor_devices.c"
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_sensors_plugin_import.cpp"
    )
    target_link_libraries(app PRIVATE "${QT_ZEPHYR_PREFIX}/lib/libQt6Sensors.a")
endif()

# OPC UA (CONFIG_QT_OPCUA): open62541, for Qt OPC UA's open62541 backend.
# qtopcua-for-zephyr leaves open62541.c out of the backend's plugin when Qt
# is built outside this build, because open62541's Zephyr architecture
# needs Zephyr's headers; so it is compiled here. On a board it uses that
# architecture (UA_ARCHITECTURE_ZEPHYR, Zephyr's sockets). On native_sim it
# uses its POSIX architecture (the header's default there): Qt uses the
# host's C library and sockets on native_sim, and so does open62541.
if(CONFIG_QT_OPCUA)
    set(_qz_open62541 "${QT_SOURCE_DIR}/qtopcua/src/3rdparty/open62541/open62541.c")
    set(_qz_open62541_zephyr "")
    if(EXISTS "${_qz_open62541}")
        file(STRINGS "${_qz_open62541}" _qz_open62541_zephyr LIMIT_COUNT 1
             REGEX "^/[*]+ amalgamated original file \"/arch/zephyr/eventloop_zephyr[.]c\"")
    endif()
    if(NOT _qz_open62541_zephyr)
        message(FATAL_ERROR "qt-zephyr-port: CONFIG_QT_OPCUA=y needs the copy of open62541 "
            "of a qtopcua-for-zephyr that has open62541's Zephyr architecture, which "
            "${_qz_open62541} is not.")
    endif()
    zephyr_library_named(qt_open62541)
    zephyr_library_sources("${_qz_open62541}")
    if(NOT CONFIG_ARCH_POSIX)
        zephyr_library_compile_definitions(UA_ARCHITECTURE_ZEPHYR)
    endif()
    # The warnings qtopcua's own build turns off for this file.
    zephyr_library_compile_options(-Wno-unused-parameter -Wno-uninitialized
        -Wno-unused-function -Wno-unused-variable)
endif()

if(CONFIG_QT_NETWORK)
    _qza_module_private_dir(QtNetwork _qza_network_private)
    target_include_directories(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/include/QtNetwork"
        "${_qza_network_private}"
        "${_qza_network_private}/QtNetwork"
    )
    target_link_libraries(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/lib/libQt6Network.a"
    )
    target_sources(app PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_network_stubs.c"
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_poll.cpp"
        "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_network_proxy.cpp"
    )
    # QNetworkInterface's interface list (qtbase's qnetworkinterface_zephyr.cpp
    # calls it through a weak reference).  A Qt built from an older qtbase has
    # neither the header nor the call: without the file such an app builds and
    # QNetworkInterface lists nothing, as before.
    if(EXISTS "${_qza_network_private}/QtNetwork/private/qnetworkinterface_zephyr_p.h")
        target_sources(app PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_netif.c")
    else()
        message(WARNING
            "qt-zephyr-port: ${QT_ZEPHYR_PREFIX} has no "
            "QtNetwork/private/qnetworkinterface_zephyr_p.h; QNetworkInterface "
            "will list no interfaces.  Rebuild Qt from the qtbase of this "
            "repository to get them.")
    endif()
    # stage1-net-shim has the layouts of aarch64 and 32-bit ARM, the targets
    # whose build scripts use it (WITH_NETWORK=1 in build-qt-zephyr-rpi4.sh
    # and build-qt-zephyr-rt1170.sh).  Other CPUs (native_sim) build Qt
    # against their own socket headers, and the shim has no values for them.
    if(CONFIG_ARM64 OR CONFIG_ARM)
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_network_abi_check.cpp"
        )
    endif()
    if(CONFIG_QT_TLS)
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_tls_socket.cpp"
        )
        target_include_directories(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src"
        )
    endif()
    if(CONFIG_QT_WOLFSSL)
        target_link_libraries(app PRIVATE
            "${QT_ZEPHYR_PREFIX}/plugins/tls/libqwolfsslbackend.a"
            "${QT_ZEPHYR_PREFIX}/plugins/tls/objects-Release/QTlsBackendWolfSSLPlugin_init/QTlsBackendWolfSSLPlugin_init.cpp.obj"
            "$ENV{HOME}/com/wolfssl/wolfssl/.install-arm/lib/libwolfssl.a"
        )
        target_sources(app PRIVATE
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_wolfssl_plugin_import.cpp"
            "${CMAKE_CURRENT_LIST_DIR}/../src/qzephyr_wolfssl_seed.c"
        )
        target_include_directories(app PRIVATE
            "$ENV{HOME}/com/wolfssl/wolfssl/.install-arm/include"
        )
        target_compile_definitions(app PRIVATE WOLFSSL_USER_SETTINGS)
    endif()
    if(CONFIG_QT_MQTT)
        set(_mqtt_src "$ENV{HOME}/io/qt/release/6.11.1/Src/qtmqtt/src/mqtt")
        set(_mqtt_inc "${CMAKE_BINARY_DIR}/qtmqtt_inc")
        file(MAKE_DIRECTORY "${_mqtt_inc}/QtMqtt")
        file(GLOB _mqtt_hdrs "${_mqtt_src}/*.h")
        foreach(_h ${_mqtt_hdrs})
            get_filename_component(_name "${_h}" NAME)
            if(NOT EXISTS "${_mqtt_inc}/QtMqtt/${_name}")
                file(CREATE_LINK "${_h}" "${_mqtt_inc}/QtMqtt/${_name}" SYMBOLIC)
            endif()
        endforeach()
        file(WRITE "${_mqtt_inc}/QtMqtt/qtmqttexports.h"
            "#pragma once\n#define Q_MQTT_EXPORT\n#define Q_MQTT_PRIVATE_EXPORT\n")
        target_sources(app PRIVATE
            "${_mqtt_src}/qmqttauthenticationproperties.cpp"
            "${_mqtt_src}/qmqttclient.cpp"
            "${_mqtt_src}/qmqttconnection.cpp"
            "${_mqtt_src}/qmqttconnectionproperties.cpp"
            "${_mqtt_src}/qmqttcontrolpacket.cpp"
            "${_mqtt_src}/qmqttmessage.cpp"
            "${_mqtt_src}/qmqttpublishproperties.cpp"
            "${_mqtt_src}/qmqttsubscription.cpp"
            "${_mqtt_src}/qmqttsubscriptionproperties.cpp"
            "${_mqtt_src}/qmqtttopicfilter.cpp"
            "${_mqtt_src}/qmqtttopicname.cpp"
            "${_mqtt_src}/qmqtttype.cpp"
        )
        target_include_directories(app PRIVATE "${_mqtt_src}" "${_mqtt_inc}")
    endif()
endif()

# Link the qzephyr QPA plugin's static archive when QtGui is in use.
# A Core-only firmware has no QGuiApplication and does not need a
# platform integration plugin.
if(CONFIG_QT_GUI)
    target_link_libraries(app PRIVATE
        "${QT_ZEPHYR_PREFIX}/plugins/platforms/libqzephyr.a"
    )
endif()

# QML / Quick / Controls / Svg plugin archives + their _init + _resources
# OBJECT siblings are linked from cmake/QtZephyrApp.cmake::qt_zephyr_app()
# using Qt's official Qt6::<plugin> imported targets.  That requires
# find_package(Qt6) to have run first (which it has in qt_zephyr_app()'s
# scope), so we cannot link them from here -- the Qt6:: targets do not
# exist yet at module-CMakeLists evaluation time.

# Every board links strictly: a symbol that nothing defines is a link
# error.  Until 2026-12 the 32-bit ARM link passed
# -Wl,--unresolved-symbols=ignore-all, on the belief that Stage 1 had linked
# libQt6Core.a with it (a static archive is not linked; Stage 1 passes the
# flag only to its configure test programs).  Each unresolved call became a
# call to address 0 that faulted when reached: the moc vtable above,
# picolibc's getentropy() through a missing entropy device before main(),
# kill() in QLockFile, QPermissions in QtCore.  Do not bring the flag back
# for a new gap; define the symbol, or keep the code that needs it out of
# the build.  --gc-sections already keeps unreachable code out of the link.
