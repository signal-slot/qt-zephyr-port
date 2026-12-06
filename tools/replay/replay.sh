#!/bin/bash
# replay.sh <dev|version> [<from>]: put the port commits on upstream.
#
# qt6-for-zephyr and its module forks have one branch and a tag per release:
#
#   dev       upstream's dev plus the port commits. Work lands here.
#   v6.12.1   upstream's tag v6.12.1 plus the port commits. People who use
#             the port take a tag, so a tag never moves and this script
#             never replaces one.
#
# replay.sh dev        upstream's dev has moved on: put dev's port commits on
#                      its head and replace our dev (only if our dev is still
#                      the commit that was read).
# replay.sh 6.12.2     upstream tagged a release: take the port commits of
#                      our newest tag below it (v6.12.1), add what dev has
#                      gained since, put them on upstream's tag v6.12.2 and
#                      create our tag v6.12.2. dev is not touched.
#
# A release is not made from dev's commits alone: upstream's dev and a
# release differ around the lines the port touches, so a port commit that
# fits dev does not apply to a release, while the one of the release before
# does. What dev gained is found by subject: a port commit of dev whose
# subject no port commit of that tag has.
#
# Steps:
#   1. Forks (qtbase, qtdeclarative, qtquick3d, qtshadertools): the port
#      commits, put on the target.
#   2. qt6-for-zephyr: upstream qt5 at the target plus one commit that points
#      the four modules at the forks.
#   3. Check with tools/check.sh (Qt builds for native_sim, the examples draw
#      what they should).
#   4. Push (PUSH=1), the forks first.
#
# With <from>, the port commits are those of our tag v<from> and nothing
# else. That is for the first dev (replay.sh dev 6.12.1) and for trying the
# script: with a <version> that has a tag already, the script pushes nothing
# and only says, per fork, whether those port commits on upstream's
# v<version> give the same files as our tag has.
#
# A replay that stops at a conflict, or a failed check, pushes nothing and
# the script exits 1. Known conflicts are resolved by resolve.py; an unknown
# one is never guessed.
#
# In the clones, upstream's refs are refs/upstream/* and our tags are
# refs/ours/*: the tags have the same names and are different commits.
#
# Run it in a machine of the orion pool qt6-for-zephyr (run-in-pool.sh). To
# push, the machine needs the caller's SSH agent (ssh -A). A person starts
# it and reads the report; it is not for unattended runs.
#
# Environment:
#   Q6Z_WORK   work directory (required)
#   PUSH       1: push what passed. Otherwise nothing leaves the machine.
#   CHECK      0: skip step 3 (then nothing is pushed either)
#   ZEPHYR_BASE, and what tools/check.sh needs
#   ORIGIN_BASE, PUSH_BASE   where our repositories are read from and pushed
#              to (default: GitHub). For a rehearsal against copies.

set -u
HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(cd "$HERE/../.." && pwd)"
: "${Q6Z_WORK:?set Q6Z_WORK to a work directory}"
is_release() { case "$1" in [0-9]*.[0-9]*.[0-9]*) return 0 ;; esac; return 1; }
T="${1:?usage: replay.sh <dev|version> [<from>]   (for example: dev, or 6.12.2)}"
FROM="${2:-}"
# SRC_TAG: the release whose tag of ours the port commits are read from; empty: dev.
# DEV_EXTRA: 1: add the port commits dev has and that tag has not.
SRC_TAG="$FROM"; DEV_EXTRA=0
[ "$T" = dev ] || is_release "$T" || { echo "replay: $T is neither dev nor a release version (X.Y.Z)" >&2; exit 2; }
# What the port commits are put on, and its name in messages.
if [ "$T" = dev ]; then UP_REF=refs/upstream/dev; UP_SHORT=dev; else UP_REF="refs/upstream/v$T"; UP_SHORT="v$T"; fi
UP_NAME="upstream's $UP_SHORT"
W="$Q6Z_WORK/replay"
FORKS="qtbase qtdeclarative qtquick3d qtshadertools"
# The modules the check builds from the forks (Qt Quick 3D is not in it).
CHECKED="qtbase qtdeclarative qtshadertools"
ORG=signal-slot
ORIGIN_BASE="${ORIGIN_BASE:-https://github.com/$ORG}"
PUSH_BASE="${PUSH_BASE:-git@github.com:$ORG}"
mkdir -p "$W" || exit 2
: > "$W/report"

say()    { echo "replay: $*"; }
report() { echo "$*" | tee -a "$W/report"; }
declare -A FAILED MADE EXISTS SRC   # <repo> -> reason / 1 (made) / 1 (our tag was there) / commit the port commits were read from (forks)

# ---- clones ---------------------------------------------------------------
clone() { # <dir> <origin name> <upstream name>
    local d="$W/$1.git"
    if [ ! -d "$d" ]; then
        git init -q --bare "$d" || return 1
        git -C "$d" remote add origin "$ORIGIN_BASE/$2.git"
        git -C "$d" config remote.origin.pushurl "$PUSH_BASE/$2.git"
        git -C "$d" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
        git -C "$d" config --add remote.origin.fetch '+refs/tags/*:refs/ours/*'
        git -C "$d" config remote.origin.tagOpt --no-tags
        git -C "$d" config remote.origin.promisor true
        git -C "$d" config remote.origin.partialclonefilter blob:none
        git -C "$d" remote add upstream "https://github.com/qt/$3.git"
        git -C "$d" config remote.upstream.tagOpt --no-tags
        git -C "$d" config remote.upstream.promisor true
        git -C "$d" config remote.upstream.partialclonefilter blob:none
    fi
    git -C "$d" fetch -q --prune --filter=blob:none origin || return 1
    local refs="+refs/heads/dev:refs/upstream/dev"
    [ "$T" = dev ] || refs="$refs +refs/tags/v$T:refs/upstream/v$T"
    [ -z "$SRC_TAG" ] || refs="$refs +refs/tags/v$SRC_TAG:refs/upstream/v$SRC_TAG"
    # shellcheck disable=SC2086
    git -C "$d" fetch -q --filter=blob:none upstream $refs
}

# The commit of upstream's dev our dev is built on; what dev has after it are
# its port commits. Prints the commit, or the reason and returns 1.
dev_base() { # <clone>
    local d="$1" base n
    base="$(git -C "$d" merge-base refs/remotes/origin/dev refs/upstream/dev)" || { echo "dev has no common history with upstream's dev"; return 1; }
    # A dev that is not on upstream's dev shares only an old commit with it,
    # and everything after that would be taken for the port.
    n="$(git -C "$d" rev-list --count --no-merges "$base..refs/remotes/origin/dev")"
    [ "$n" -le 200 ] || { echo "dev is not on upstream's dev ($n commits after the last shared one)"; return 1; }
    echo "$base"
}
# keyed <clone> <commit>...: one "commit<TAB>key" line per commit. The key
# tells that two commits on different upstreams are the same change: the
# subject, and which occurrence of that subject it is in the list. A patch id
# would not do: it changes when a conflict was resolved.
keyed() {
    local d="$1" c s; shift
    declare -A count=()
    for c in "$@"; do
        s="$(git -C "$d" log -1 --format=%s "$c")"
        count[$s]=$(( ${count[$s]:-0} + 1 ))
        printf '%s\t%s#%s\n' "$c" "$s" "${count[$s]}"
    done
}

# ---- step 1: one fork -------------------------------------------------------
# Leaves the result as the local branch new/<version>.
replay() { # <module>
    local m="$1" d="$W/$1.git" up base src port extra="" c wt n=0 fixed=0 dropped=0 how
    up="$(git -C "$d" rev-parse -q --verify "$UP_REF^{commit}")" || { FAILED[$m]="no $UP_NAME"; return; }
    src="$(git -C "$d" rev-parse -q --verify "$SRC_REF^{commit}")" || { FAILED[$m]="the fork has no $SRC_NAME"; return; }
    if [ -n "$SRC_TAG" ]; then
        base="$(git -C "$d" rev-parse -q --verify "refs/upstream/v$SRC_TAG^{commit}")" || { FAILED[$m]="upstream has no tag v$SRC_TAG"; return; }
        [ "$(git -C "$d" merge-base "$src" "$base")" = "$base" ] || { FAILED[$m]="$SRC_NAME is not on upstream's v$SRC_TAG"; return; }
    else
        base="$(dev_base "$d")" || { FAILED[$m]="$base"; return; }
    fi
    SRC[$m]="$src"
    port="$(git -C "$d" rev-list --reverse --no-merges --topo-order "$base..$src")"
    if [ $DEV_EXTRA -eq 1 ]; then
        local db k; declare -A have=()
        db="$(dev_base "$d")" || { FAILED[$m]="$db"; return; }
        # shellcheck disable=SC2086
        while IFS=$'\t' read -r c k; do have[$k]=1; done < <(keyed "$d" $port)
        # shellcheck disable=SC2046
        while IFS=$'\t' read -r c k; do [ -n "${have[$k]:-}" ] || extra="$extra $c"; done \
            < <(keyed "$d" $(git -C "$d" rev-list --reverse --no-merges --topo-order "$db..refs/remotes/origin/dev"))
    fi
    [ "$T" != dev ] && git -C "$d" rev-parse -q --verify "refs/ours/v$T" > /dev/null && EXISTS[$m]=1
    if [ "$T" = dev ] && [ "$base" = "$up" ]; then
        # Our dev is on upstream's head already.
        git -C "$d" branch -q -D "new/$T" 2> /dev/null; git -C "$d" branch -q "new/$T" "$src"
        MADE[$m]=1; return
    fi
    # What an earlier run left: its work tree holds the branch new/<version>.
    wt="$W/wt-$m"
    git -C "$d" worktree remove --force "$wt" 2> /dev/null; rm -rf "$wt"
    git -C "$d" worktree prune
    git -C "$d" branch -q -D "new/$T" 2> /dev/null

    git -C "$d" worktree add -q -b "new/$T" "$wt" "$up" || { FAILED[$m]="cannot check out v$T"; return; }
    for c in $port $extra; do
        how=clean
        if ! git -C "$wt" cherry-pick -n --allow-empty "$c" > /dev/null 2>&1; then
            if (cd "$wt" && python3 "$HERE/resolve.py"); then how=fixed
            else
                FAILED[$m]="conflict at $(git -C "$d" log -1 --format='%h %s' "$c" | cut -c1-70) in: $(git -C "$wt" diff --name-only --diff-filter=U | tr '\n' ' ')"
                git -C "$wt" cherry-pick --abort 2> /dev/null; git -C "$wt" reset -q --hard
                return
            fi
        fi
        if git -C "$wt" diff --cached --quiet; then
            dropped=$((dropped + 1)); git -C "$wt" cherry-pick --quit 2> /dev/null; continue
        fi
        git -C "$wt" commit -q -C "$c" || { FAILED[$m]="cannot commit $c"; return; }
        git -C "$wt" cherry-pick --quit 2> /dev/null
        n=$((n + 1)); [ $how = fixed ] && fixed=$((fixed + 1))
    done
    MADE[$m]=1
    report "$m $T: $n port commits of $SRC_NAME on $UP_NAME $(git -C "$d" rev-parse --short=10 "$up") ($(echo $extra | wc -w) of them new from dev, $fixed with a known conflict resolved, $dropped empty and dropped)"
    if [ -n "${EXISTS[$m]:-}" ]; then
        if [ "$(git -C "$d" rev-parse "new/$T^{tree}")" = "$(git -C "$d" rev-parse "refs/ours/v$T^{tree}")" ]; then
            report "$m $T: our tag v$T exists and has the same files"
        else
            report "$m $T: our tag v$T exists and its files DIFFER from the port commits of $SRC_NAME on $UP_NAME"
        fi
    fi
}

# ---- step 2: qt6-for-zephyr --------------------------------------------------
super() {
    local t="$T" d="$W/super.git" id=super up wt m sha msg
    up="$(git -C "$d" rev-parse -q --verify "$UP_REF^{commit}")" || { FAILED[$id]="upstream qt5 has no $UP_SHORT"; return; }
    [ "$T" != dev ] && git -C "$d" rev-parse -q --verify "refs/ours/v$T" > /dev/null && EXISTS[$id]=1
        for m in $FORKS; do
        [ -z "${FAILED[$m]:-}" ] || { FAILED[$id]="$m was not replayed"; return; }
    done
    wt="$W/wt-super"
    git -C "$d" worktree remove --force "$wt" 2> /dev/null; rm -rf "$wt"
    git -C "$d" worktree prune
    git -C "$d" branch -q -D "new/$t" 2> /dev/null
    git -C "$d" worktree add -q -b "new/$t" "$wt" "$up" || { FAILED[$id]="cannot check out upstream qt5"; return; }
    # .gitmodules: upstream's, the four forks by name, and the relative URLs
    # of the other modules made absolute (they would resolve against this
    # fork's GitHub organization).
    # shellcheck disable=SC2086
    python3 - "$wt/.gitmodules" dev $FORKS <<'PY'
import re, sys
path, branch, forks = sys.argv[1], sys.argv[2], sys.argv[3:]
out = []; name = None
for line in open(path):
    m = re.match(r'\[submodule "(.*)"\]', line)
    if m: name = m.group(1)
    u = re.match(r'(\s*url = )\.\./(.*)\n', line)
    if u:
        line = f'{u.group(1)}../{name}-for-zephyr.git\n' if name in forks else f'{u.group(1)}https://code.qt.io/qt/{u.group(2)}\n'
    if name in forks and re.match(r'\s*branch = ', line):
        line = re.sub(r'branch = .*', f'branch = {branch}', line)
    out.append(line)
open(path, 'w').writelines(out)
PY
    msg="Submodules: the Zephyr forks of qtbase, qtdeclarative, qtquick3d and qtshadertools

This is the only change this repository makes to upstream qt5: the
four modules that carry Zephyr changes come from their forks
(../<module>-for-zephyr.git): $UP_NAME with the port
commits on top. Every other module stays at the commit upstream
qt5 pins. The relative URLs are made absolute, because they would
resolve against this fork's GitHub organization.

Nothing here names a board. The Zephyr module, the per-board build
scripts and the firmware examples are in the Zephyr layer repository,
github.com/$ORG/qt-zephyr-port.
"
    for m in $FORKS; do
        sha="$(git -C "$W/$m.git" rev-parse "new/$t")"
        git -C "$wt" update-index --cacheinfo "160000,$sha,$m"
        msg="$msg
$m: $(git -C "$W/$m.git" rev-parse --short=10 "new/$t") ($(git -C "$W/$m.git" rev-list --count "$UP_REF..new/$t") commits on $UP_NAME)"
    done
    git -C "$wt" add .gitmodules && git -C "$wt" commit -q -m "$msg" || { FAILED[$id]="cannot commit the submodule change"; return; }
    # dev, and nothing moved: keep our commit instead of an equal new one.
    if [ "$T" = dev ] && [ "$(git -C "$d" rev-parse "new/$t^{tree}" "new/$t^")" = "$(git -C "$d" rev-parse "refs/remotes/origin/dev^{tree}" "refs/remotes/origin/dev^" 2> /dev/null)" ]; then
        git -C "$d" worktree remove --force "$wt"; git -C "$d" branch -q -f "new/$t" refs/remotes/origin/dev
        git -C "$d" worktree add -q "$wt" "new/$t" || { FAILED[$id]="cannot check out dev"; return; }
        MADE[$id]=1; report "super dev: unchanged"; return
    fi
    MADE[$id]=1
    report "super $T: upstream qt5 $UP_SHORT $(git -C "$d" rev-parse --short=10 "$up") plus the submodule commit"
    [ -z "${EXISTS[$id]:-}" ] || report "super $T: our tag v$T exists already"
}

# ---- step 3: check -----------------------------------------------------------
check() {
    local t="$T" wt="$W/wt-super" m cw="$W/check"
    git -C "$wt" submodule update -q --init --depth 1 qtsvg > "$W/check.log" 2>&1 \
        || { FAILED[super]="check: cannot fetch qtsvg (log: $W/check.log)"; return; }
    for m in $CHECKED; do
        git -C "$W/$m.git" worktree remove --force "$wt/$m" 2> /dev/null
        git -C "$W/$m.git" worktree prune
        rm -rf "${wt:?}/$m"
        git -C "$W/$m.git" worktree add -q --detach "$wt/$m" "new/$t" >> "$W/check.log" 2>&1 \
            || { FAILED[super]="check: cannot check out $m (log: $W/check.log)"; return; }
    done
    if ! qt-host-path "$wt" > /dev/null 2>&1; then
        local ref="v$t"; [ "$t" != dev ] || ref=dev
        say "no host Qt of this version here, building one from upstream $ref"
        qt-host-build "$ref" >> "$W/check.log" 2>&1 \
            || { FAILED[super]="check: host Qt for $ref did not build (log: $W/check.log)"; return; }
    fi
    rm -rf "$cw"
    if Q6Z_WORK="$cw" QT_SOURCE_DIR="$wt" BUILD_SLICE_SECS=86400 bash "$LAYER/tools/check.sh" >> "$W/check.log" 2>&1; then
        report "check $t: PASS"
    else
        FAILED[super]="check failed: $(grep -m1 'FAIL' "$W/check.log" | cut -c1-160) (log: $W/check.log)"
    fi
    rm -rf "$cw/build" "$cw/check"
}

# ---- step 4: push one repository -------------------------------------------------
# A blobless clone lacks the blobs of the upstream commits it never checked
# out; the fork needs every object, so fetch them first.
# A release: the tag is created, and refused if it exists (a tag never moves).
# dev: replaced only if it is still the commit the port commits were read from.
push() { # <repo dir name>
    local r="$1" d="$W/$1.git" miss
    miss="$W/$r.missing"
    git -C "$d" rev-list --objects --missing=print "new/$T" --not --remotes=origin | sed -n 's/^?//p' > "$miss"
    if [ -s "$miss" ]; then
        git -C "$d" -c fetch.negotiationAlgorithm=noop fetch -q upstream --no-tags --no-write-fetch-head \
            --recurse-submodules=no --filter=blob:none --stdin < "$miss" || { FAILED[$r]="push: cannot fetch upstream objects"; return; }
    fi
    if [ "$T" = dev ]; then
        local old; old="$(git -C "$d" rev-parse refs/remotes/origin/dev)"
        if [ "$old" = "$(git -C "$d" rev-parse "new/$T")" ]; then report "$r dev: unchanged"; return; fi
        git -C "$d" push -q --force-with-lease="refs/heads/dev:$old" origin "new/$T:refs/heads/dev" 2> "$W/push.err" \
            || { FAILED[$r]="push refused: $(tail -1 "$W/push.err" | cut -c1-160)"; return; }
        report "pushed $r: dev at $(git -C "$d" rev-parse --short=10 "new/$T") (was $(git -C "$d" rev-parse --short=10 "$old"))"
    else
        git -C "$d" tag -f -a -m "Qt $T with Zephyr support: upstream v$T plus the port commits" "v$T" "new/$T" > /dev/null \
            || { FAILED[$r]="push: cannot make the tag"; return; }
        git -C "$d" push -q --force-with-lease="refs/tags/v$T:" origin "refs/tags/v$T:refs/tags/v$T" 2> "$W/push.err" \
            || { FAILED[$r]="push refused: $(tail -1 "$W/push.err" | cut -c1-160)"; return; }
        report "pushed $r: tag v$T at $(git -C "$d" rev-parse --short=10 "new/$T")"
    fi
}

# ---- main ----------------------------------------------------------------------
[ -z "$FROM" ] || is_release "$FROM" || { echo "replay: $FROM is not a release version (X.Y.Z)" >&2; exit 2; }
if [ "$T" != dev ]; then
    [ -n "$(git ls-remote --tags https://github.com/qt/qt5.git "refs/tags/v$T")" ] \
        || { echo "replay: upstream Qt has no tag v$T (yet)" >&2; exit 2; }
    if [ -z "$FROM" ]; then
        SRC_TAG="$( { git ls-remote --tags "$ORIGIN_BASE/qt6-for-zephyr.git" \
            | sed -n 's#.*refs/tags/v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$#\1#p'; echo "$T"; } \
            | sort -V -u | awk -v t="$T" '$0 == t { print prev; exit } { prev = $0 }')"
        [ -n "$SRC_TAG" ] || { echo "replay: qt6-for-zephyr has no release tag below v$T; name one: replay.sh $T <from>" >&2; exit 2; }
        DEV_EXTRA=1
    fi
fi
if [ -n "$SRC_TAG" ]; then SRC_REF="refs/ours/v$SRC_TAG"; SRC_NAME="our tag v$SRC_TAG"; else SRC_REF="refs/remotes/origin/dev"; SRC_NAME="dev"; fi
[ $DEV_EXTRA -eq 0 ] || SRC_NAME="$SRC_NAME and what dev gained"
report "$T: the port commits of $SRC_NAME on $UP_NAME"

for m in $FORKS; do clone "$m" "$m-for-zephyr" "$m" || { echo "replay: FAIL: cannot fetch $m" >&2; exit 1; }; done
clone super qt6-for-zephyr qt5 || { echo "replay: FAIL: cannot fetch qt6-for-zephyr" >&2; exit 1; }

for m in $FORKS; do replay "$m"; done
super

exists=0; for id in "${!EXISTS[@]}"; do exists=1; done
if [ -z "${MADE[super]:-}" ]; then :
elif [ "${CHECK:-1}" = 0 ]; then report "check $T: not run (CHECK=0)"
else check; fi

if [ -z "${MADE[super]:-}" ] || [ -n "${FAILED[super]:-}" ]; then :
elif [ $exists -eq 1 ]; then report "not pushed: our tag v$T exists already"
elif [ "${PUSH:-0}" = 1 ] && [ "${CHECK:-1}" != 0 ]; then
    # The forks first: the submodule commit names their new commits.
    ok=1
    for m in $FORKS; do push "$m"; [ -z "${FAILED[$m]:-}" ] || { ok=0; break; }; done
    [ $ok -eq 1 ] && push super
else
    report "not pushed: $T (PUSH is not 1, or the check was skipped)"
fi

rc=0
for id in "${!FAILED[@]}"; do report "FAILED $id: ${FAILED[$id]}"; rc=1; done
exit $rc
