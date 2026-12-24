#!/bin/sh
# Pushes the example components in zig-out/site/components to a registry, and
# prints their entries for components/registry.zon.
#
#   scripts/push-components.sh ghcr.io/owner/components 0.1.0
#
# ORAS_FLAGS=--oci-layout pushes to a directory instead, which is a dry run.
set -eu
registry=$1
version=$2
site=$(cd "$(dirname "$0")/../zig-out/site/components" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/components.XXXXXX")
trap 'rm -rf "$work"' EXIT

cd "$work"
for wasm in "$site"/*.wasm; do
    name=$(basename "$wasm" .wasm)
    cp "$wasm" .
    # The format that wkg and other WebAssembly tools use.
    printf '{"created":"%s","architecture":"wasm","os":"wasip2","layerDigests":["sha256:%s"]}' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(shasum -a 256 "$name.wasm" | cut -d' ' -f1)" >config.json
    # shellcheck disable=SC2086
    digest=$(oras push ${ORAS_FLAGS:-} --format go-template='{{.digest}}' \
        --config config.json:application/vnd.wasm.config.v0+json \
        --annotation org.opencontainers.image.source=https://github.com/wazig-dev/wazig.dev \
        --annotation org.opencontainers.image.version="$version" \
        --annotation org.opencontainers.image.title="$name" \
        "$registry/$name:$version" "$name.wasm:application/wasm")
    printf '    .{ .name = "%s/%s", .tag = "%s", .digest = "%s" },\n' "$registry" "$name" "$version" "$digest"
done
