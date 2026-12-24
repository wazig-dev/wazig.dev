#!/bin/sh
# Tests scripts/publish.sh against a bare repository on disk.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/test-publish.XXXXXX")
trap 'rm -rf "$work"' EXIT

export GIT_CONFIG_GLOBAL="$work/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.com
bare="$work/bare.git"
git init --quiet --bare "$bare"
git --git-dir="$bare" config uploadpack.allowFilter true
git --git-dir="$bare" config uploadpack.allowAnySHA1InWant true
export PUBLISH_REMOTE="file://$bare"

fail() { echo "FAIL: $*" >&2; exit 1; }
publish() { sh "$here/publish.sh" "$@" >"$work/log" 2>&1 || { cat "$work/log" >&2; return 1; }; }
count() { git --git-dir="$bare" rev-list --count website; }
files() { git --git-dir="$bare" ls-tree -r --name-only website | tr '\n' ' '; }
content() { git --git-dir="$bare" show "website:$1"; }
expect() { [ "$2" = "$3" ] || fail "$1: expected '$3', got '$2'"; }
site() { # site <dir> <text>
    rm -rf "$1"
    mkdir -p "$1/web"
    echo "$2" >"$1/index.html"
    echo "shared" >"$1/web/shared.js"
    echo wazig.dev >"$1/CNAME"
}

site "$work/a" one
! publish preview 7 "$work/a" 2>/dev/null || fail "a preview made the branch"

publish production "$work/a"
expect "first publish" "$(count)" 1
expect "first files" "$(files)" ".nojekyll CNAME index.html web/shared.js "

site "$work/b" two
echo old >"$work/a/removed.html"
publish production "$work/a"
publish production "$work/b"
expect "one commit after republishing" "$(count)" 1
expect "replaced content" "$(content index.html)" two
expect "removed files are gone" "$(files)" ".nojekyll CNAME index.html web/shared.js "

tip=$(git --git-dir="$bare" rev-parse website)
publish production "$work/b"
expect "no change, no commit" "$(git --git-dir="$bare" rev-parse website)" "$tip"

site "$work/p" preview
publish preview 7 "$work/p"
publish preview 71 "$work/p"
expect "one commit after previews" "$(count)" 1
expect "production untouched" "$(content index.html)" two
expect "preview files" "$(files)" ".nojekyll CNAME index.html pr7/index.html pr7/web/shared.js pr71/index.html pr71/web/shared.js web/shared.js "

site "$work/p" preview2
rm -r "$work/p/web"
publish preview 7 "$work/p"
expect "preview replaced" "$(content pr7/index.html)" preview2
expect "only that preview changed" "$(files)" ".nojekyll CNAME index.html pr7/index.html pr71/index.html pr71/web/shared.js web/shared.js "

publish production "$work/a"
expect "previews survive production" "$(content pr71/index.html)" preview

publish remove 7
expect "preview removed, its neighbour kept" "$(files)" ".nojekyll CNAME index.html pr71/index.html pr71/web/shared.js removed.html web/shared.js "

publish preview 8 "$work/p"
OPEN_PREVIEWS="8 9" publish production "$work/b"
expect "closed previews pruned" "$(files)" ".nojekyll CNAME index.html pr8/index.html web/shared.js "
OPEN_PREVIEWS="" publish production "$work/b"
expect "all previews pruned" "$(files)" ".nojekyll CNAME index.html web/shared.js "

mkdir "$work/a/pr3"
! publish production "$work/a" 2>/dev/null || fail "a site folder hid a preview"
rm -r "$work/a/pr3"
for bad in 0 01 1a ../x ''; do
    ! publish preview "$bad" "$work/p" 2>/dev/null || fail "accepted PR number '$bad'"
done
mkdir "$work/empty"
! publish production "$work/empty" 2>/dev/null || fail "published an empty site"

# Several publishers at once: each one's folder must survive.
pids=
for n in 1 2 3; do
    site "$work/race$n" "race $n"
    sh "$here/publish.sh" preview "10$n" "$work/race$n" >"$work/race$n.log" 2>&1 &
    pids="$pids $!"
done
for pid in $pids; do wait "$pid" || { cat "$work"/race*.log >&2; fail "a racing publish failed"; }; done
for n in 1 2 3; do expect "race $n" "$(content "pr10$n/index.html")" "race $n"; done
expect "one commit after the race" "$(count)" 1

echo "publish.sh: all tests passed"
