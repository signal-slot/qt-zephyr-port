#!/bin/bash
# check-rt1170-link.sh: link the module's examples for the RT1170, strictly.
#
# Builds examples/quick-min and examples/widgets-min, and canbus-min,
# serialport-min, sensors-min, ble-min and ble-peripheral-min when the Qt
# sources have their Zephyr code
# (the marks check-native-sim.sh uses), and Qt's own Widgets gallery
# (qtbase/examples/widgets/gallery) and Quick Controls gallery
# (qtdeclarative/examples/quickcontrols/gallery) as they are in
# QT_SOURCE_DIR, for the NXP MIMXRT1170-EVKB with the
# RK055HDMIPI4MA0 panel (Stage 2). Nothing is run: the firmwares need the
# board. What this checks is the link. It is strict, as on every board: a
# symbol that nothing defines is an error, and the error names it. With the
# 32-bit ARM link that ignored unresolved symbols (until 2026-12), such a
# call went to address 0 and faulted when reached; native_sim did not show
# it, because it links glibc, not picolibc, and builds other code paths.
# Prints PASS or FAIL per example and the undefined symbols of a failed
# link; exits 0 only when every example links.
#
# Needs: a Stage 1 install made by build-qt-zephyr-rt1170.sh, the Zephyr SDK
# (arm-zephyr-eabi), Zephyr's Python requirements on PATH, and the Zephyr
# modules an RT1170 build takes from Zephyr's west.yml (RT1170_MODULES).
#
# Environment:
#   QT_SOURCE_DIR     the qt6-for-zephyr checkout Stage 1 was built from
#   QT_ZEPHYR_PREFIX  the Stage 1 install (RT1170)
#   QT_HOST_PATH      host Qt of the same version (moc, rcc, ...)
#   ZEPHYR_BASE       Zephyr sources
#   ZEPHYR_SDK_INSTALL_DIR  the Zephyr SDK
#   RT1170_MODULES    the Zephyr modules besides this one, separated by ";"
#                     (default: hal_nxp and cmsis_6 under /opt/zephyr-modules,
#                     where the image of the orion pool has them), at the
#                     revisions ZEPHYR_BASE's west.yml names
#   BT_MODULES        the PSA Crypto provider of Zephyr's Bluetooth host, for
#                     ble-*, as in check-native-sim.sh (default: mbedtls and
#                     tf-psa-crypto under /opt/zephyr-modules)
#   BUILD_DIR         build directory (default: a new temporary directory)
#   PREREQUISITES_ONLY  1: only check that RT1170_MODULES and the galleries
#                     are there (check.sh does it before Stage 1)

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
RT1170_MODULES="${RT1170_MODULES:-/opt/zephyr-modules/hal_nxp;/opt/zephyr-modules/cmsis_6}"
. "$HERE/bt-modules.sh"

# A missing module stops the devicetree step with "No such file" for a
# pinctrl header, or CMake with a missing CMSIS header, far from the cause.
# Say which module is missing and where west.yml pins it.
missing=0
IFS=';' read -r -a modules <<< "$RT1170_MODULES"
for m in "${modules[@]}"; do
    if [ ! -f "$m/zephyr/module.yml" ]; then
        name="$(basename "$m")"
        rev="$(grep -A3 "name: $name\$" "$ZEPHYR_BASE/west.yml" | sed -n 's/^ *revision: //p' | head -1)"
        echo "check-rt1170-link: FAIL: no Zephyr module at $m (zephyr/module.yml);" \
             "an RT1170 build needs $name${rev:+ at $rev, as $ZEPHYR_BASE/west.yml pins it}." \
             "Set RT1170_MODULES to the modules, separated by \";\"." >&2
        missing=1
    fi
done
[ $missing -eq 0 ] || exit 1

: "${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout}"
# Qt's galleries reach much more of Qt than the examples here: the Quick
# Controls one found QPermissions without a backend on Zephyr (2026-12-27).
# They are part of the sources, so one that is missing is an error.
app_dir() {
    case "$1" in
    widgets-gallery) echo "$QT_SOURCE_DIR/qtbase/examples/widgets/gallery" ;;
    quickcontrols-gallery) echo "$QT_SOURCE_DIR/qtdeclarative/examples/quickcontrols/gallery" ;;
    *) echo "$LAYER/examples/$1" ;;
    esac
}
for name in widgets-gallery quickcontrols-gallery; do
    [ -f "$(app_dir "$name")/CMakeLists.txt" ] || {
        echo "check-rt1170-link: FAIL: $name: no $(app_dir "$name")/CMakeLists.txt in the Qt sources" >&2
        exit 1; }
done
[ "${PREREQUISITES_ONLY:-0}" = 1 ] && exit 0

: "${QT_ZEPHYR_PREFIX:?set QT_ZEPHYR_PREFIX to the RT1170 Stage 1 install}"
: "${QT_HOST_PATH:?set QT_HOST_PATH to the host Qt of the same version}"
: "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to the Zephyr SDK}"
export QT_SOURCE_DIR QT_ZEPHYR_PREFIX QT_HOST_PATH ZEPHYR_BASE ZEPHYR_SDK_INSTALL_DIR
export ZEPHYR_TOOLCHAIN_VARIANT=zephyr
BUILD_DIR="${BUILD_DIR:-$(mktemp -d)}"
mkdir -p "$BUILD_DIR" || exit 2

EXAMPLES="quick-min widgets-min"
[ -d "$QT_SOURCE_DIR/qtserialbus/src/plugins/canbus/zephyrcan" ] && EXAMPLES="$EXAMPLES canbus-min"
[ -f "$QT_SOURCE_DIR/qtserialport/src/serialport/qserialport_zephyr.cpp" ] \
    && EXAMPLES="$EXAMPLES serialport-min"
[ -d "$QT_SOURCE_DIR/qtsensors/src/plugins/sensors/zephyr" ] && EXAMPLES="$EXAMPLES sensors-min"
# Qt Bluetooth: the only 32-bit, picolibc build of its Zephyr backend.
[ -f "$QT_SOURCE_DIR/qtconnectivity/src/bluetooth/qlowenergycontroller_zephyr.cpp" ] \
    && [ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Bluetooth.a" ] && EXAMPLES="$EXAMPLES ble-min ble-peripheral-min"
EXAMPLES="$EXAMPLES widgets-gallery quickcontrols-gallery"
# The crypto modules of the Bluetooth examples: stop now, with a message
# that names a missing one, not in Kconfig later.
case " $EXAMPLES " in *" ble-"*) bt_modules_check check-rt1170-link || exit 1 ;; esac
# The Kconfig of each example, as in check-native-sim.sh. canbus-min gets
# Zephyr's emulated CAN controller, which the RT1170 does not have.
CORE_ONLY="-DCONFIG_QT_GUI=n -DCONFIG_QT_QML=n -DCONFIG_QT_QUICK_CONTROLS=n -DCONFIG_QT_SVG=n
           -DCONFIG_QT_EMBEDDED_ROBOTO_FONT=n"
extra_args() {
    case "$1" in
    widgets-min|widgets-gallery) echo "-DCONFIG_QT_WIDGETS=y" ;;
    canbus-min) echo "$CORE_ONLY -DCONFIG_QT_CANBUS=y -DCONFIG_CAN_FD_MODE=y -DCONFIG_CAN_ACCEPT_RTR=y
                      -DEXTRA_DTC_OVERLAY_FILE=$LAYER/examples/canbus-min/can_loopback.overlay" ;;
    serialport-min) echo "$CORE_ONLY -DCONFIG_QT_SERIALPORT=y -DCONFIG_EMUL=y
                          -DEXTRA_DTC_OVERLAY_FILE=$LAYER/examples/serialport-min/emul.overlay" ;;
    sensors-min) echo "$CORE_ONLY -DCONFIG_QT_SENSORS=y
                       -DEXTRA_DTC_OVERLAY_FILE=$LAYER/examples/sensors-min/emul.overlay" ;;
    # The EVKB's Bluetooth controller is the NXP NW612 of its M.2 module,
    # on LPUART2 (Zephyr's board files). Its driver uploads the module's
    # firmware, a blob of hal_nxp that the image does not have:
    # BUILD_ONLY_NO_BLOBS builds the driver without it, for this check only
    # (the firmware cannot work).
    ble-min|ble-peripheral-min) echo "$CORE_ONLY -DEXTRA_CONF_FILE=$LAYER/examples/$1/bluetooth.conf
                       -DCONFIG_BUILD_ONLY_NO_BLOBS=y" ;;
    esac
}

fail=0
for name in $EXAMPLES; do
    bdir="$BUILD_DIR/$name"
    rm -rf "$bdir"
    modules="$LAYER;$RT1170_MODULES"
    case "$name" in ble-*) modules="$modules;$BT_MODULES" ;; esac
    # -DZEPHYR_MODULES, not ZEPHYR_EXTRA_MODULES: Zephyr reads the latter only
    # inside a west workspace.
    # shellcheck disable=SC2046
    if ! cmake -GNinja -S "$LAYER/qt-app" -B "$bdir" -DBOARD=mimxrt1170_evk@B/mimxrt1176/cm7 \
            -DSHIELD=rk055hdmipi4ma0 -DZEPHYR_MODULES="$modules" \
            -DQT_APP_DIR="$(app_dir "$name")" -DQT_HOST_PATH="$QT_HOST_PATH" \
            $(extra_args "$name") > "$bdir.log" 2>&1; then
        grep -n "CMake Error\|error:" "$bdir.log" | head -10
        echo "check-rt1170-link: $name: FAIL (configure; log: $bdir.log)"
        fail=1
        continue
    fi
    # The link must not be told to ignore what it cannot resolve.
    if grep -q "unresolved-symbols" "$bdir/build.ninja"; then
        echo "check-rt1170-link: $name: FAIL: the link line has --unresolved-symbols" \
             "($(grep -o -- '-Wl,--unresolved-symbols=[a-z-]*' "$bdir/build.ninja" | sort -u | tr '\n' ' '))"
        fail=1
        continue
    fi
    if ! ninja -C "$bdir" >> "$bdir.log" 2>&1; then
        if grep -q "undefined reference" "$bdir.log"; then
            echo "  undefined: $(grep -o "undefined reference to \`[^']*'" "$bdir.log" \
                | sed "s/undefined reference to //" | sort -u | tr '\n' ' ')"
        else
            grep -n "FAILED\|error:" "$bdir.log" | head -10
        fi
        echo "check-rt1170-link: $name: FAIL (log: $bdir.log)"
        fail=1
        continue
    fi
    echo "check-rt1170-link: $name: PASS ($(du -h "$bdir/zephyr/zephyr.elf" | cut -f1) zephyr.elf)"
    # Only the log is kept, as disk space on the pool machines is short.
    rm -rf "$bdir"
done

if [ $fail -eq 0 ]; then echo "check-rt1170-link: PASS"; else echo "check-rt1170-link: FAIL"; fi
exit $fail
