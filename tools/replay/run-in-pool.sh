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
#   LEASE_WAIT  seconds to wait for a machine when the pool is full (default 7200)
#   MIN_MEM_GIB memory a machine must have to be used (default 8)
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

SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
holder="replay-$(echo "$ARGS" | tr ' ' '-')"
env_id=""
agent_started=0
cleanup() {
    [ -n "$env_id" ] && orion pool release "$POOL" "$env_id" "${1:---failure}" > /dev/null 2>&1
    [ $agent_started -eq 1 ] && ssh-agent -k > /dev/null 2>&1
}
trap cleanup EXIT

# One machine that can build Qt: leased, up, reachable by SSH, with
# MIN_MEM_GIB of memory. Sets env_id, host and port; fails with a message.
# A full pool answers 409 and keeps the request in its queue; asking again
# with the same holder keeps that place.
get_machine() {
    local lease member endpoint mem
    while :; do
        lease="$(orion pool lease "$POOL" --holder "$holder" --ttl 21600 2>&1 | tail -1)"
        case "$lease" in *"409"*"is full"*) ;; *) break ;; esac
        [ "$waited" -lt "${LEASE_WAIT:-7200}" ] || break
        [ "$waited" -eq 0 ] && echo "run-in-pool: the pool is full; waiting for a machine" >&2
        sleep 60; waited=$((waited + 60))
    done
    case "${lease%% *}" in *-*-*-*-*) ;; *) echo "run-in-pool: no machine: $lease" >&2; return 2 ;; esac
    env_id="${lease%% *}"
    member="$(echo "$lease" | awk '{ print $2 }')"
    # The lease answers before the machine is up (a host may first fetch
    # the image): wait up to 30 minutes for its SSH endpoint. A lease that
    # is not placed yet names its member "?"; the name comes with the
    # machine, under the lease's id. A machine can be "running" before it
    # has an endpoint ("-").
    endpoint=""
    for _ in $(seq 180); do
        case "$member" in ""|"?")
            member="$(orion ls --json 2> /dev/null | python3 -c '
import json, sys
for e in json.load(sys.stdin):
    if e.get("id") == sys.argv[1]: print(e.get("name") or "")' "$env_id")" ;;
        esac
        endpoint="$(orion pool status "$POOL" 2> /dev/null | awk -v m="$member" 'm != "" && $1 == m && $4 == "running" && $NF ~ /:[0-9]+$/ { print $NF }')"
        [ -n "$endpoint" ] && break
        sleep 10
    done
    [ -n "$endpoint" ] || { echo "run-in-pool: $member did not come up" >&2; return 1; }
    host="${endpoint%:*}"; port="${endpoint##*:}"
    # "running" comes before sshd answers; wait up to five minutes for it.
    # The memory is read in the same call: a Hyper-V host that is short of
    # memory starts its guest with 1 GiB whatever was asked, and a Qt build
    # dies there.
    for _ in $(seq 30); do
        # shellcheck disable=SC2086
        mem="$(ssh $SSH_OPTS -o ConnectTimeout=10 -o BatchMode=yes -p "$port" "$host" \
            "awk '/MemTotal/ { print int(\$2 / 1048576) }' /proc/meminfo" 2> /dev/null)" && break
        sleep 10
    done
    [ -n "$mem" ] || { echo "run-in-pool: cannot reach $member ($endpoint) by SSH" >&2; return 1; }
    [ "$mem" -ge "${MIN_MEM_GIB:-8}" ] || { echo "run-in-pool: $member has $mem GiB of memory" >&2; return 1; }
}

waited=0
for try in 1 2 3 4 5; do
    get_machine && break
    rc=$?
    [ -n "$env_id" ] && orion pool release "$POOL" "$env_id" --failure > /dev/null 2>&1
    env_id=""
    [ $rc -eq 2 ] && exit 2
    [ "$try" -lt 5 ] || { echo "run-in-pool: no usable machine after 5 tries" >&2; exit 2; }
    echo "run-in-pool: gave it back; asking for another" >&2
    sleep 30
done

forward=""
if [ "${PUSH:-1}" = 1 ]; then
    eval "$(ssh-agent -s)" > /dev/null && agent_started=1
    # shellcheck disable=SC2086
    ssh-add -q ${SSH_KEY:-} || { echo "run-in-pool: no SSH key to push with" >&2; exit 2; }
    forward="-A"
fi

# shellcheck disable=SC2086,SC2029
ssh $forward $SSH_OPTS -o ServerAliveInterval=30 -p "$port" "$host" "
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
# The machine is given back below; bring the logs of a failed run home first.
if [ $rc -ne 0 ]; then
    logs="$(mktemp -d "${TMPDIR:-/tmp}/replay-logs.XXXXXX")"
    # shellcheck disable=SC2086
    scp -q $SSH_OPTS -P "$port" \
        "$host:replay.log" "$host:q6z/replay/check.log" "$logs/" 2> /dev/null
    # What each example printed and drew on native_sim: a failed comparison
    # cannot be explained from check.log alone (quick-min drew nothing on
    # 2026-12-14, and its run.log was gone with the machine).
    # shellcheck disable=SC2029,SC2086
    ssh $SSH_OPTS -p "$port" "$host" \
        'cd q6z/replay/check/check 2> /dev/null && tar cf - */run.log */build.log */*.png 2> /dev/null' \
        2> /dev/null | tar xf - -C "$logs" 2> /dev/null
    echo "run-in-pool: logs of the failed run: $logs" >&2
fi
trap - EXIT
if [ $rc -eq 0 ]; then cleanup --success; else cleanup --failure; fi
exit $rc
