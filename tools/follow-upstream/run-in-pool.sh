#!/bin/bash
# run-in-pool.sh: one run of follow.sh in a machine of the orion pool.
#
# Borrows a machine of the pool qt6-for-zephyr, clones this repository there
# (branch main, from GitHub), runs tools/follow-upstream/follow.sh with
# PUSH=1 and gives the machine back. Nothing is built on the calling host.
#
# The pushes go out from the machine with the caller's SSH key, through a
# forwarded agent that lives only for this run: the key itself never leaves
# the host. The key must be allowed to push to the port's repositories.
#
# Environment:
#   ORION_URL   the orion server (required by the orion command line)
#   TARGETS     passed to follow.sh (default: every branch)
#   SSH_KEY     private key to push with (default: ssh-add's default keys)
#   PUSH        0: replay and check only (default 1)
#   CLONES      checkouts of the forks on this host to bring to the pushed
#               branches afterwards (e.g. the ones connected starts work
#               from), separated by spaces. A checkout is moved only when it
#               is clean and has no change of its own: every commit it has
#               beyond the new branch is, by subject, already in that branch.
#
# Exit status: follow.sh's. The report is printed at the end.

set -u
POOL=qt6-for-zephyr
: "${ORION_URL:?set ORION_URL to the orion server}"
command -v orion > /dev/null || { echo "run-in-pool: the orion command is not on PATH" >&2; exit 2; }

lease="$(orion pool lease "$POOL" --holder follow-upstream --ttl 21600 2>&1 | tail -1)"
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
    Q6Z_WORK=\$HOME/q6z TARGETS='${TARGETS:-}' PUSH='${PUSH:-1}' ~/qt-zephyr-port/tools/follow-upstream/follow.sh > ~/follow.log 2>&1
    rc=\$?
    cat ~/q6z/follow/report
    [ \$rc -eq 0 ] || tail -5 ~/follow.log
    exit \$rc"
rc=$?

# A moving branch was replaced, so a checkout that follows it cannot be
# pulled: put it on the new branch, unless that would lose something.
for clone in ${CLONES:-}; do
    b="$(git -C "$clone" symbolic-ref -q --short HEAD)" || { echo "run-in-pool: $clone: not on a branch, left alone"; continue; }
    git -C "$clone" fetch -q origin || { echo "run-in-pool: $clone: cannot fetch, left alone"; continue; }
    git -C "$clone" rev-parse -q --verify "origin/$b" > /dev/null || continue
    [ "$(git -C "$clone" rev-parse HEAD)" = "$(git -C "$clone" rev-parse "origin/$b")" ] && continue
    if [ -n "$(git -C "$clone" status --porcelain --untracked-files=no)" ]; then
        echo "run-in-pool: $clone: has uncommitted changes, left alone"; continue
    fi
    own="$(git -C "$clone" log --no-merges --format=%s "origin/$b..HEAD" | sort -u \
           | grep -vxFf <(git -C "$clone" log --no-merges --format=%s -500 "origin/$b") | head -3)"
    if [ -n "$own" ]; then
        echo "run-in-pool: $clone: has commits that are not in origin/$b, left alone: $own"; continue
    fi
    git -C "$clone" checkout -q -B "$b" "origin/$b" && echo "run-in-pool: $clone: $b is now origin/$b"
done

trap - EXIT
if [ $rc -eq 0 ]; then cleanup --success; else cleanup --failure; fi
exit $rc
