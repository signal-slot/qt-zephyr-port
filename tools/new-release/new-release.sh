#!/bin/bash
# new-release.sh <version> [<from>]: the port's tags for a new Qt release.
#
# qt6-for-zephyr and its module forks have one branch, dev, and a tag per Qt
# release. dev is the newest release (upstream's tag) plus the port commits;
# work lands there. A release is a tag with upstream's own name: v6.12.1 is
# upstream's v6.12.1 plus the port commits. People who use the port take a
# tag, so a tag never moves and this script never replaces one.
#
# When upstream tags a new release, this script makes ours:
#
#   1. Forks (qtbase, qtdeclarative, qtquick3d, qtshadertools): the port
#      commits of dev (what it has on top of upstream's tag v<from>), put on
#      upstream's tag v<version>.
#   2. qt6-for-zephyr: upstream qt5 at v<version> plus one commit that points
#      the four modules at the forks.
#   3. Check with tools/check.sh (Qt builds for native_sim, the examples draw
#      what they should).
#   4. Push (PUSH=1), the forks first: the new tag v<version>, and dev moved
#      to the same commit. Both in one atomic push per repository; dev is
#      moved only if it is still the commit the port commits were read from.
#
# <from> is the release dev is on: the newest of our tags. When <from> is
# given, the port commits are read from our tag v<from> instead of dev, and
# dev is not moved. That is for a release below the newest, and for trying
# the script: with a <version> that has a tag already, the script pushes
# nothing and only says, per fork, whether <from>'s port commits on
# upstream's v<version> give the same files as our tag has.
#
# A replay that stops at a conflict, or a failed check, pushes nothing and
# the script exits 1. Known conflicts are resolved by resolve.py; an unknown
# one is never guessed.
#
# In the clones, upstream's tags are refs/upstream/<tag> and ours are
# refs/ours/<tag>: they have the same names and are different commits.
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
T="${1:?usage: new-release.sh <version> [<from>]   (for example 6.12.2)}"
FROM="${2:-}"
# The port commits come from dev, or from our tag v<from> when <from> is given.
FROM_GIVEN=0; [ -n "$FROM" ] && FROM_GIVEN=1
is_release "$T" || { echo "new-release: $T is not a release version (X.Y.Z)" >&2; exit 2; }
W="$Q6Z_WORK/new-release"
FORKS="qtbase qtdeclarative qtquick3d qtshadertools"
# The modules the check builds from the forks (Qt Quick 3D is not in it).
CHECKED="qtbase qtdeclarative qtshadertools"
ORG=signal-slot
ORIGIN_BASE="${ORIGIN_BASE:-https://github.com/$ORG}"
PUSH_BASE="${PUSH_BASE:-git@github.com:$ORG}"
mkdir -p "$W" || exit 2
: > "$W/report"

say()    { echo "new-release: $*"; }
report() { echo "$*" | tee -a "$W/report"; }
declare -A FAILED MADE EXISTS SRC   # <repo> -> reason / 1 (made) / 1 (our tag was there) / commit the port commits were read from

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
    git -C "$d" fetch -q --filter=blob:none upstream "+refs/tags/v$T:refs/upstream/v$T" "+refs/tags/v$FROM:refs/upstream/v$FROM"
}

# ---- step 1: one fork -------------------------------------------------------
# Leaves the result as the local branch new/<version>.
replay() { # <module>
    local m="$1" d="$W/$1.git" up base src port c wt n=0 fixed=0 dropped=0 how
    up="$(git -C "$d" rev-parse -q --verify "refs/upstream/v$T^{commit}")" || { FAILED[$m]="upstream has no tag v$T"; return; }
    base="$(git -C "$d" rev-parse -q --verify "refs/upstream/v$FROM^{commit}")" || { FAILED[$m]="upstream has no tag v$FROM"; return; }
    src="$(git -C "$d" rev-parse -q --verify "$SRC_REF^{commit}")" || { FAILED[$m]="the fork has no $SRC_NAME"; return; }
    [ "$(git -C "$d" merge-base "$src" "$base")" = "$base" ] || { FAILED[$m]="the fork's $SRC_NAME is not on upstream's v$FROM"; return; }
    SRC[$m]="$src"
    port="$(git -C "$d" rev-list --reverse --no-merges --topo-order "$base..$src")"
    git -C "$d" rev-parse -q --verify "refs/ours/v$T" > /dev/null && EXISTS[$m]=1
    # What an earlier run left: its work tree holds the branch new/<version>.
    wt="$W/wt-$m"
    git -C "$d" worktree remove --force "$wt" 2> /dev/null; rm -rf "$wt"
    git -C "$d" worktree prune
    git -C "$d" branch -q -D "new/$T" 2> /dev/null

    git -C "$d" worktree add -q -b "new/$T" "$wt" "$up" || { FAILED[$m]="cannot check out v$T"; return; }
    for c in $port; do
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
    report "$m $T: $n port commits of $SRC_NAME on upstream's v$T ($fixed with a known conflict resolved, $dropped empty and dropped)"
    if [ -n "${EXISTS[$m]:-}" ]; then
        if [ "$(git -C "$d" rev-parse "new/$T^{tree}")" = "$(git -C "$d" rev-parse "refs/ours/v$T^{tree}")" ]; then
            report "$m $T: our tag v$T exists and has the same files"
        else
            report "$m $T: our tag v$T exists and its files DIFFER from the port commits of $SRC_NAME on upstream's v$T"
        fi
    fi
}

# ---- step 2: qt6-for-zephyr --------------------------------------------------
super() {
    local t="$T" d="$W/super.git" id=super up wt m sha msg
    up="$(git -C "$d" rev-parse -q --verify "refs/upstream/v$T^{commit}")" || { FAILED[$id]="upstream qt5 has no tag v$T"; return; }
    git -C "$d" rev-parse -q --verify "refs/ours/v$T" > /dev/null && EXISTS[$id]=1
    SRC[$id]="$(git -C "$d" rev-parse -q --verify "$SRC_REF^{commit}")"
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
(../<module>-for-zephyr.git, tag v$t): upstream's v$t with the
port commits on top. Every other module stays at the commit upstream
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
$m: $(git -C "$W/$m.git" rev-parse --short=10 "new/$t") ($(git -C "$W/$m.git" rev-list --count "refs/upstream/v$t..new/$t") commits on v$t)"
    done
    git -C "$wt" add .gitmodules && git -C "$wt" commit -q -m "$msg" || { FAILED[$id]="cannot commit the submodule change"; return; }
    MADE[$id]=1
    report "super $T: upstream qt5 v$T plus the submodule commit"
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
        say "no host Qt $t here, building one from upstream v$t"
        qt-host-build "v$t" >> "$W/check.log" 2>&1 \
            || { FAILED[super]="check: host Qt for v$t did not build (log: $W/check.log)"; return; }
    fi
    rm -rf "$cw"
    if Q6Z_WORK="$cw" QT_SOURCE_DIR="$wt" BUILD_SLICE_SECS=86400 bash "$LAYER/tools/check.sh" >> "$W/check.log" 2>&1; then
        report "check $t: PASS"
    else
        FAILED[super]="check failed: $(grep -m1 'FAIL' "$W/check.log" | cut -c1-160) (log: $W/check.log)"
    fi
    rm -rf "$cw/build" "$cw/check"
}

# ---- step 4: push one repository's new tag, and move dev -------------------------
# A blobless clone lacks the blobs of the upstream commits it never checked
# out; the fork needs every object, so fetch them first. One atomic push: the
# tag is created (refused if it exists: a tag never moves), and dev is moved
# only if it is still the commit the port commits were read from.
push() { # <repo dir name>
    local r="$1" d="$W/$1.git" miss refs lease
    miss="$W/$r.missing"
    git -C "$d" rev-list --objects --missing=print "new/$T" --not --remotes=origin | sed -n 's/^?//p' > "$miss"
    if [ -s "$miss" ]; then
        git -C "$d" -c fetch.negotiationAlgorithm=noop fetch -q upstream --no-tags --no-write-fetch-head \
            --recurse-submodules=no --filter=blob:none --stdin < "$miss" || { FAILED[$r]="push: cannot fetch upstream objects"; return; }
    fi
    git -C "$d" tag -f -a -m "Qt $T with Zephyr support: upstream v$T plus the port commits" "v$T" "new/$T" > /dev/null \
        || { FAILED[$r]="push: cannot make the tag"; return; }
    refs="refs/tags/v$T:refs/tags/v$T"; lease="--force-with-lease=refs/tags/v$T:"
    if [ $FROM_GIVEN -eq 0 ]; then
        refs="$refs new/$T:refs/heads/dev"; lease="$lease --force-with-lease=refs/heads/dev:${SRC[$r]}"
    fi
    # shellcheck disable=SC2086
    git -C "$d" push -q --atomic $lease origin $refs 2> "$W/push.err" \
        || { FAILED[$r]="push refused: $(tail -1 "$W/push.err" | cut -c1-160)"; return; }
    if [ $FROM_GIVEN -eq 0 ]; then report "pushed $r: tag v$T and dev at $(git -C "$d" rev-parse --short=10 "new/$T")"
    else report "pushed $r: tag v$T at $(git -C "$d" rev-parse --short=10 "new/$T") (dev not moved)"; fi
}

# ---- main ----------------------------------------------------------------------
if [ -z "$FROM" ]; then
    FROM="$(git ls-remote --tags "$ORIGIN_BASE/qt6-for-zephyr.git" \
        | sed -n 's#.*refs/tags/v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$#\1#p' | sort -V | tail -1)"
    [ -n "$FROM" ] || { echo "new-release: qt6-for-zephyr has no release tag; name the release dev is on: new-release.sh $T <from>" >&2; exit 2; }
    [ "$FROM" != "$T" ] || { echo "new-release: v$T is the newest tag already; to compare it, name the release before it: new-release.sh $T <from>" >&2; exit 2; }
fi
is_release "$FROM" || { echo "new-release: $FROM is not a release version (X.Y.Z)" >&2; exit 2; }
[ -n "$(git ls-remote --tags https://github.com/qt/qt5.git "refs/tags/v$T")" ] \
    || { echo "new-release: upstream Qt has no tag v$T (yet)" >&2; exit 2; }
if [ $FROM_GIVEN -eq 1 ]; then SRC_REF="refs/ours/v$FROM"; SRC_NAME="our tag v$FROM"; else SRC_REF="refs/remotes/origin/dev"; SRC_NAME="dev"; fi
report "$T from $FROM ($SRC_NAME)"

for m in $FORKS; do clone "$m" "$m-for-zephyr" "$m" || { echo "new-release: FAIL: cannot fetch $m" >&2; exit 1; }; done
clone super qt6-for-zephyr qt5 || { echo "new-release: FAIL: cannot fetch qt6-for-zephyr" >&2; exit 1; }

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
