#!/bin/sh
# Asks GitHub Pages to build the website branch, and waits until it has.
# Pushes made with a workflow's token do not start a build by themselves.
set -eu
repository=${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}
branch=${PUBLISH_BRANCH:-website}

source=$(gh api "repos/$repository/pages" --jq '"\(.build_type) \(.source.branch) \(.source.path)"')
if [ "$source" != "legacy $branch /" ]; then
    echo "::error::GitHub Pages has to deploy from the $branch branch, / (root). It is set to: $source"
    exit 1
fi

commit=$(gh api "repos/$repository/git/ref/heads/$branch" --jq .object.sha)
gh api --silent --method POST "repos/$repository/pages/builds"

attempt=0
while [ "$attempt" -lt 60 ]; do
    attempt=$((attempt + 1))
    sleep 5
    latest=$(gh api "repos/$repository/pages/builds/latest" --jq '"\(.status) \(.commit) \(.error.message // "")"')
    case "$latest" in
        "built $commit"*)
            echo "deploy-pages: $commit is live"
            exit 0
            ;;
        "errored $commit"*)
            echo "::error::GitHub Pages could not build $commit: ${latest#* * }"
            exit 1
            ;;
    esac
    # A newer publish replaces this one, and waits for itself.
    if [ "$(gh api "repos/$repository/git/ref/heads/$branch" --jq .object.sha)" != "$commit" ]; then
        echo "deploy-pages: $commit was replaced by a newer publish"
        exit 0
    fi
done
echo "::error::GitHub Pages did not build $commit within five minutes"
exit 1
