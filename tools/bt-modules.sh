# bt-modules.sh: sourced by check-native-sim.sh and check-rt1170-link.sh.
#
# Zephyr's Bluetooth host over HCI needs a PSA Crypto provider: its random
# numbers (bt_rand(), for the identity address) and AES come from PSA
# (BT_HOST_CRYPTO) unless Zephyr's own controller is in the build. The
# provider is the Zephyr modules mbedtls and tf-psa-crypto. Without them
# a Bluetooth build stops in Kconfig on PSA_CRYPTO, far from the cause
# (seen on a VM of an older image, 2026-12-29).
BT_MODULES="${BT_MODULES:-/opt/zephyr-modules/mbedtls;/opt/zephyr-modules/tf-psa-crypto}"

# bt_modules_check <name of the check>: says which of BT_MODULES is
# missing, where west.yml pins it and which image has it; fails if one is.
bt_modules_check() {
    local m name rev missing=0 modules
    IFS=';' read -r -a modules <<< "$BT_MODULES"
    for m in "${modules[@]}"; do
        [ -f "$m/zephyr/module.yml" ] && continue
        name="$(basename "$m")"
        rev="$(grep -A3 "name: $name\$" "$ZEPHYR_BASE/west.yml" | sed -n 's/^ *revision: //p' | head -1)"
        echo "$1: FAIL: no Zephyr module at $m (zephyr/module.yml);" \
             "the Bluetooth examples (ble-*) need $name${rev:+ at $rev, as $ZEPHYR_BASE/west.yml pins it}," \
             "the PSA Crypto provider of Zephyr's Bluetooth host. The orion image" \
             "ubuntu+qt6-for-zephyr@20261229-0425 (orion-recipes 695f7b8) and later have it" \
             "in /opt/zephyr-modules; on an older VM, lease a new one. Or set BT_MODULES to the" \
             "modules, separated by \";\"." >&2
        missing=1
    done
    return $missing
}
