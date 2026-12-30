#!/bin/sh
# Builds wazigi for web browsers into .compiler/: the compiler as a WASI
# preview 1 module, and the part of the standard library that it needs.
#
# The wazigi of a release does not run in a browser. It is a WASI preview 3
# component, and it uses 128-bit instructions that browsers do not have.
#
# Usage: scripts/build-compiler.sh <version>. WAZIG is the wazig to build with.
set -eu
cd "$(dirname "$0")/.."
version=$1
wazig=${WAZIG:-wazig}
source=.cache/wazig-$version
stamp="wazig $version, script $(git hash-object scripts/build-compiler.sh tools/pack_compiler.zig | tr '\n' ' ')"

if [ -f .compiler/stamp ] && [ "$(cat .compiler/stamp)" = "$stamp" ]; then
    echo "build-compiler: .compiler is up to date"
    exit 0
fi

if [ ! -d "$source" ]; then
    rm -rf "$source.part"
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "v$version" https://github.com/wazig-dev/wazig "$source.part"
    mv "$source.part" "$source"
fi

# 1.0.0-beta.3 only compiles for 64-bit hosts without this. Later versions may
# not need it, and then it changes nothing.
funcgen=$source/src/codegen/llvm/FuncGen.zig
sed 's/for (0\.\.parts_len) |i|/for (0..@intCast(parts_len)) |i|/' "$funcgen" >"$funcgen.new"
mv "$funcgen.new" "$funcgen"

echo "build-compiler: building wazigi $version, which takes a few minutes"
(
    cd "$source"
    ZIG_LIB_DIR="$PWD/lib" "$wazig" build --prefix zig-out/browser \
        -Dtarget=wasm32-wasi \
        -Dcpu=generic+simd128+bulk_memory+sign_ext+nontrapping_fptoint+multivalue+extended_const \
        -Denable-llvm=false -Duse-llvm=false \
        -Doptimize=ReleaseSmall -Dstrip -Dno-langref \
        -Dversion-string="$version"
)

rm -rf .compiler
mkdir .compiler
"$wazig" run -Osafe tools/pack_compiler.zig -- \
    "$source/zig-out/browser/bin/zig.wasm" "$source/lib" .compiler "$version"
cp "$source/LICENSE" .compiler/LICENSE.txt
cp "$source/src/link/Wasm/component/NOTICE" .compiler/NOTICE.txt
cp "$source/lib/libc/wasi/LICENSE-APACHE" .compiler/LICENSE-APACHE.txt
echo "$stamp" >.compiler/stamp
ls -l .compiler
