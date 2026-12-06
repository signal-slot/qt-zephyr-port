#!/bin/bash
# follow.sh: bring the port's branches up to upstream, check them, push them.
#
# In qt6-for-zephyr and its module forks every branch has upstream's name and
# is upstream plus the port commits. This script keeps that true:
#
#   1. Forks (qtbase, qtdeclarative, qtquick3d, qtshadertools), per branch:
#      take the port commits (what the fork's branch has on top of upstream),
#      and put them on upstream as it is now: the branch head for dev, 6.12
#      and 6.11, the tag vX.Y.Z for a release branch X.Y.Z.
#      New work comes in on dev: commits that connected merged into the fork's
#      connected/integration branch are added to dev, and what dev gained is
#      carried to every other branch.
#   2. qt6-for-zephyr, per branch: upstream qt5 plus one commit that points
#      the four modules at the forks' new heads.
#   3. Check each branch that changed with tools/check.sh (Qt builds for
#      native_sim, the examples draw what they should).
#   4. Push the branches that passed (PUSH=1). A moving branch is replaced
#      (--force-with-lease on the head this run started from); a release
#      branch only grows.
#
# A branch whose replay stops at a conflict, or whose check fails, is not
# pushed, and the script exits 1 after the others are done. Known conflicts
# are resolved by resolve.py; an unknown one is never guessed.
#
# Run it in a machine of the orion pool qt6-for-zephyr. To push, the machine
# needs the caller's SSH agent (ssh -A).
#
# Environment:
#   Q6Z_WORK   work directory (required)
#   TARGETS    branches (default: dev 6.12 6.11 and the release branches)
#   PUSH       1: push what passed. Otherwise nothing leaves the machine.
#   CHECK      0: skip step 3 (then nothing is pushed either)
#   ZEPHYR_BASE, and what tools/check.sh needs

set -u
HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
LAYER="$(cd "$HERE/../.." && pwd)"
: "${Q6Z_WORK:?set Q6Z_WORK to a work directory}"
W="$Q6Z_WORK/follow"
TARGETS="${TARGETS:-dev 6.12 6.11 6.12.1 6.12.0 6.11.3 6.11.2 6.11.1 6.11.0}"
FORKS="qtbase qtdeclarative qtquick3d qtshadertools"
# The modules the check builds from the forks (Qt Quick 3D is not in it).
CHECKED="qtbase qtdeclarative qtshadertools"
ORG=signal-slot
mkdir -p "$W" || exit 2
: > "$W/report"

say()    { echo "follow: $*"; }
report() { echo "$*" | tee -a "$W/report"; }
is_release() { case "$1" in [0-9]*.[0-9]*.[0-9]*) return 0 ;; esac; return 1; }
up_ref()  { if is_release "$1"; then echo "refs/tags/v$1"; else echo "refs/remotes/upstream/$1"; fi; }
# keyed <clone> <commit>...: one "commit<TAB>key" line per commit. The key is
# what tells that two commits on different branches are the same change: the
# subject, and which occurrence of that subject it is in the list. A patch id
# would not do (it changes when a conflict was resolved), nor the author date
# (the same change is sometimes committed once per branch family).
keyed() {
    local d="$1" c s; shift
    declare -A count=()
    for c in "$@"; do
        s="$(git -C "$d" log -1 --format=%s "$c")"
        count[$s]=$(( ${count[$s]:-0} + 1 ))
        printf '%s\t%s#%s\n' "$c" "$s" "${count[$s]}"
    done
}

declare -A FAILED CHANGED OLD   # "<repo> <target>" -> reason / 1 / old head

# ---- clones ---------------------------------------------------------------
clone() { # <dir> <origin name> <upstream name>
    local d="$W/$1.git" refs="" t
    if [ ! -d "$d" ]; then
        git clone -q --bare --filter=blob:none "https://github.com/$ORG/$2.git" "$d" || return 1
        git -C "$d" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
        git -C "$d" config remote.origin.pushurl "git@github.com:$ORG/$2.git"
        git -C "$d" remote add upstream "https://github.com/qt/$3.git"
        git -C "$d" config remote.upstream.promisor true
        git -C "$d" config remote.upstream.partialclonefilter blob:none
    fi
    git -C "$d" fetch -q --prune origin || return 1
    for t in $TARGETS; do
        if is_release "$t"; then refs="$refs refs/tags/v$t:refs/tags/v$t"
        else refs="$refs +refs/heads/$t:refs/remotes/upstream/$t"; fi
    done
    # shellcheck disable=SC2086
    git -C "$d" fetch -q --no-tags --filter=blob:none upstream $refs
}

# ---- step 1: one fork, one branch ------------------------------------------
# Leaves the result as the local branch new/<t>.
declare -A DEVLIST   # module -> dev's port commits after this run, in order
replay() { # <module> <target>
    local m="$1" t="$2" d="$W/$1.git" id="$1 $2"
    local up cur base port extra="" c k wt n=0 fixed=0 dropped=0 how
    up="$(git -C "$d" rev-parse -q --verify "$(up_ref "$t")^{commit}")" || { FAILED[$id]="upstream has no $t"; return; }
    cur="$(git -C "$d" rev-parse -q --verify "refs/remotes/origin/$t")" || { FAILED[$id]="the fork has no branch $t"; return; }
    OLD[$id]="$cur"
    base="$(git -C "$d" merge-base "$cur" "$up")" || { FAILED[$id]="no common history with upstream"; return; }
    port="$(git -C "$d" rev-list --reverse --no-merges --topo-order "$base..$cur")"
    declare -A have=()
    # shellcheck disable=SC2086
    while IFS=$'\t' read -r c k; do have[$k]=1; done < <(keyed "$d" $port)

    if [ "$t" = dev ]; then
        # New work: what connected merged that dev does not have yet.
        if git -C "$d" rev-parse -q --verify refs/remotes/origin/connected/integration > /dev/null; then
            # shellcheck disable=SC2046
            while IFS=$'\t' read -r c k; do
                [ -n "${have[$k]:-}" ] || extra="$extra $c"
            done < <(keyed "$d" $(git -C "$d" rev-list --reverse --no-merges --topo-order "$cur..refs/remotes/origin/connected/integration"))
        fi
    else
        # What dev has after the last commit this branch shares with it.
        local seen=0 tail=""
        # shellcheck disable=SC2086
        while IFS=$'\t' read -r c k; do
            if [ -n "${have[$k]:-}" ]; then seen=1; tail=""; else tail="$tail $c"; fi
        done < <(keyed "$d" ${DEVLIST[$m]:-})
        [ $seen -eq 1 ] && extra="$tail"
    fi

    if [ "$t" = dev ]; then DEVLIST[$m]="$port $extra"; fi
    # What an earlier run left: its work tree holds the branch new/<t>.
    wt="$W/wt-$m-$t"
    git -C "$d" worktree remove --force "$wt" 2> /dev/null; rm -rf "$wt"
    git -C "$d" worktree prune
    git -C "$d" branch -q -D "new/$t" 2> /dev/null
    if [ "$base" = "$up" ] && [ -z "${extra// /}" ]; then
        git -C "$d" branch -q "new/$t" "$cur"
        return
    fi

    git -C "$d" worktree add -q -b "new/$t" "$wt" "$up" || { FAILED[$id]="cannot check out upstream"; return; }
    for c in $port $extra; do
        how=clean
        if ! git -C "$wt" cherry-pick -n --allow-empty "$c" > /dev/null 2>&1; then
            if (cd "$wt" && python3 "$HERE/resolve.py"); then how=fixed
            else
                FAILED[$id]="conflict at $(git -C "$d" log -1 --format='%h %s' "$c" | cut -c1-70) in: $(git -C "$wt" diff --name-only --diff-filter=U | tr '\n' ' ')"
                git -C "$wt" cherry-pick --abort 2> /dev/null; git -C "$wt" reset -q --hard
                return
            fi
        fi
        if git -C "$wt" diff --cached --quiet; then
            dropped=$((dropped + 1)); git -C "$wt" cherry-pick --quit 2> /dev/null; continue
        fi
        git -C "$wt" commit -q -C "$c" || { FAILED[$id]="cannot commit $c"; return; }
        git -C "$wt" cherry-pick --quit 2> /dev/null
        n=$((n + 1)); [ $how = fixed ] && fixed=$((fixed + 1))
    done
    if [ "$t" = dev ]; then DEVLIST[$m]="$(git -C "$d" rev-list --reverse --no-merges "$up..new/$t" | tr '\n' ' ')"; fi
    CHANGED[$id]=1
    report "$m $t: $n port commits on $(git -C "$d" describe --tags --always "$up") ($(echo $extra | wc -w) new, $fixed with a known conflict resolved, $dropped empty and dropped)"
}

# ---- step 2: qt6-for-zephyr, one branch ------------------------------------
super() { # <target>
    local t="$1" d="$W/super.git" id="super $1" up cur wt m sha what msg changed=0
    up="$(git -C "$d" rev-parse -q --verify "$(up_ref "$t")^{commit}")" || { FAILED[$id]="upstream qt5 has no $t"; return; }
    cur="$(git -C "$d" rev-parse -q --verify "refs/remotes/origin/$t")" || { FAILED[$id]="qt6-for-zephyr has no branch $t"; return; }
    OLD[$id]="$cur"
    [ "$(git -C "$d" merge-base "$cur" "$up")" = "$up" ] || changed=1
    for m in $FORKS; do
        [ -z "${FAILED[$m $t]:-}" ] || { FAILED[$id]="$m $t was not replayed"; return; }
        [ -z "${CHANGED[$m $t]:-}" ] || changed=1
        # A fork's branch that moved without this script (pushed by hand).
        [ "$(git -C "$d" rev-parse "$cur:$m")" = "$(git -C "$W/$m.git" rev-parse "new/$t")" ] || changed=1
    done
    wt="$W/wt-super-$t"
    git -C "$d" worktree remove --force "$wt" 2> /dev/null; rm -rf "$wt"
    git -C "$d" worktree prune
    git -C "$d" branch -q -D "new/$t" 2> /dev/null
    if [ $changed -eq 0 ]; then git -C "$d" branch -q "new/$t" "$cur"; return; fi
    git -C "$d" worktree add -q -b "new/$t" "$wt" "$up" || { FAILED[$id]="cannot check out upstream qt5"; return; }
    # .gitmodules: upstream's, the four forks by name, and the relative URLs
    # of the other modules made absolute (they would resolve against this
    # fork's GitHub organization).
    # shellcheck disable=SC2086
    python3 - "$wt/.gitmodules" "$t" $FORKS <<'PY'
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
    if is_release "$t"; then what="v$t"; else what="$t head"; fi
    msg="Submodules: the Zephyr forks of qtbase, qtdeclarative, qtquick3d and qtshadertools

This is the only change this repository makes to upstream qt5: the
four modules that carry Zephyr changes come from their forks
(../<module>-for-zephyr.git, branch $t): upstream's $what with the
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
$m: $(git -C "$W/$m.git" rev-parse --short=10 "new/$t") ($(git -C "$W/$m.git" rev-list --count "$(up_ref "$t")..new/$t") commits on $(git -C "$W/$m.git" describe --tags --always "$(up_ref "$t")"))"
    done
    git -C "$wt" add .gitmodules && git -C "$wt" commit -q -m "$msg" || { FAILED[$id]="cannot commit the submodule change"; return; }
    CHANGED[$id]=1
    report "super $t: upstream qt5 $(git -C "$d" describe --tags --always "$up") plus the submodule commit"
}

# ---- step 3: check one branch ------------------------------------------------
check() { # <target>
    local t="$1" wt="$W/wt-super-$1" m cw="$W/check-$1" ref
    git -C "$wt" submodule update -q --init --depth 1 qtsvg > "$W/check-$t.log" 2>&1 \
        || { FAILED[super $t]="check: cannot fetch qtsvg (log: $W/check-$t.log)"; return; }
    for m in $CHECKED; do
        git -C "$W/$m.git" worktree remove --force "$wt/$m" 2> /dev/null
        git -C "$W/$m.git" worktree prune
        rm -rf "${wt:?}/$m"
        git -C "$W/$m.git" worktree add -q --detach "$wt/$m" "new/$t" >> "$W/check-$t.log" 2>&1 \
            || { FAILED[super $t]="check: cannot check out $m (log: $W/check-$t.log)"; return; }
    done
    if ! qt-host-path "$wt" > /dev/null 2>&1; then
        if is_release "$t"; then ref="v$t"; else ref="$t"; fi
        say "$t: no host Qt of its version here, building one from upstream $ref"
        qt-host-build "$ref" >> "$W/check-$t.log" 2>&1 \
            || { FAILED[super $t]="check: host Qt for $ref did not build (log: $W/check-$t.log)"; return; }
    fi
    rm -rf "$cw"
    if Q6Z_WORK="$cw" QT_SOURCE_DIR="$wt" BUILD_SLICE_SECS=86400 bash "$LAYER/tools/check.sh" >> "$W/check-$t.log" 2>&1; then
        report "check $t: PASS"
    else
        FAILED[super $t]="check failed: $(grep -m1 'FAIL' "$W/check-$t.log" | cut -c1-160) (log: $W/check-$t.log)"
    fi
    rm -rf "$cw/build" "$cw/check"
}

# ---- step 4: push one repository's branch --------------------------------------
# A blobless clone lacks the blobs of the upstream commits it never checked
# out; the fork needs every object, so fetch them first.
push() { # <repo dir name> <target>
    local r="$1" t="$2" d="$W/$1.git" id="$1 $2" miss
    miss="$W/$r-$t.missing"
    git -C "$d" rev-list --objects --missing=print "new/$t" --not --remotes=origin | sed -n 's/^?//p' > "$miss"
    if [ -s "$miss" ]; then
        git -C "$d" -c fetch.negotiationAlgorithm=noop fetch -q upstream --no-tags --no-write-fetch-head \
            --recurse-submodules=no --filter=blob:none --stdin < "$miss" || { FAILED[$id]="push: cannot fetch upstream objects"; return; }
    fi
    if is_release "$t"; then
        git -C "$d" push -q origin "new/$t:refs/heads/$t" 2> "$W/push.err"
    else
        git -C "$d" push -q --force-with-lease="refs/heads/$t:${OLD[$id]}" origin "new/$t:refs/heads/$t" 2> "$W/push.err"
    fi || { FAILED[$id]="push refused: $(tail -1 "$W/push.err" | cut -c1-160)"; return; }
    report "pushed $r $t: $(git -C "$d" rev-parse --short=10 "new/$t")"
}

# ---- main ----------------------------------------------------------------------
for m in $FORKS; do clone "$m" "$m-for-zephyr" "$m" || { echo "follow: FAIL: cannot fetch $m" >&2; exit 1; }; done
clone super qt6-for-zephyr qt5 || { echo "follow: FAIL: cannot fetch qt6-for-zephyr" >&2; exit 1; }

# dev first: the other branches take what dev gained.
ordered="$(for t in $TARGETS; do [ "$t" = dev ] && echo dev; done) $(for t in $TARGETS; do [ "$t" = dev ] || echo "$t"; done)"
for m in $FORKS; do
    if ! echo " $TARGETS " | grep -q " dev "; then
        # dev is not a target of this run: read its port commits as they are.
        b="$(git -C "$W/$m.git" merge-base refs/remotes/origin/dev refs/remotes/upstream/dev 2> /dev/null)" \
            || { git -C "$W/$m.git" fetch -q --no-tags --filter=blob:none upstream '+refs/heads/dev:refs/remotes/upstream/dev' \
                 && b="$(git -C "$W/$m.git" merge-base refs/remotes/origin/dev refs/remotes/upstream/dev)"; }
        DEVLIST[$m]="$(git -C "$W/$m.git" rev-list --reverse --no-merges --topo-order "$b..refs/remotes/origin/dev" | tr '\n' ' ')"
    fi
    for t in $ordered; do replay "$m" "$t"; done
done
for t in $ordered; do super "$t"; done

for t in $ordered; do
    [ -n "${CHANGED[super $t]:-}" ] || continue
    if [ "${CHECK:-1}" = 0 ]; then report "check $t: not run (CHECK=0)"; continue; fi
    check "$t"
done

if [ "${PUSH:-0}" = 1 ] && [ "${CHECK:-1}" != 0 ]; then
    for t in $ordered; do
        [ -n "${CHANGED[super $t]:-}" ] && [ -z "${FAILED[super $t]:-}" ] || continue
        for m in $FORKS; do [ -z "${CHANGED[$m $t]:-}" ] || push "$m" "$t"; done
        # The forks first: the submodule commit names their new heads.
        ok=1; for m in $FORKS; do [ -z "${FAILED[$m $t]:-}" ] || ok=0; done
        [ $ok -eq 1 ] && push super "$t"
    done
else
    for t in $ordered; do [ -z "${CHANGED[super $t]:-}" ] || report "not pushed: $t (PUSH is not 1, or the check was skipped)"; done
fi

rc=0
for id in "${!FAILED[@]}"; do report "FAILED $id: ${FAILED[$id]}"; rc=1; done
changed=0; for id in "${!CHANGED[@]}"; do changed=1; done
[ $changed -eq 1 ] || report "nothing to do: every branch is on upstream and has dev's port commits"
exit $rc
