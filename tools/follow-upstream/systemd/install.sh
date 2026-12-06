#!/bin/bash
# install.sh <orion url> [fork checkout]...: install and enable the nightly
# follow-upstream timer for the calling user (see the .service file).
set -eu
url="${1:?usage: install.sh <orion url> [fork checkout]...}"; shift
here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
units="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
[ -d "$units" ] || { echo "install: $units does not exist" >&2; exit 1; }
sed -e "s|@REPO@|$repo|" -e "s|@ORION_URL@|$url|" -e "s|@CLONES@|$*|" \
    "$here/qt6-for-zephyr-follow.service" > "$units/qt6-for-zephyr-follow.service"
cp "$here/qt6-for-zephyr-follow.timer" "$units/"
systemctl --user daemon-reload
systemctl --user enable --now qt6-for-zephyr-follow.timer
systemctl --user list-timers --no-pager qt6-for-zephyr-follow.timer
