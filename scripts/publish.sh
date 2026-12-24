#!/bin/sh
# Publishes to the website branch, which is always one commit with no parent,
# so replaced files never pile up in the repository's history.
#
#   scripts/publish.sh production <dir>          the site; keeps the previews
#   scripts/publish.sh preview <number> <dir>    pr<number>/ only
#   scripts/publish.sh remove <number>...        deletes pr<number>/
#
# Environment:
#   PUBLISH_REMOTE    where to push (default: the origin remote's URL)
#   PUBLISH_BRANCH    default: website
#   PUBLISH_MESSAGE   the commit message
#   OPEN_PREVIEWS     production only: PR numbers to keep; other previews are
#                     deleted. Unset keeps them all.
set -eu

die() { echo "publish: $*" >&2; exit 1; }
usage() { sed -n '5,7s/^# *//p' "$0" >&2; exit 2; }

pr_number() {
    case "$1" in
        '' | 0* | *[!0-9]*) die "not a pull request number: '$1'" ;;
    esac
}

[ $# -ge 1 ] || usage
mode=$1
shift
case "$mode" in
    production)
        [ $# -eq 1 ] || usage
        site=$1
        ;;
    preview)
        [ $# -eq 2 ] || usage
        pr_number "$1"
        number=$1
        site=$2
        ;;
    remove)
        [ $# -ge 1 ] || usage
        for n in "$@"; do pr_number "$n"; done
        site=
        ;;
    *) usage ;;
esac

if [ -n "$site" ]; then
    [ -s "$site/index.html" ] || die "$site has no index.html"
    site=$(cd "$site" && pwd)
fi

branch=${PUBLISH_BRANCH:-website}
remote=${PUBLISH_REMOTE:-$(git remote get-url origin)}
message=${PUBLISH_MESSAGE:-Publish website}

work=$(mktemp -d "${TMPDIR:-/tmp}/publish.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

git init --quiet "$work/repo"
repo() { git -C "$work/repo" "$@"; }
repo config core.autocrlf false
repo config core.excludesFile /dev/null
repo remote add origin "$remote"
repo config remote.origin.promisor true
repo config remote.origin.partialclonefilter blob:none

# The site as a tree, made once: only its place in the branch can change.
if [ -n "$site" ]; then
    mkdir "$work/site"
    cp -R "$site/." "$work/site/"
    rm -rf "$work/site/.git"
    if [ "$mode" = production ]; then
        : >"$work/site/.nojekyll"
        for entry in "$work/site"/pr[0-9]*; do
            [ ! -e "$entry" ] || die "${entry##*/} would hide a preview"
        done
    else
        rm -f "$work/site/CNAME" "$work/site/.nojekyll"
    fi
    export GIT_INDEX_FILE="$work/site.index"
    repo --work-tree="$work/site" add --all --force .
    site_tree=$(repo write-tree)
fi

ref="refs/heads/$branch"

# Whether a production publish keeps the top-level entry "$1".
keeps() {
    case "${1#pr}" in
        "$1" | '' | *[!0-9]*) return 1 ;;
    esac
    [ -n "${OPEN_PREVIEWS+set}" ] || return 0
    for open in $OPEN_PREVIEWS; do
        [ "pr$open" != "$1" ] || return 0
    done
    echo "publish: deleting $1" >&2
    return 1
}

# Whether "$1" is one of the previews being replaced or removed.
drops() {
    entry=$1
    shift
    for n in "$@"; do
        [ "pr$n" != "$entry" ] || return 0
    done
    return 1
}

# The branch's new top-level entries. Only trees are read: the contents of
# files that stay are never downloaded.
tab=$(printf '\t')
entries() {
    case "$mode" in
        production)
            repo ls-tree "$site_tree"
            [ -z "$tip" ] || repo ls-tree -d "$tip" | while IFS="$tab" read -r object name; do
                if keeps "$name"; then printf '%s\t%s\n' "$object" "$name"; fi
            done
            ;;
        preview | remove)
            repo ls-tree "$tip" | while IFS="$tab" read -r object name; do
                if ! drops "$name" "$@"; then printf '%s\t%s\n' "$object" "$name"; fi
            done
            [ "$mode" = remove ] || printf '040000 tree %s\tpr%s\n' "$site_tree" "$1"
            ;;
    esac
}

attempt=1
while :; do
    tip=$(repo ls-remote origin "$ref" | cut -f1)
    if [ -n "$tip" ]; then
        repo fetch --quiet --no-tags --depth=1 --filter=blob:none origin "$tip"
        # Only a push from a shallow repository leaves out files the old tip
        # already has. Without this, every preview is downloaded and sent again.
        echo "$tip" >"$work/repo/.git/shallow"
    elif [ "$mode" != production ]; then
        die "$branch does not exist yet: publish production first"
    fi

    entries "$@" >"$work/entries"
    tree=$(repo mktree --missing <"$work/entries")

    if [ -n "$tip" ] && [ "$tree" = "$(repo rev-parse "$tip^{tree}")" ] &&
        ! repo cat-file -p "$tip" | sed '/^$/q' | grep -q '^parent '; then
        echo "publish: $branch is already up to date"
        exit 0
    fi

    commit=$(repo commit-tree "$tree" -m "$message")
    if repo -c pack.window=0 push --quiet --force-with-lease="$ref:$tip" origin "$commit:$ref"; then
        echo "publish: $branch is now $commit"
        exit 0
    fi

    # Someone else published in between: start again from what they pushed.
    [ "$(repo ls-remote origin "$ref" | cut -f1)" != "$tip" ] || die "the push was refused"
    [ "$attempt" -lt 5 ] || die "gave up after $attempt attempts"
    attempt=$((attempt + 1))
    echo "publish: $branch changed, trying again"
    sleep "$attempt"
done
