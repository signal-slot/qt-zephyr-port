#!/bin/bash
# replay.sh <dev|X.Y|X.Y.Z> [<from>]: put the port commits on upstream.
#
# qt6-for-zephyr and its module forks have:
#
#   6.12      the work branch: upstream's branch 6.12 plus the port commits,
#             as in Qt, where the work for 6.12.0, 6.12.1, ... is done on
#             6.12. Work lands here.
#   v6.12.1   a release: a tag with upstream's own name, upstream's tag plus
#             the port commits. People who use the port take a tag, so a
#             tag never moves and this script never replaces one. What lands
#             on the work branch after a tag reaches users with the next tag.
#   dev       upstream's dev plus the port commits, to be ready for the
#             next Qt. No work lands there; this script makes it.
#
# The port commits are read from the work branch: what it has on top of
# upstream's branch of the same name.
#
# replay.sh 6.12.2     upstream tagged a release: put the port commits of
#                      our 6.12 on upstream's tag v6.12.2 and create our
#                      tag v6.12.2. No branch changes.
#                      Run "replay.sh 6.12" first if upstream's 6.12 moved
#                      much: a change of the port that upstream has taken
#                      over is dropped from the port commits, so a release
#                      older than the work branch's upstream head can lack
#                      it.
# replay.sh 6.12       upstream's 6.12 moved: put the port commits of our
#                      6.12 on its head and replace our 6.12 (only if it is
#                      still the commit this run saw).
# replay.sh dev        put the port commits of the newest work branch on the
#                      head of upstream's dev and replace our dev (same
#                      condition).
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
# With <from> (a release, X.Y.Z), the port commits are those of our tag
# v<from>. That makes a work branch that does not exist yet
# (replay.sh 6.12 6.12.1), and it is for trying the script: with a release
# that has a tag already, the script pushes nothing and only says, per fork,
# whether those port commits on upstream's tag give the same files as our
# tag has.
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
is_release() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }
is_series()  { [[ "$1" =~ ^[0-9]+\.[0-9]+$ ]]; }
T="${1:?usage: replay.sh <dev|X.Y|X.Y.Z> [<from>]   (for example: dev, 6.12 or 6.12.2)}"
FROM="${2:-}"
# KIND: what is made. branch: our dev or our work branch, replaced.
# release: a new tag.
if [ "$T" = dev ] || is_series "$T"; then KIND=branch
elif is_release "$T"; then KIND=release
else echo "replay: $T is not dev, a branch X.Y or a release X.Y.Z" >&2; exit 2; fi
# What the port commits are put on (UP_REF, fetched from UP_FETCH), and its
# name in messages.
if [ $KIND = release ]; then UP_REF="refs/upstream/v$T"; UP_SHORT="v$T"; UP_FETCH="refs/tags/v$T"
else UP_REF="refs/upstream/$T"; UP_SHORT="$T"; UP_FETCH="refs/heads/$T"; fi
UP_NAME="upstream's $UP_SHORT"
# The branch the forks' entries in .gitmodules name.
case "$T" in dev) MOD_BRANCH=dev ;; *.*.*) MOD_BRANCH="${T%.*}" ;; *) MOD_BRANCH="$T" ;; esac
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
    local refs="+$UP_FETCH:$UP_REF"
    [ "$BASE_REF" = "$UP_REF" ] || refs="$refs +$BASE_FETCH:$BASE_REF"
    # shellcheck disable=SC2086
    git -C "$d" fetch -q --filter=blob:none upstream $refs
}

# ---- step 1: one fork -------------------------------------------------------
# Leaves the result as the local branch new/<version>.
replay() { # <module>
    local m="$1" d="$W/$1.git" up base src port c wt n=0 fixed=0 dropped=0 how
    up="$(git -C "$d" rev-parse -q --verify "$UP_REF^{commit}")" || { FAILED[$m]="no $UP_NAME"; return; }
    src="$(git -C "$d" rev-parse -q --verify "$SRC_REF^{commit}")" || { FAILED[$m]="the fork has no $SRC_NAME"; return; }
    # The upstream commit the source stands on: the port commits are what
    # the source has on top of it.
    base="$(git -C "$d" merge-base "$src" "$BASE_REF")" || { FAILED[$m]="$SRC_NAME is not on $BASE_NAME"; return; }
    SRC[$m]="$src"
    port="$(git -C "$d" rev-list --reverse --no-merges --topo-order "$base..$src")"
    [ $KIND = release ] && git -C "$d" rev-parse -q --verify "refs/ours/v$T" > /dev/null && EXISTS[$m]=1
    # What an earlier run left: its work tree holds the branch new/<version>.
    wt="$W/wt-$m"
    git -C "$d" worktree remove --force "$wt" 2> /dev/null; rm -rf "$wt"
    git -C "$d" worktree prune
    git -C "$d" branch -q -D "new/$T" 2> /dev/null

    git -C "$d" worktree add -q -b "new/$T" "$wt" "$up" || { FAILED[$m]="cannot check out $UP_NAME"; return; }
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
    # A branch, and neither upstream nor the port moved: keep our commits.
    if [ $KIND = branch ] && git -C "$d" rev-parse -q --verify "refs/remotes/origin/$T" > /dev/null \
        && [ "$(git -C "$d" rev-parse "new/$T^{tree}")" = "$(git -C "$d" rev-parse "refs/remotes/origin/$T^{tree}")" ] \
        && [ "$(git -C "$d" merge-base "refs/remotes/origin/$T" "$up")" = "$up" ]; then
        git -C "$d" worktree remove --force "$wt"; git -C "$d" branch -q -f "new/$T" "refs/remotes/origin/$T"
        MADE[$m]=1; report "$m $T: unchanged"; return
    fi
    MADE[$m]=1
    report "$m $T: $n port commits of $SRC_NAME on $UP_NAME $(git -C "$d" rev-parse --short=10 "$up") ($fixed with a known conflict resolved, $dropped empty and dropped)"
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
    [ $KIND = release ] && git -C "$d" rev-parse -q --verify "refs/ours/v$T" > /dev/null && EXISTS[$id]=1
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
    python3 - "$wt/.gitmodules" "$MOD_BRANCH" $FORKS <<'PY'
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
    # A branch, and nothing moved: keep our commit instead of an equal new one.
    if [ $KIND = branch ] && [ "$(git -C "$d" rev-parse "new/$t^{tree}" "new/$t^")" = "$(git -C "$d" rev-parse "refs/remotes/origin/$t^{tree}" "refs/remotes/origin/$t^" 2> /dev/null)" ]; then
        git -C "$d" worktree remove --force "$wt"; git -C "$d" branch -q -f "new/$t" "refs/remotes/origin/$t"
        git -C "$d" worktree add -q "$wt" "new/$t" || { FAILED[$id]="cannot check out $t"; return; }
        MADE[$id]=1; report "super $t: unchanged"; return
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
        local ref="$t"; [ $KIND = branch ] || ref="v$t"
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
# A branch is replaced only if it is still the commit this run saw (or is
# created, if it was not there). A release creates the tag and is refused if
# the tag exists: a tag never moves.
push() { # <repo dir name>
    local r="$1" d="$W/$1.git" miss old was
    miss="$W/$r.missing"
    git -C "$d" rev-list --objects --missing=print "new/$T" --not --remotes=origin | sed -n 's/^?//p' > "$miss"
    if [ -s "$miss" ]; then
        git -C "$d" -c fetch.negotiationAlgorithm=noop fetch -q upstream --no-tags --no-write-fetch-head \
            --recurse-submodules=no --filter=blob:none --stdin < "$miss" || { FAILED[$r]="push: cannot fetch upstream objects"; return; }
    fi
    if [ $KIND = branch ]; then
        old="$(git -C "$d" rev-parse -q --verify "refs/remotes/origin/$T")"
        if [ "$old" = "$(git -C "$d" rev-parse "new/$T")" ]; then return; fi
        git -C "$d" push -q --force-with-lease="refs/heads/$T:$old" origin "new/$T:refs/heads/$T" 2> "$W/push.err" \
            || { FAILED[$r]="push refused: $(tail -1 "$W/push.err" | cut -c1-160)"; return; }
        was="not there"; [ -z "$old" ] || was="$(git -C "$d" rev-parse --short=10 "$old")"
        report "pushed $r: $T at $(git -C "$d" rev-parse --short=10 "new/$T") (was $was)"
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
if [ -z "$(git ls-remote https://github.com/qt/qt5.git "$UP_FETCH")" ]; then
    echo "replay: upstream Qt has no $UP_SHORT (yet)" >&2; exit 2
fi
# Where the port commits are read from (SRC_REF), and the upstream ref it
# stands on (BASE_REF, fetched from BASE_FETCH).
if [ -n "$FROM" ]; then
    SRC_REF="refs/ours/v$FROM"; SRC_NAME="our tag v$FROM"
    BASE_REF="refs/upstream/v$FROM"; BASE_FETCH="refs/tags/v$FROM"; BASE_NAME="upstream's v$FROM"
else
    series="$(git ls-remote --heads "$ORIGIN_BASE/qt6-for-zephyr.git" \
        | sed -n 's#.*refs/heads/\([0-9][0-9]*\.[0-9][0-9]*\)$#\1#p' | sort -V)"
    case "$T" in
        dev)   SRC_SERIES="$(echo "$series" | tail -1)" ;;      # the newest work branch
        *.*.*) SRC_SERIES="${T%.*}" ;;                           # a release comes from its own branch
        *)     SRC_SERIES="$T" ;;
    esac
    if [ -z "$SRC_SERIES" ] || ! echo "$series" | grep -qx "$SRC_SERIES"; then
        echo "replay: qt6-for-zephyr has no work branch ${SRC_SERIES:-X.Y}. To make one from a release's tag: replay.sh X.Y <from>" >&2; exit 2
    fi
    SRC_REF="refs/remotes/origin/$SRC_SERIES"; SRC_NAME="the work branch $SRC_SERIES"
    BASE_REF="refs/upstream/$SRC_SERIES"; BASE_FETCH="refs/heads/$SRC_SERIES"; BASE_NAME="upstream's $SRC_SERIES"
fi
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
