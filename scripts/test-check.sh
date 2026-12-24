#!/bin/sh
# Tests scripts/check.sh in a throwaway repository.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/test-check.XXXXXX")
trap 'rm -rf "$work"' EXIT
git init --quiet "$work"
mkdir -p "$work/scripts" "$work/app" "$work/.github/workflows"
cp "$here/check.sh" "$work/scripts/"
cd "$work"
echo 'pub const wazig_version = "1.2.3";' >app/config.zig

fail() { echo "FAIL: $*" >&2; exit 1; }
passes() { sh scripts/check.sh "$1" >log 2>&1 || { cat log >&2; fail "$2 should pass"; }; }
rejects() { ! sh scripts/check.sh "$1" >log 2>&1 || fail "$2 should be rejected"; }
with() { # with <passes|rejects> <check> <file> <content>
    mkdir -p "$(dirname "$3")"
    printf '%s\n' "$4" >"$3"
    "$1" "$2" "$3: $4"
    rm "$3"
}
echo log >.gitignore

passes no-python "an empty repository"
with rejects no-python tool.py 'print(1)'
with rejects no-python requirements.txt 'x'
with rejects no-python justfile '    python3 serve.py'
with rejects no-python build.zig 'b.addSystemCommand(&.{"python3"})'
with rejects no-python .github/workflows/ci.yml '      - uses: actions/setup-python@v6'
with rejects no-python run.sh 'pip install x'
with rejects no-python run.sh '/usr/bin/env python'
with passes no-python justfile 'no-python:'
with passes no-python notes.md 'pipeline, uvula, pythonic'

with rejects files demo.wasm x
with rejects files pack.tar.gz x
head -c 1048577 /dev/zero >big.txt
rejects files "a file over 1 MB"
rm big.txt
with passes files small.txt x

with passes versions justfile 'ghr install wazig-dev/wazig@v1.2.3'
with passes versions justfile 'ghr install wazig-dev/wazig@v{{ wazig_version }}'
with rejects versions justfile 'wazig_version := "1.2.2"'
with rejects versions justfile 'ghr install wazig-dev/wazig@v1.2.2'
with rejects versions .github/workflows/ci.yml 'wazig-dev/wazig@v1.2.4'

echo "check.sh: all tests passed"
