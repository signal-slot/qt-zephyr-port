# stage1-modules.sh: sourced by the build-qt-zephyr-*.sh scripts.
#
# stage1_module_opts <QT_SOURCE_DIR> <modules, separated by ";">
# sets STAGE1_MODULE_OPTS to -DBUILD_<module>=ON or OFF for every module
# in the .gitmodules of QT_SOURCE_DIR: ON for the modules given, OFF for
# the others. qtdeclarative and qtsvg are left out: the scripts always
# set them ON.
#
# Why: Qt's configure adds the dependencies of the modules it builds by
# itself, the optional ones ("recommends" in .gitmodules) too, unless
# BUILD_<dependency> is OFF. That built modules nobody asked for, and
# some cannot build for Zephyr: qtwebchannel recommends qtwebsockets,
# which needs QtNetwork, and a Stage 1 without QtNetwork stopped at
# configure (2026-12-29). qtdeclarative pulls qtshadertools, whose target
# libraries need libstdc++ threads that the single-threaded builds do not
# have (qtdeclarative needs only the host qsb, from QT_HOST_PATH). With
# every module set, a required dependency that is not in the list stops
# the configure with a message that names it, instead of being built.
stage1_module_opts() {
    local src="$1" modules="$2" m
    if [ ! -f "$src/.gitmodules" ]; then
        echo "stage1-modules.sh: $src has no .gitmodules" >&2
        return 1
    fi
    STAGE1_MODULE_OPTS=()
    for m in $(sed -n 's/^\[submodule "\(.*\)"\]$/\1/p' "$src/.gitmodules"); do
        case "$m" in qtdeclarative|qtsvg) continue ;; esac
        case ";$modules;" in
            *";$m;"*) STAGE1_MODULE_OPTS+=("-DBUILD_$m=ON") ;;
            *) STAGE1_MODULE_OPTS+=("-DBUILD_$m=OFF") ;;
        esac
    done
}
