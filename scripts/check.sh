#!/bin/sh
# Repository checks: scripts/check.sh [no-python|files|versions]... (default: all)
set -eu
cd "$(dirname "$0")/.."
status=0
report() { # report <what is wrong> <matches>
    [ -n "$2" ] || return 0
    echo "check: $1" >&2
    echo "$2" | sed 's/^/  /' >&2
    status=1
}
# Tracked files and new files that are not ignored, still on disk.
files() {
    git ls-files --cached --others --exclude-standard | while IFS= read -r f; do
        [ ! -f "$f" ] || printf '%s\n' "$f"
    done
}

no_python() {
    report "Python files are not allowed" "$(files |
        grep -iE '\.(py|pyi|pyc|pyw|pyx|ipynb)$|(^|/)(requirements[^/]*\.txt|pyproject\.toml|setup\.cfg|Pipfile(\.lock)?|poetry\.lock|uv\.lock|tox\.ini|\.python-version)$' || true)"
    # A word on its own, so that text such as "no-python" is fine. These two
    # files and the rules have to name what they forbid.
    report "Python is not allowed in scripts, recipes, workflows, or code" "$(files |
        grep -vE '^(AGENTS\.md|scripts/(test-)?check\.sh)$' | grep -vE '\.(ttf|png|ico)$' | tr '\n' '\0' |
        xargs -0 grep -nIE '(^|[^[:alnum:]_.-])(python[0-9.]*|pip[0-9]?|pipx|uvx?)([[:space:]"'"'"',;)]|$)|setup-(python|uv)' -- /dev/null || true)"
}

binaries() {
    report "built files are not allowed in git" "$(files |
        grep -iE '\.(wasm|cwasm|wat|o|a|so|dylib|dll|exe|gz|tgz|zst|xz|zip|tar|br)$' || true)"
    report "files over 1 MB are not allowed in git" "$(files | while IFS= read -r f; do
        size=$(wc -c <"$f")
        [ "$size" -le 1048576 ] || echo "$f ($((size)) bytes)"
    done)"
}

versions() {
    want=$(sed -n 's/^pub const wazig_version = "\(.*\)";$/\1/p' app/config.zig)
    [ -n "$want" ] || { echo "check: no wazig_version in app/config.zig" >&2; status=1; return; }
    report "these should use wazig $want, as app/config.zig does" "$(files |
        grep -E '^(justfile|README\.md|\.github/workflows/.*)$' | tr '\n' '\0' |
        xargs -0 grep -nE 'wazig-dev/wazig(/[a-z]+)?@v|^wazig_version' -- /dev/null | grep -vF -e "$want" -e '{{ wazig_version }}' || true)"
}

[ $# -gt 0 ] || set -- no-python files versions
for check in "$@"; do
    case "$check" in
        no-python) no_python ;;
        files) binaries ;;
        versions) versions ;;
        *) echo "usage: $0 [no-python|files|versions]..." >&2; exit 2 ;;
    esac
done
[ "$status" -ne 0 ] || echo "check: ok ($*)"
exit "$status"
