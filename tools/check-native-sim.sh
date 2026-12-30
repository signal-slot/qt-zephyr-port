#!/bin/bash
# check-native-sim.sh: the first check of a change, without hardware.
#
# Builds examples/quick-min (Qt Quick) and examples/widgets-min (Qt Widgets)
# for Zephyr's native_sim (Stage 2), runs each under a virtual X display,
# takes a screenshot and compares the colour of six points with the table in
# examples/<name>/pixels.txt. Prints one line per point and PASS or FAIL per
# example; exits 0 only when every point of every example matches.
#
# An example without pixels.txt has no screen to check: it tests itself and
# prints a line "PASS" or "FAIL", which decides. Such are
# - examples/clock-min: Qt's clock (QElapsedTimer, QDeadlineTimer) is
#   Zephyr's (k_timer, k_uptime), always checked;
# - examples/canbus-min: QCanBus on Zephyr's emulated controller
#   can_loopback0, checked when the qtserialbus of QT_SOURCE_DIR has the
#   zephyrcan plugin;
# - examples/serialport-min: QSerialPort on two emulated UARTs of the
#   example's devicetree overlay, checked when the qtserialport of
#   QT_SOURCE_DIR has the Zephyr backend;
# - examples/sensors-min: QSensor on two emulated sensors of the example's
#   devicetree overlay, checked when the qtsensors of QT_SOURCE_DIR has the
#   zephyr plugin;
# - examples/modbus-min: Modbus RTU (QtSerialBus) over QSerialPort on two
#   emulated UARTs wired to each other, checked when both canbus-min and
#   serialport-min are (check.sh builds QtSerialBus only then);
# - examples/xml-min: QDomDocument and the QXmlStream classes, checked when
#   the Stage 1 install has QtXml (libQt6Xml.a);
# - examples/sql-min: QtSql with the SQLite driver on an in-memory database,
#   checked when the Stage 1 install has QtSql (libQt6Sql.a);
# - examples/websocket-min, httpserver-min and mqtt-min: the stock
#   QtWebSockets, QtHttpServer and QtMqtt over the loopback address (the
#   host's sockets on native_sim), checked when the Stage 1 install has
#   QtNetwork (check.sh builds the three modules then);
# - examples/coap-min: QtCoap's QCoapClient against a small CoAP server of
#   the example over the loopback address, checked when the Stage 1
#   install has QtCoap (libQt6Coap.a; check.sh builds it with QtNetwork
#   when the qtcoap of QT_SOURCE_DIR is qtcoap-for-zephyr's);
# - examples/protobuf-min: QtProtobuf's messages against the bytes of the
#   protobuf wire format, checked when the Stage 1 install has QtProtobuf
#   (libQt6Protobuf.a; check.sh builds qtgrpc, which has it);
# - examples/webchannel-min: QtWebChannel's JSON protocol against a transport
#   of the example, checked when the Stage 1 install has QtWebChannel;
# - examples/remoteobjects-min: a host and a node of QtRemoteObjects over TCP
#   on the loopback address, checked when the Stage 1 install has
#   QtRemoteObjects (libQt6RemoteObjects.a; check.sh builds it when the
#   qtremoteobjects of QT_SOURCE_DIR is qtremoteobjects-for-zephyr's);
# - examples/ble-min and ble-peripheral-min: Qt Bluetooth's central role
#   against the example's peer.py, a GATT server in Bumble, and its
#   peripheral role against a central in Bumble; Zephyr's HCI driver
#   reaches the simulated controller of peer.py over TCP. Checked when
#   the qtconnectivity of QT_SOURCE_DIR has the Zephyr backend; skipped,
#   with a message, when there is no Bumble (BUMBLE_VENV below);
# - examples/scxml-min: QStateMachine, and a Qt SCXML chart compiled by
#   qscxmlc and read at run time, checked when the Stage 1 install has
#   QtScxml (libQt6Scxml.a);
# - examples/core5compat-min: QTextCodec, QRegExp and QStringRef of
#   Core5Compat, checked when the Stage 1 install has it
#   (libQt6Core5Compat.a);
# - examples/imageformats-min: WebP, WBMP, ICNS and TGA through
#   QImageWriter and QImageReader, in an app that links only Qt Gui (the
#   plugins come as Qt Gui's defaults), checked when the Stage 1 install
#   has the WebP plugin of Qt Image Formats (plugins/imageformats/libqwebp.a);
# - examples/plugins-min: an app that links only Qt Core and Qt Gui reads an
#   SVG file through Qt Gui's default "svg" plugin, which a static Qt links
#   into every executable;
# - examples/opcua-min: Qt OPC UA's open62541 backend against open62541's
#   server, which runs as a program of the host built here from the copy in
#   the Qt sources (a Qt without threads has the backend in the main thread,
#   where some of its calls wait for the answer), checked when the Stage 1
#   install has Qt OPC UA (libQt6OpcUa.a; check.sh builds it with QtNetwork
#   when the qtopcua of QT_SOURCE_DIR is qtopcua-for-zephyr's). open62541
#   uses its POSIX architecture here, on the host's sockets, as Qt Network
#   does on native_sim: this does not check Zephyr's network stack
#   (check-qemu-network.sh does);
# - examples/plugins-select-min: an app leaves the GIF plugin out with
#   qt_import_plugins(), and CONFIG_QT_SVG=n leaves out the SVG plugins.
# QtConcurrent is not here: it needs Qt's threads, which are checked on QEMU
# (tools/check.sh threads, examples/concurrent-min).
#
# Needs: a Stage 1 install made by build-qt-zephyr-native-sim.sh, Zephyr's
# Python requirements on PATH (the environment `west build` runs in), SDL2
# development files, Xvfb and ImageMagick (`import`, `convert`).
#
# Environment:
#   QT_SOURCE_DIR     the qt6-for-zephyr checkout Stage 1 was built from
#   QT_ZEPHYR_PREFIX  the Stage 1 install (native_sim)
#   QT_HOST_PATH      host Qt of the same version (moc, rcc, ...)
#   ZEPHYR_BASE       Zephyr sources
#   BUILD_DIR         build directory (default: a new temporary directory)
#   XDISPLAY          X display number for Xvfb (default 77)
#   FAILED_DIR        where a failed run's app log and screenshots are kept,
#                     each run under its own names (default $BUILD_DIR/failed)
#   ONLY              names of the examples to run, to work on one (default: all)
#   BUMBLE_VENV       a Python venv with Bumble (google/bumble), for ble-*
#                     (the pool's image sets it); without it, python3 on PATH
#                     is used if it has Bumble. ble-* are skipped, with a
#                     message, when neither has it.
#   BT_MODULES        the Zephyr modules of a Bluetooth build: the PSA Crypto
#                     provider of Zephyr's Bluetooth host (default: mbedtls
#                     and tf-psa-crypto under /opt/zephyr-modules)
#   RUN_SECS          wall-clock time one run may take (default 180); a run
#                     that takes longer is stopped and fails
#
# The X server is a private Xvfb: nothing is shown on the user's screen.

set -u

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(dirname "$HERE")"
: "${QT_SOURCE_DIR:?set QT_SOURCE_DIR to the qt6-for-zephyr checkout}"
: "${QT_ZEPHYR_PREFIX:?set QT_ZEPHYR_PREFIX to the native_sim Stage 1 install}"
: "${QT_HOST_PATH:?set QT_HOST_PATH to the host Qt of the same version}"
: "${ZEPHYR_BASE:?set ZEPHYR_BASE to the Zephyr sources}"
export QT_SOURCE_DIR QT_ZEPHYR_PREFIX QT_HOST_PATH ZEPHYR_BASE
export ZEPHYR_TOOLCHAIN_VARIANT=host
BUILD_DIR="${BUILD_DIR:-$(mktemp -d)}"
mkdir -p "$BUILD_DIR" || exit 2
XDISPLAY="${XDISPLAY:-77}"
FAILED_DIR="${FAILED_DIR:-$BUILD_DIR/failed}"
# -stop_at counts simulated time, and native_sim's clock stands still while
# the firmware never goes idle: a busy loop runs forever (scxml-min once ran
# 4 hours). So each run also has a wall-clock limit, as in
# check-qemu-threads.sh; it is well above the 30 s of simulated time the
# longest run asks for.
RUN_SECS="${RUN_SECS:-180}"

for tool in Xvfb import convert cmake ninja; do
    command -v "$tool" > /dev/null || { echo "check-native-sim: '$tool' not found" >&2; exit 2; }
done

# Each example is built, run and compared on its own. Its expected pixels are
# in examples/<name>/pixels.txt, one "x,y colour description" per line.
# EXTRA_CMAKE_ARGS: what the example needs beyond the defaults of qt-app/.
EXAMPLES="quick-min widgets-min clock-min plugins-min plugins-select-min"
[ -d "$QT_SOURCE_DIR/qtserialbus/src/plugins/canbus/zephyrcan" ] && EXAMPLES="$EXAMPLES canbus-min"
[ -f "$QT_SOURCE_DIR/qtserialport/src/serialport/qserialport_zephyr.cpp" ] \
    && EXAMPLES="$EXAMPLES serialport-min"
[ -d "$QT_SOURCE_DIR/qtsensors/src/plugins/sensors/zephyr" ] && EXAMPLES="$EXAMPLES sensors-min"
[ -d "$QT_SOURCE_DIR/qtserialbus/src/plugins/canbus/zephyrcan" ] \
    && [ -f "$QT_SOURCE_DIR/qtserialport/src/serialport/qserialport_zephyr.cpp" ] \
    && EXAMPLES="$EXAMPLES modbus-min"
# QtXml and QtSql are in qtbase; the Stage 1 install says whether it has them.
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Xml.a" ] && EXAMPLES="$EXAMPLES xml-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Sql.a" ] && EXAMPLES="$EXAMPLES sql-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Network.a" ] && EXAMPLES="$EXAMPLES websocket-min httpserver-min mqtt-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Coap.a" ] && EXAMPLES="$EXAMPLES coap-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Protobuf.a" ] && EXAMPLES="$EXAMPLES protobuf-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6WebChannel.a" ] && EXAMPLES="$EXAMPLES webchannel-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6RemoteObjects.a" ] && EXAMPLES="$EXAMPLES remoteobjects-min"
[ -f "$QT_SOURCE_DIR/qtconnectivity/src/bluetooth/qlowenergycontroller_zephyr.cpp" ] \
    && [ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Bluetooth.a" ] && EXAMPLES="$EXAMPLES ble-min ble-peripheral-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Scxml.a" ] && EXAMPLES="$EXAMPLES scxml-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6Core5Compat.a" ] && EXAMPLES="$EXAMPLES core5compat-min"
[ -f "$QT_ZEPHYR_PREFIX/plugins/imageformats/libqwebp.a" ] && EXAMPLES="$EXAMPLES imageformats-min"
[ -f "$QT_ZEPHYR_PREFIX/lib/libQt6OpcUa.a" ] && EXAMPLES="$EXAMPLES opcua-min"
# ONLY="name ..." runs just those examples (to work on one).
[ -z "${ONLY:-}" ] || EXAMPLES="$ONLY"
# A Qt Core application: no Qt GUI, QML or fonts.
CORE_ONLY="-DCONFIG_QT_GUI=n -DCONFIG_QT_QML=n -DCONFIG_QT_QUICK_CONTROLS=n -DCONFIG_QT_SVG=n
           -DCONFIG_QT_EMBEDDED_ROBOTO_FONT=n"
extra_args() {
    case "$1" in
    widgets-min) echo "-DCONFIG_QT_WIDGETS=y" ;;
    plugins-select-min) echo "-DCONFIG_QT_SVG=n" ;;
    # CAN_ACCEPT_RTR: Zephyr's controllers drop remote frames without it.
    canbus-min) echo "$CORE_ONLY -DCONFIG_QT_CANBUS=y -DCONFIG_CAN_FD_MODE=y -DCONFIG_CAN_ACCEPT_RTR=y" ;;
    # CONFIG_EMUL: Zephyr's emulated UART (zephyr,uart-emul) depends on it.
    serialport-min) echo "$CORE_ONLY -DCONFIG_QT_SERIALPORT=y -DCONFIG_EMUL=y
                          -DEXTRA_DTC_OVERLAY_FILE=$LAYER/examples/serialport-min/emul.overlay" ;;
    # The example's native_sim.conf says why it needs each setting.
    modbus-min) echo "$CORE_ONLY -DEXTRA_CONF_FILE=$LAYER/examples/modbus-min/native_sim.conf
                      -DEXTRA_DTC_OVERLAY_FILE=$LAYER/examples/modbus-min/emul.overlay" ;;
    websocket-min|httpserver-min|mqtt-min|coap-min|protobuf-min|webchannel-min|remoteobjects-min) echo "$CORE_ONLY" ;;
    scxml-min|core5compat-min|imageformats-min) echo "$CORE_ONLY" ;;
    # A qtopcua-for-zephyr with open62541's Zephyr architecture leaves
    # open62541 out of Stage 1; CONFIG_QT_OPCUA compiles it in the firmware.
    opcua-min) if grep -q '^/\*\*\*\* amalgamated original file "/arch/zephyr/eventloop_zephyr.c"' \
                       "$QT_SOURCE_DIR/qtopcua/src/3rdparty/open62541/open62541.c"; then
                   echo "$CORE_ONLY -DCONFIG_QT_OPCUA=y"
               else
                   echo "$CORE_ONLY"
               fi ;;
    sensors-min) echo "$CORE_ONLY -DCONFIG_QT_SENSORS=y
                       -DEXTRA_DTC_OVERLAY_FILE=$LAYER/examples/sensors-min/emul.overlay" ;;
    # 1 ms ticks: the example compares clocks to 2 ms.
    clock-min) echo "$CORE_ONLY -DCONFIG_SYS_CLOCK_TICKS_PER_SEC=1000" ;;
    xml-min) echo "$CORE_ONLY -DCONFIG_QT_XML=y" ;;
    sql-min) echo "$CORE_ONLY -DCONFIG_QT_SQL=y" ;;
    ble-min|ble-peripheral-min) echo "$CORE_ONLY -DEXTRA_CONF_FILE=$LAYER/examples/$1/bluetooth.conf" ;;
    esac
}

# The screen has the size of the simulated display (the board overlay:
# 1024x600), so the SDL window covers it and a screenshot coordinate is a
# scene coordinate.
Xvfb ":$XDISPLAY" -screen 0 1024x600x24 > /dev/null 2>&1 &
xvfb_pid=$!
trap 'kill $xvfb_pid 2> /dev/null' EXIT
sleep 1
kill -0 $xvfb_pid 2> /dev/null || { echo "check-native-sim: Xvfb did not start on :$XDISPLAY" >&2; exit 2; }

# True when every point of pixels.txt has its colour in the screenshot.
pixels_match() { # screenshot pixels.txt
    local x_y want what
    while read -r x_y want what; do
        case "$x_y" in ""|"#"*) continue ;; esac
        [ "$(convert "$1" -format "%[pixel:p{$x_y}]" info: 2> /dev/null)" = "$want" ] || return 1
    done < "$2"
    return 0
}

# A Bluetooth example (ble-*) needs a second device and a radio between
# them: its peer.py, in Bumble, simulates two LE controllers on one link
# (../examples/ble-common/zephyr_link.py), serves one over HCI on a TCP
# port and is the other device on the other. Zephyr's HCI driver on
# native_sim (zephyr,bt-hci-userchan) connects to such a port with
# --bt-dev=ip:port. ble_peer_start starts it and sets BT_ARGS for the
# example; ble_peer_stop ends it.
BLE_PORT="${BLE_PORT:-19101}"
# The crypto modules of a Bluetooth build (BT_MODULES): stop now, with a
# message that names a missing one, not in Kconfig later.
. "$HERE/bt-modules.sh"
case " $EXAMPLES " in *" ble-"*) bt_modules_check check-native-sim || exit 1 ;; esac
# The Python that has Bumble, or nothing.
bumble_python() {
    local py
    for py in ${BUMBLE_VENV:+"$BUMBLE_VENV/bin/python"} python3; do
        "$py" -c 'import bumble.device' 2> /dev/null && { echo "$py"; return; }
    done
}
ble_peer_start() { # dir bdir
    local i
    PYTHONPATH="$LAYER/examples/ble-common" "$(bumble_python)" "$1/peer.py" "$BLE_PORT" \
        > "$2/peer.log" 2>&1 &
    peer_pid=$!
    for i in $(seq 50); do
        ss -Hltn "sport = :$BLE_PORT" | grep -q . && break
        kill -0 $peer_pid 2> /dev/null || break
        sleep 0.2
    done
    if ! ss -Hltn "sport = :$BLE_PORT" | grep -q .; then
        echo "  FAIL peer.py does not listen on $BLE_PORT, log: $2/peer.log"
        ble_peer_stop
        return 1
    fi
    BT_ARGS="--bt-dev=127.0.0.1:$BLE_PORT"
}
ble_peer_stop() {
    [ -n "${peer_pid:-}" ] && { kill "$peer_pid" 2> /dev/null; wait "$peer_pid"; }
    peer_pid=
}

# Builds opcua-min's server with the host's compiler, from the example and
# the copy of open62541 in the Qt sources, starts it and waits until it
# listens. Sets opcua_server_pid.
start_opcua_server() { # example-dir build-dir
    local o62="$QT_SOURCE_DIR/qtopcua/src/3rdparty/open62541" i
    if ! cc -O1 -I"$o62" -I"$1" -o "$2/opcua-server" "$1/opcua_min_server_main.c" \
            "$1/opcua_min_server.c" "$o62/open62541.c" -lpthread -lm > "$2/server-build.log" 2>&1; then
        echo "check-native-sim: opcua-min: FAIL (host server build), log: $2/server-build.log"
        return 1
    fi
    "$2/opcua-server" > "$2/server.log" 2>&1 &
    opcua_server_pid=$!
    for i in $(seq 50); do
        (exec 3<> /dev/tcp/127.0.0.1/48400) 2> /dev/null && return 0
        sleep 0.2
    done
    kill "$opcua_server_pid" 2> /dev/null
    echo "check-native-sim: opcua-min: FAIL (the host server did not listen on 48400), log: $2/server.log"
    return 1
}

check_example() { # name
    local name="$1" dir bdir shot fail=0 got x_y want what modules="$LAYER"
    # A Bluetooth example: it has a peer.py.
    [ -e "$LAYER/examples/$name/peer.py" ] && modules="$LAYER;$BT_MODULES"
    dir="$LAYER/examples/$name"
    bdir="$BUILD_DIR/$name"
    mkdir -p "$bdir" || return 1
    shot="$bdir/$name.png"
    echo "== $name"

    # -DZEPHYR_MODULES, not ZEPHYR_EXTRA_MODULES: Zephyr reads the latter only
    # inside a west workspace, and native_sim needs no other module.
    echo "check-native-sim: building in $bdir"
    if ! { cmake -GNinja -S "$LAYER/qt-app" -B "$bdir" -DBOARD=native_sim/native/64 \
               -DZEPHYR_MODULES="$modules" -DQT_APP_DIR="$dir" \
               -DQT_HOST_PATH="$QT_HOST_PATH" $(extra_args "$name") \
           && ninja -C "$bdir"; } > "$bdir/build.log" 2>&1; then
        grep -n "CMake Error\|FAILED\|error:\|undefined reference" "$bdir/build.log" | head -20 >&2
        echo "check-native-sim: $name: FAIL (build), log: $bdir/build.log"
        return 1
    fi

    local run_args="" stop_at=20
    if [ -e "$dir/peer.py" ]; then
        if [ -z "$(bumble_python)" ]; then
            echo "check-native-sim: $name: SKIP (no Bumble: set BUMBLE_VENV to a venv with" \
                 "bumble, or have it in python3 on PATH)"
            return 0
        fi
        command -v ss > /dev/null || { echo "check-native-sim: $name: FAIL ('ss' not found)"; return 1; }
        ble_peer_start "$dir" "$bdir" || { echo "check-native-sim: $name: FAIL (peer)"; return 1; }
        run_args="$BT_ARGS" stop_at=30
    fi

    # opcua-min's server, as a program of the host (see the top).
    local server_pid=""
    if [ "$name" = opcua-min ]; then
        start_opcua_server "$dir" "$bdir" || return 1
        server_pid=$opcua_server_pid
    fi

    # -stop_at: the simulator ends by itself. Killing it instead makes Zephyr
    # print "programming error: nsif_cpu0_irq_raised_from_sw ...".
    if [ ! -e "$dir/pixels.txt" ]; then
        # Tests itself; it has 20 s (simulated, which native_sim runs in
        # real time; ble-* 30 s) to print PASS or FAIL.
        DISPLAY=":$XDISPLAY" timeout -k 5 "$RUN_SECS" "$bdir/zephyr/zephyr.exe" \
            -stop_at=$stop_at $run_args > "$bdir/run.log" 2>&1
        local run_rc=$?
        [ -e "$dir/peer.py" ] && ble_peer_stop
        grep -a ': yes\|: no' "$bdir/run.log" | sed 's/^/  /'
        if ! grep -aqx 'PASS' "$bdir/run.log"; then
            echo "  FAIL the test did not print PASS"
            fail=1
        fi
    else
        DISPLAY=":$XDISPLAY" timeout -k 5 "$RUN_SECS" "$bdir/zephyr/zephyr.exe" -stop_at=12 \
            > "$bdir/run.log" 2>&1 &
        local exe_pid=$!
        # Wait for the frame, not for a fixed time. Under host load the
        # simulator can start seconds late: in one gate run SDL showed its
        # window only after about 10 s, and the screenshot at 8 s was the
        # empty (black) root window. Simulated time never runs ahead of real
        # time, so -stop_at=12 keeps the simulator alive for at least 12 s.
        # A screenshot every second while it runs (at most 60 s): the frame
        # must appear, and once it is there it must stay; a screenshot that
        # loses it is kept and fails. One taken while the simulator exits
        # does not count. The process being alive does not show that: at
        # -stop_at native_sim prints "Stopped at" (stdout is line buffered),
        # then nsi_exit() runs the ON_EXIT tasks, and the SDL display's task
        # destroys the window before the process ends. A screenshot in that
        # gap is black while the process still runs (seen once in a gate:
        # "the frame went away after 10 good screenshots", with "Stopped at
        # 12.000s" and exit code 0). So a screenshot without the frame counts
        # only if the log has no "Stopped at" after it was taken.
        local deadline=$((SECONDS + 60)) matches=0 lost=0 poll="$bdir/poll.png"
        rm -f "$bdir/last-good.png"
        sleep 2
        while kill -0 $exe_pid 2> /dev/null && [ $SECONDS -lt $deadline ]; do
            DISPLAY=":$XDISPLAY" import -window root "$poll" 2>> "$bdir/run.log"
            if pixels_match "$poll" "$dir/pixels.txt"; then
                matches=$((matches + 1))
                cp "$poll" "$shot"; cp "$poll" "$bdir/last-good.png"
            elif [ $matches -eq 0 ]; then
                cp "$poll" "$shot"
            else
                if ! grep -aq '^Stopped at ' "$bdir/run.log"; then
                    lost=1; cp "$poll" "$shot"
                fi
                break
            fi
            sleep 1
        done
        rm -f "$poll"
        wait $exe_pid
        local run_rc=$?

        while read -r x_y want what; do
            case "$x_y" in ""|"#"*) continue ;; esac
            got="$(convert "$shot" -format "%[pixel:p{$x_y}]" info: 2> /dev/null)"
            if [ "$got" = "$want" ]; then echo "  ok   $what at $x_y: $got"
            else echo "  FAIL $what at $x_y: $got, expected $want"; fail=1; fi
        done < "$dir/pixels.txt"
        if [ $lost -eq 1 ]; then
            echo "  FAIL the frame went away after $matches good screenshots"; fail=1
        elif [ $matches -eq 1 ]; then
            echo "  FAIL the frame was on the screen in one screenshot only"; fail=1
        fi
    fi

    if [ -n "$server_pid" ]; then
        kill "$server_pid" 2> /dev/null
        wait "$server_pid" 2> /dev/null
    fi
    if [ $run_rc -eq 124 ] || [ $run_rc -eq 137 ]; then
        echo "  FAIL $name: stopped after $RUN_SECS s (wall clock), the last lines of its output:"
        tail -n 5 "$bdir/run.log" | sed 's/^/    /'
        fail=1
    elif [ $run_rc -ne 0 ]; then
        echo "  FAIL zephyr.exe exited with $run_rc"; fail=1
    fi
    if grep -q "programming error\|FATAL\|ASSERT" "$bdir/run.log"; then
        echo "  FAIL the run log has an error:"; grep "programming error\|FATAL\|ASSERT" "$bdir/run.log" | head -5; fail=1
    fi
    # A test that checks itself has no screenshot; its log is what it said.
    local what="screenshot: $shot"
    [ -e "$dir/pixels.txt" ] || what="log: $bdir/run.log"
    # The next run of the same example writes over run.log and the
    # screenshot (and tools/check.sh removes BUILD_DIR first), so a failed
    # run's evidence is copied under names of its own: twice a failure
    # could not be explained because a later run had replaced its files.
    if [ $fail -ne 0 ] && [ -e "$bdir/run.log" ]; then
        local keep
        keep="$FAILED_DIR/$name-$(date -u +%Y%m%dT%H%M%SZ)-$$"
        if mkdir -p "$FAILED_DIR" && cp "$bdir/run.log" "$keep-run.log"; then
            [ -e "$dir/pixels.txt" ] && [ -e "$shot" ] && cp "$shot" "$keep-last.png"
            [ -e "$bdir/last-good.png" ] && cp "$bdir/last-good.png" "$keep-last-good.png"
            what="$what, kept as $keep-*"
        fi
    fi
    if [ $fail -eq 0 ]; then echo "check-native-sim: $name: PASS ($what)"
    elif [ -e "$dir/pixels.txt" ]; then echo "check-native-sim: $name: FAIL ($what, log: $bdir/run.log)"
    else echo "check-native-sim: $name: FAIL ($what)"; fi
    return $fail
}

status=0
for name in $EXAMPLES; do check_example "$name" || status=1; done
if [ $status -eq 0 ]; then echo "check-native-sim: PASS"; else echo "check-native-sim: FAIL"; fi
exit $status
