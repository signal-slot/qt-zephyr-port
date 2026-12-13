#!/bin/bash
# run-in-pool.sh <dev|X.Y|X.Y.Z> [<from>], run-in-pool.sh pick <X.Y>: one run of replay.sh in a machine
# of the orion pool.
#
# Borrows a machine of the pool qt6-for-zephyr, clones this repository there
# (branch main, from GitHub), runs tools/replay/replay.sh with
# PUSH=1 and gives the machine back. Nothing is built on the calling host.
#
# The pushes go out from the machine with the caller's SSH key, through a
# forwarded agent that lives only for this run: the key itself never leaves
# the host. The key must be allowed to push to the port's repositories.
# A release makes new tags; dev and X.Y replace our branch of that name; a
# pick adds to it (see replay.sh).
#
# Environment:
#   ORION_URL   the orion server (required by the orion command line)
#   SSH_KEY     private key to push with (default: ssh-add's default keys)
#   PUSH        0: replay and check only (default 1)
#   CHECK       0: replay only (then nothing is pushed either)
#
# Exit status: replay.sh's. The report is printed at the end.

set -u
POOL=qt6-for-zephyr
[ $# -ge 1 ] || { echo "usage: run-in-pool.sh <dev|X.Y|X.Y.Z> [<from>]  or  run-in-pool.sh pick <X.Y>" >&2; exit 2; }
for a in "$@"; do
    case "$a" in dev|pick) ;; *[!0-9.]*|"") echo "run-in-pool: give dev, a branch X.Y, a release X.Y.Z, or pick <X.Y>" >&2; exit 2 ;; esac
done
ARGS="$*"
: "${ORION_URL:?set ORION_URL to the orion server}"
command -v orion > /dev/null || { echo "run-in-pool: the orion command is not on PATH" >&2; exit 2; }

lease="$(orion pool lease "$POOL" --holder replay --ttl 21600 2>&1 | tail -1)"
env_id="${lease%% *}"
member="$(echo "$lease" | awk '{ print $2 }')"
case "$env_id" in *-*-*-*-*) ;; *) echo "run-in-pool: no machine: $lease" >&2; exit 2 ;; esac
agent_started=0
cleanup() {
    orion pool release "$POOL" "$env_id" "${1:---failure}" > /dev/null 2>&1
    [ $agent_started -eq 1 ] && ssh-agent -k > /dev/null 2>&1
}
trap cleanup EXIT

# The lease answers before the machine is up: wait for its SSH endpoint.
endpoint=""
for _ in $(seq 60); do
    endpoint="$(orion pool status "$POOL" 2> /dev/null | awk -v m="$member" '$1 == m && $4 == "running" { print $NF }')"
    [ -n "$endpoint" ] && break
    sleep 10
done
[ -n "$endpoint" ] || { echo "run-in-pool: the machine did not come up" >&2; exit 2; }
host="${endpoint%:*}"; port="${endpoint##*:}"

forward=""
if [ "${PUSH:-1}" = 1 ]; then
    eval "$(ssh-agent -s)" > /dev/null && agent_started=1
    # shellcheck disable=SC2086
    ssh-add -q ${SSH_KEY:-} || { echo "run-in-pool: no SSH key to push with" >&2; exit 2; }
    forward="-A"
fi

# shellcheck disable=SC2086,SC2029
ssh $forward -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    -o ServerAliveInterval=30 -p "$port" "$host" "
    set -e
    mkdir -p ~/.ssh && ssh-keyscan -t ed25519 github.com >> ~/.ssh/known_hosts 2> /dev/null
    git clone -q --depth 1 https://github.com/signal-slot/qt-zephyr-port.git ~/qt-zephyr-port
    set +e
    Q6Z_WORK=\$HOME/q6z PUSH='${PUSH:-1}' CHECK='${CHECK:-1}' ~/qt-zephyr-port/tools/replay/replay.sh $ARGS > ~/replay.log 2>&1
    rc=\$?
    cat ~/q6z/replay/report
    [ \$rc -eq 0 ] || tail -5 ~/replay.log
    exit \$rc"
rc=$?
trap - EXIT
if [ $rc -eq 0 ]; then cleanup --success; else cleanup --failure; fi
exit $rc
